import NousCore
import AppKit
import Combine
import Foundation

// MARK: - Shared Pure-AppKit Drawing & Palette Helpers (Tahoe Light / Dark Native Fidelity)

@MainActor
private enum StatusMenuDrawing {
    static func isDark(_ view: NSView) -> Bool {
        view.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    static func drawCachedIcon(
        selection: MenuBarIconSelection,
        iconStore: MenuBarIconStore,
        in rect: NSRect,
        tint: NSColor,
        in ctx: CGContext
    ) {
        if let cgImg = iconStore.cachedDisplayCGImage(for: selection, pointSize: rect.width, tint: tint) {
            ctx.saveGState()
            ctx.interpolationQuality = .high
            // Compensate for flipped NSView coordinate space so CGContext.draw renders right-side-up in microseconds!
            ctx.translateBy(x: 0, y: rect.minY + rect.maxY)
            ctx.scaleBy(x: 1, y: -1)
            ctx.draw(cgImg, in: rect)
            ctx.restoreGState()
            return
        }
        let fallback = iconStore.image(for: selection, pointSize: rect.width)
        fallback.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1.0, respectFlipped: true, hints: nil)
    }

    static func drawContinuousRoundedRect(
        _ rect: NSRect,
        radius: CGFloat,
        fill: NSColor?,
        stroke: NSColor?,
        lineWidth: CGFloat = 0.75
    ) {
        let inset = (stroke != nil) ? (lineWidth / 2.0) : 0
        let path = NSBezierPath(roundedRect: rect.insetBy(dx: inset, dy: inset), xRadius: radius, yRadius: radius)
        if let fill {
            fill.setFill()
            path.fill()
        }
        if let stroke {
            stroke.setStroke()
            path.lineWidth = lineWidth
            path.stroke()
        }
    }

    static func drawText(
        _ text: String,
        in rect: NSRect,
        font: NSFont,
        color: NSColor,
        alignment: NSTextAlignment = .left
    ) {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: color,
            .paragraphStyle: style,
        ]
        let ns = text as NSString
        let measured = ns.size(withAttributes: attrs)
        let y = rect.minY + max(0, (rect.height - measured.height) / 2.0)
        ns.draw(in: NSRect(x: rect.minX, y: y, width: rect.width, height: measured.height + 1), withAttributes: attrs)
    }

    static func drawTile(
        in rect: NSRect,
        selection: MenuBarIconSelection,
        iconStore: MenuBarIconStore,
        iconSize: CGFloat,
        isSelected: Bool,
        isHovered: Bool,
        isDefaultBadge: Bool,
        isDark: Bool,
        ctx: CGContext
    ) {
        let fillColor: NSColor
        let strokeColor: NSColor
        let lineWidth: CGFloat

        if isSelected {
            fillColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.24 : 0.14)
            strokeColor = NSColor.controlAccentColor.withAlphaComponent(isDark ? 0.90 : 0.82)
            lineWidth = 1.4
        } else if isHovered {
            fillColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.13 : 0.085)
            strokeColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.24 : 0.18)
            lineWidth = 0.85
        } else {
            fillColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.055 : 0.036)
            strokeColor = NSColor.labelColor.withAlphaComponent(isDark ? 0.10 : 0.075)
            lineWidth = 0.65
        }

        drawContinuousRoundedRect(rect, radius: 8.0, fill: fillColor, stroke: strokeColor, lineWidth: lineWidth)

        let iconRect = NSRect(
            x: (rect.midX - iconSize / 2.0).rounded(),
            y: (rect.midY - iconSize / 2.0).rounded(),
            width: iconSize,
            height: iconSize
        )
        let tint: NSColor = isSelected
            ? NSColor.controlAccentColor
            : NSColor.labelColor.withAlphaComponent(isHovered ? 1.0 : 0.90)
        drawCachedIcon(selection: selection, iconStore: iconStore, in: iconRect, tint: tint, in: ctx)

        if isDefaultBadge {
            let dotSize: CGFloat = 4.5
            let dotRect = NSRect(x: rect.maxX - dotSize - 3.5, y: rect.minY + 3.5, width: dotSize, height: dotSize)
            let dotColor = isSelected
                ? NSColor.controlAccentColor
                : NSColor.secondaryLabelColor.withAlphaComponent(0.55)
            dotColor.setFill()
            NSBezierPath(ovalIn: dotRect).fill()
        }
    }
}

// MARK: - 1. Compact Status / Update Header View (Top of Right-Click NSMenu, 252pt rail)

@MainActor
final class StatusBarMenuHeaderView: NSView {
    static let normalSize = NSSize(width: 252, height: 32)
    static let updateSize = NSSize(width: 252, height: 38)

    private let updater: UpdateManager
    private let store: NousStore
    private let onToggleMaster: () -> Void
    private let onTriggerUpdate: () -> Void

    private var isActionHovered = false
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }

    init(
        store: NousStore = .shared,
        updater: UpdateManager = .shared,
        onToggleMaster: @escaping () -> Void,
        onTriggerUpdate: @escaping () -> Void
    ) {
        self.store = store
        self.updater = updater
        self.onToggleMaster = onToggleMaster
        self.onTriggerUpdate = onTriggerUpdate
        let size = updater.state.hasUnreadUpdate ? Self.updateSize : Self.normalSize
        super.init(frame: NSRect(origin: .zero, size: size))
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private var actionPillRect: NSRect {
        if updater.state.hasUnreadUpdate {
            return NSRect(x: 10, y: 4, width: bounds.width - 20, height: bounds.height - 8)
        }
        return NSRect(x: bounds.width - 14 - 66, y: 5, width: 66, height: 22)
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let hovered = actionPillRect.contains(pt)
        if hovered != isActionHovered {
            isActionHovered = hovered
            needsDisplay = true
        }
    }

    override func mouseExited(with event: NSEvent) {
        if isActionHovered {
            isActionHovered = false
            needsDisplay = true
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        guard actionPillRect.contains(pt) else { return }
        if updater.state.hasUnreadUpdate {
            onTriggerUpdate()
        } else {
            onToggleMaster()
            needsDisplay = true
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        let dark = StatusMenuDrawing.isDark(self)

        if case .available(let manifest) = updater.state {
            let card = actionPillRect
            let fill = NSColor.controlAccentColor.withAlphaComponent(isActionHovered ? (dark ? 0.28 : 0.20) : (dark ? 0.20 : 0.13))
            let stroke = NSColor.controlAccentColor.withAlphaComponent(isActionHovered ? 0.65 : 0.42)
            StatusMenuDrawing.drawContinuousRoundedRect(card, radius: 8.5, fill: fill, stroke: stroke, lineWidth: 0.85)

            // Vivid coral-red dot
            let dotRect = NSRect(x: card.minX + 9, y: card.midY - 3, width: 6, height: 6)
            NSColor.systemRed.setFill()
            NSBezierPath(ovalIn: dotRect).fill()

            StatusMenuDrawing.drawText(
                "发现新版本 v\(manifest.version)",
                in: NSRect(x: card.minX + 20, y: card.minY, width: card.width - 84, height: card.height),
                font: .systemFont(ofSize: 11.5, weight: .semibold),
                color: .labelColor
            )

            let ctaRect = NSRect(x: card.maxX - 58, y: card.midY - 9.5, width: 52, height: 19)
            StatusMenuDrawing.drawContinuousRoundedRect(ctaRect, radius: 9.5, fill: .controlAccentColor, stroke: nil)
            StatusMenuDrawing.drawText(
                L10n.tr("更新"),
                in: ctaRect,
                font: .systemFont(ofSize: 10.5, weight: .semibold),
                color: .white,
                alignment: .center
            )
            return
        }

        let leftTitle = AppIdentity.name
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        let titleWidth = ceil((leftTitle as NSString).size(withAttributes: [.font: titleFont]).width)
        StatusMenuDrawing.drawText(
            leftTitle,
            in: NSRect(x: 14, y: 0, width: titleWidth, height: bounds.height),
            font: titleFont,
            color: .labelColor
        )
        StatusMenuDrawing.drawText(
            "v\(updater.currentVersion)",
            in: NSRect(x: 14 + titleWidth + 7, y: 0.5, width: 64, height: bounds.height),
            font: .monospacedDigitSystemFont(ofSize: 10.5, weight: .medium),
            color: .secondaryLabelColor
        )

        let pill = actionPillRect
        let pillFill = NSColor.labelColor.withAlphaComponent(isActionHovered ? (dark ? 0.14 : 0.09) : (dark ? 0.075 : 0.05))
        let pillStroke = NSColor.labelColor.withAlphaComponent(isActionHovered ? 0.22 : 0.11)
        StatusMenuDrawing.drawContinuousRoundedRect(pill, radius: pill.height / 2.0, fill: pillFill, stroke: pillStroke, lineWidth: 0.65)

        let isRunning = store.isMasterEnabled
        let dotColor: NSColor = !store.accessibilityTrusted ? .systemOrange : (isRunning ? .systemGreen : .tertiaryLabelColor)
        let dotRect = NSRect(x: pill.minX + 8.5, y: pill.midY - 3, width: 6, height: 6)
        dotColor.setFill()
        NSBezierPath(ovalIn: dotRect).fill()

        let statusText = L10n.tr(!store.accessibilityTrusted ? "待授权" : (isRunning ? "运行中" : "已暂停"))
        StatusMenuDrawing.drawText(
            statusText,
            in: NSRect(x: pill.minX + 18, y: pill.minY, width: pill.width - 24, height: pill.height),
            font: .systemFont(ofSize: 10.5, weight: .medium),
            color: isRunning ? .labelColor : .secondaryLabelColor
        )
    }
}

// MARK: - 2. Pure AppKit 6×2 Visual Quick-Pick Grid (Zero-Lag, 14pt Native Rail)

@MainActor
final class StatusBarQuickIconNSView: NSView {
    static let preferredSize = NSSize(width: 252, height: 96)

    private let iconStore: MenuBarIconStore
    private let onSelectIcon: (MenuBarIconSelection, Bool) -> Void // (selection, shouldCloseMenu)

    private var selections: [MenuBarIconSelection]
    private var hoveredTileIndex: Int?
    private var trackingArea: NSTrackingArea?
    private var cancellables = Set<AnyCancellable>()

    private let outerX: CGFloat = 14
    private let cols = 6
    private let tileW: CGFloat = 34
    private let tileH: CGFloat = 30
    private let gapX: CGFloat = 4
    private let gapY: CGFloat = 4
    private let gridTop: CGFloat = 25

    override var isFlipped: Bool { true }

    init(
        iconStore: MenuBarIconStore = .shared,
        onSelectIcon: @escaping (MenuBarIconSelection, Bool) -> Void
    ) {
        self.iconStore = iconStore
        self.onSelectIcon = onSelectIcon
        self.selections = iconStore.quickGridSelections
        super.init(frame: NSRect(origin: .zero, size: Self.preferredSize))

        // Strictly post-mutation synchronous signal (never reads stale @Published willSet values!)
        iconStore.didChange
            .sink { [weak self] in
                guard let self else { return }
                self.selections = self.iconStore.quickGridSelections
                if let hovered = self.hoveredTileIndex, !self.selections.indices.contains(hovered) {
                    self.hoveredTileIndex = nil
                }
                self.needsDisplay = true
                self.displayIfNeeded()
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func tileRect(at idx: Int) -> NSRect {
        let r = idx / cols
        let c = idx % cols
        return NSRect(
            x: outerX + CGFloat(c) * (tileW + gapX),
            y: gridTop + CGFloat(r) * (tileH + gapY),
            width: tileW,
            height: tileH
        )
    }

    private func hitTileIndex(at pt: NSPoint) -> Int? {
        for idx in 0..<selections.count {
            if tileRect(at: idx).contains(pt) { return idx }
        }
        return nil
    }

    private var headerCaptionRect: NSRect {
        NSRect(x: outerX + 74, y: 3, width: bounds.width - outerX * 2 - 74, height: 19)
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let newTile = hitTileIndex(at: pt)
        if newTile != hoveredTileIndex {
            let oldTile = hoveredTileIndex
            hoveredTileIndex = newTile
            if let oldTile { setNeedsDisplay(tileRect(at: oldTile).insetBy(dx: -2, dy: -2)) }
            if let newTile { setNeedsDisplay(tileRect(at: newTile).insetBy(dx: -2, dy: -2)) }
            setNeedsDisplay(headerCaptionRect)
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let oldTile = hoveredTileIndex {
            hoveredTileIndex = nil
            setNeedsDisplay(tileRect(at: oldTile).insetBy(dx: -2, dy: -2))
            setNeedsDisplay(headerCaptionRect)
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        if let idx = hitTileIndex(at: pt) {
            let sel = selections[idx]
            let shouldClose = (event.clickCount >= 2)
            onSelectIcon(sel, shouldClose)
            needsDisplay = true
            displayIfNeeded()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = StatusMenuDrawing.isDark(self)

        // 1. Micro header: "菜单栏图标" + live hovered/selected name
        if dirtyRect.intersects(NSRect(x: 0, y: 0, width: bounds.width, height: gridTop)) {
            StatusMenuDrawing.drawText(
                L10n.tr("菜单栏图标"),
                in: NSRect(x: outerX, y: 5, width: 108, height: 15),
                font: .systemFont(ofSize: 10.5, weight: .semibold),
                color: .secondaryLabelColor
            )
            let caption: String
            let captionColor: NSColor
            if let h = hoveredTileIndex, selections.indices.contains(h) {
                caption = iconStore.title(for: selections[h])
                captionColor = .controlAccentColor
            } else {
                caption = iconStore.currentSelectionTitle
                captionColor = .secondaryLabelColor
            }
            StatusMenuDrawing.drawText(
                caption,
                in: NSRect(x: outerX + 80, y: 5, width: bounds.width - outerX * 2 - 80, height: 15),
                font: .systemFont(ofSize: 10.5, weight: .medium),
                color: captionColor,
                alignment: .right
            )
        }

        // 2. 6×2 Visual Icon Tiles (dirty-rect culled + pre-baked 2x CGImage blits!)
        for (idx, sel) in selections.enumerated() {
            let rect = tileRect(at: idx)
            guard rect.intersects(dirtyRect) else { continue }
            StatusMenuDrawing.drawTile(
                in: rect,
                selection: sel,
                iconStore: iconStore,
                iconSize: 18,
                isSelected: iconStore.selection == sel,
                isHovered: hoveredTileIndex == idx,
                isDefaultBadge: sel == .defaultLiquid,
                isDark: dark,
                ctx: ctx
            )
        }
    }
}

// MARK: - 3. Pure AppKit Side-Expanding Full 8×8 Icon Submenu Grid (Zero Scroll, Demand-Paged Custom Overflow, 120Hz Hover)

@MainActor
final class StatusBarFullIconSubmenuNSView: NSView {
    static let preferredSize = NSSize(width: 432, height: 393)

    private static let pageSize = 64
    private static let builtInSelections: [MenuBarIconSelection] =
        [.defaultLiquid] + MenuBarIconStore.presets.map { .preset($0.id) }

    private enum PagerButton: Equatable {
        case prev
        case next
    }

    private let iconStore: MenuBarIconStore
    private let onSelectIcon: (MenuBarIconSelection, Bool) -> Void

    private var allSelections: [MenuBarIconSelection] = []
    private var currentPage = 0
    private var hoveredTileIndex: Int?
    private var hoveredPager: PagerButton?
    private var trackingArea: NSTrackingArea?
    private var cancellables = Set<AnyCancellable>()

    private let outerX: CGFloat = 14
    private let cols = 8
    private let tileW: CGFloat = 46
    private let tileH: CGFloat = 36
    private let gapX: CGFloat = 5.14
    private let gapY: CGFloat = 4.5
    private let gridTop: CGFloat = 32
    private let footerTop: CGFloat = 364

    override var isFlipped: Bool { true }

    init(
        iconStore: MenuBarIconStore = .shared,
        onSelectIcon: @escaping (MenuBarIconSelection, Bool) -> Void
    ) {
        self.iconStore = iconStore
        self.onSelectIcon = onSelectIcon
        super.init(frame: NSRect(origin: .zero, size: Self.preferredSize))
        rebuildSelections()

        iconStore.didChange
            .sink { [weak self] in
                guard let self else { return }
                self.rebuildSelections()
                self.needsDisplay = true
                self.displayIfNeeded()
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private var pageCount: Int {
        max(1, (allSelections.count + Self.pageSize - 1) / Self.pageSize)
    }

    private var canGoPrev: Bool {
        pageCount > 1 && currentPage > 0
    }

    private var canGoNext: Bool {
        pageCount > 1 && (currentPage + 1) < pageCount
    }

    private var currentPageStart: Int {
        min(currentPage * Self.pageSize, allSelections.count)
    }

    private var currentPageCount: Int {
        min(Self.pageSize, max(0, allSelections.count - currentPageStart))
    }

    private func selectionOnCurrentPage(at localIndex: Int) -> MenuBarIconSelection? {
        guard localIndex >= 0 && localIndex < currentPageCount else { return nil }
        return allSelections[currentPageStart + localIndex]
    }

    private func rebuildSelections() {
        if iconStore.customIcons.isEmpty {
            allSelections = Self.builtInSelections
        } else {
            var list = Self.builtInSelections
            list.reserveCapacity(Self.builtInSelections.count + iconStore.customIcons.count)
            for custom in iconStore.customIcons {
                list.append(.custom(custom.id))
            }
            allSelections = list
        }
        let maxPage = max(0, pageCount - 1)
        if currentPage > maxPage {
            currentPage = maxPage
        }
        if let hovered = hoveredTileIndex, hovered >= currentPageCount {
            hoveredTileIndex = nil
        }
        if hoveredPager == .prev && !canGoPrev {
            hoveredPager = nil
        } else if hoveredPager == .next && !canGoNext {
            hoveredPager = nil
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea { removeTrackingArea(existing) }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    private func tileRect(at idx: Int) -> NSRect {
        let r = idx / cols
        let c = idx % cols
        return NSRect(
            x: (outerX + CGFloat(c) * (tileW + gapX)).rounded(),
            y: gridTop + CGFloat(r) * (tileH + gapY),
            width: tileW,
            height: tileH
        )
    }

    private var prevPageButtonRect: NSRect {
        NSRect(x: bounds.width - outerX - 136, y: footerTop, width: 46, height: 22)
    }

    private var pageIndicatorRect: NSRect {
        NSRect(x: bounds.width - outerX - 87, y: footerTop, width: 38, height: 22)
    }

    private var nextPageButtonRect: NSRect {
        NSRect(x: bounds.width - outerX - 46, y: footerTop, width: 46, height: 22)
    }

    private func pagerRect(for button: PagerButton) -> NSRect {
        switch button {
        case .prev: return prevPageButtonRect
        case .next: return nextPageButtonRect
        }
    }

    private func hitEnabledPagerButton(at pt: NSPoint) -> PagerButton? {
        guard pageCount > 1 else { return nil }
        if canGoPrev && prevPageButtonRect.contains(pt) { return .prev }
        if canGoNext && nextPageButtonRect.contains(pt) { return .next }
        return nil
    }

    private var headerBandRect: NSRect {
        NSRect(x: 0, y: 0, width: bounds.width, height: 30)
    }

    private var footerBandRect: NSRect {
        NSRect(x: 0, y: footerTop - 8, width: bounds.width, height: bounds.height - (footerTop - 8))
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let count = currentPageCount
        var newTile: Int?
        for idx in 0..<count where tileRect(at: idx).contains(pt) {
            newTile = idx
            break
        }
        let newPager = hitEnabledPagerButton(at: pt)

        // Surgical dirty-rect invalidation: redraw ONLY the 2 changed tiles + caption (<0.08ms!)
        if newTile != hoveredTileIndex {
            let oldTile = hoveredTileIndex
            hoveredTileIndex = newTile
            if let oldTile { setNeedsDisplay(tileRect(at: oldTile).insetBy(dx: -2, dy: -2)) }
            if let newTile { setNeedsDisplay(tileRect(at: newTile).insetBy(dx: -2, dy: -2)) }
            setNeedsDisplay(headerBandRect)
        }
        if newPager != hoveredPager {
            let oldPager = hoveredPager
            hoveredPager = newPager
            if let oldPager { setNeedsDisplay(pagerRect(for: oldPager).insetBy(dx: -2, dy: -2)) }
            if let newPager { setNeedsDisplay(pagerRect(for: newPager).insetBy(dx: -2, dy: -2)) }
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let oldTile = hoveredTileIndex {
            hoveredTileIndex = nil
            setNeedsDisplay(tileRect(at: oldTile).insetBy(dx: -2, dy: -2))
            setNeedsDisplay(headerBandRect)
        }
        if let oldPager = hoveredPager {
            hoveredPager = nil
            setNeedsDisplay(pagerRect(for: oldPager).insetBy(dx: -2, dy: -2))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)

        // 1. Demand-paged navigation (only active when total > 64; out-of-bounds disabled)
        if pageCount > 1 {
            if prevPageButtonRect.contains(pt) {
                if canGoPrev {
                    currentPage -= 1
                    hoveredTileIndex = nil
                    hoveredPager = hitEnabledPagerButton(at: pt)
                    needsDisplay = true
                    displayIfNeeded()
                }
                return
            }
            if nextPageButtonRect.contains(pt) {
                if canGoNext {
                    currentPage += 1
                    hoveredTileIndex = nil
                    hoveredPager = hitEnabledPagerButton(at: pt)
                    needsDisplay = true
                    displayIfNeeded()
                }
                return
            }
        }

        // 2. Icon tile selection (single-click live preview; double-click closes menu!)
        let count = currentPageCount
        for idx in 0..<count where tileRect(at: idx).contains(pt) {
            if let sel = selectionOnCurrentPage(at: idx) {
                let shouldClose = (event.clickCount >= 2)
                onSelectIcon(sel, shouldClose)
                needsDisplay = true
                displayIfNeeded()
            }
            return
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = StatusMenuDrawing.isDark(self)
        let count = currentPageCount

        // 1. Header: title + live hovered / selected bilingual name
        if dirtyRect.intersects(headerBandRect) {
            StatusMenuDrawing.drawText(
                "全部图标（\(MenuBarIconStore.presets.count) 款矢量 + 默认）",
                in: NSRect(x: outerX, y: 10, width: 190, height: 16),
                font: .systemFont(ofSize: 11, weight: .semibold),
                color: .secondaryLabelColor
            )

            let rightText: String
            let rightColor: NSColor
            if let h = hoveredTileIndex, let sel = selectionOnCurrentPage(at: h) {
                if case .preset(let id) = sel, let p = MenuBarIconStore.preset(for: id) {
                    rightText = "\(p.title) · \(p.englishTitle)"
                } else {
                    rightText = iconStore.title(for: sel)
                }
                rightColor = .controlAccentColor
            } else {
                rightText = "当前：\(iconStore.currentSelectionTitle)"
                rightColor = .secondaryLabelColor
            }
            StatusMenuDrawing.drawText(
                rightText,
                in: NSRect(x: outerX + 190, y: 10, width: bounds.width - outerX * 2 - 190, height: 16),
                font: .systemFont(ofSize: 10.5, weight: .medium),
                color: rightColor,
                alignment: .right
            )
        }

        // 2. 8×8 Zero-Scroll Visual Icon Grid (dirty-rect culled + microsecond CGImage blits!)
        for idx in 0..<count {
            let rect = tileRect(at: idx)
            guard rect.intersects(dirtyRect), let sel = selectionOnCurrentPage(at: idx) else { continue }
            StatusMenuDrawing.drawTile(
                in: rect,
                selection: sel,
                iconStore: iconStore,
                iconSize: 20,
                isSelected: iconStore.selection == sel,
                isHovered: hoveredTileIndex == idx,
                isDefaultBadge: sel == .defaultLiquid,
                isDark: dark,
                ctx: ctx
            )
        }

        // 3. Subtle Footer Divider + Guidance + Demand-Only Pagination (shown strictly when total > 64)
        if dirtyRect.intersects(footerBandRect) {
            let sepRect = NSRect(x: outerX, y: footerTop - 6, width: bounds.width - outerX * 2, height: 0.5)
            NSColor.separatorColor.withAlphaComponent(0.45).setFill()
            sepRect.fill()

            StatusMenuDrawing.drawText(
                L10n.tr("单击实时预览 · 双击或点外部完成"),
                in: NSRect(x: outerX, y: footerTop, width: 240, height: 22),
                font: .systemFont(ofSize: 10, weight: .regular),
                color: .tertiaryLabelColor
            )

            if pageCount > 1 {
                drawPagerButton(
                    title: L10n.tr("‹ 上页"),
                    in: prevPageButtonRect,
                    isEnabled: canGoPrev,
                    isHovered: hoveredPager == .prev,
                    isDark: dark
                )
                StatusMenuDrawing.drawText(
                    "\(currentPage + 1) / \(pageCount)",
                    in: pageIndicatorRect,
                    font: .monospacedDigitSystemFont(ofSize: 10, weight: .medium),
                    color: .secondaryLabelColor,
                    alignment: .center
                )
                drawPagerButton(
                    title: L10n.tr("下页 ›"),
                    in: nextPageButtonRect,
                    isEnabled: canGoNext,
                    isHovered: hoveredPager == .next,
                    isDark: dark
                )
            }
        }
    }

    private func drawPagerButton(
        title: String,
        in rect: NSRect,
        isEnabled: Bool,
        isHovered: Bool,
        isDark: Bool
    ) {
        let fill: NSColor
        let stroke: NSColor
        let textColor: NSColor
        if !isEnabled {
            fill = NSColor.labelColor.withAlphaComponent(isDark ? 0.025 : 0.018)
            stroke = NSColor.labelColor.withAlphaComponent(isDark ? 0.05 : 0.04)
            textColor = .disabledControlTextColor
        } else if isHovered {
            fill = NSColor.labelColor.withAlphaComponent(isDark ? 0.14 : 0.09)
            stroke = NSColor.labelColor.withAlphaComponent(0.22)
            textColor = .labelColor
        } else {
            fill = NSColor.labelColor.withAlphaComponent(isDark ? 0.07 : 0.045)
            stroke = NSColor.labelColor.withAlphaComponent(0.11)
            textColor = .secondaryLabelColor
        }
        StatusMenuDrawing.drawContinuousRoundedRect(rect, radius: rect.height / 2.0, fill: fill, stroke: stroke, lineWidth: 0.65)
        StatusMenuDrawing.drawText(
            title,
            in: rect,
            font: .systemFont(ofSize: 10, weight: .medium),
            color: textColor,
            alignment: .center
        )
    }
}
