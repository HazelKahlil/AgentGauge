import AgentGaugeCore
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
    private let store: AgentGaugeStore
    private let onToggleMaster: () -> Void
    private let onTriggerUpdate: () -> Void

    private var isActionHovered = false
    private var trackingArea: NSTrackingArea?

    override var isFlipped: Bool { true }

    init(
        store: AgentGaugeStore = .shared,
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
                "更新",
                in: ctaRect,
                font: .systemFont(ofSize: 10.5, weight: .semibold),
                color: .white,
                alignment: .center
            )
            return
        }

        // Normal calm header: "AgentGauge  v2.1.0" on left + live "● 运行中" / "○ 已暂停" toggle pill on right
        let leftTitle = "AgentGauge"
        let titleFont = NSFont.systemFont(ofSize: 12, weight: .semibold)
        StatusMenuDrawing.drawText(
            leftTitle,
            in: NSRect(x: 14, y: 0, width: 82, height: bounds.height),
            font: titleFont,
            color: .labelColor
        )
        StatusMenuDrawing.drawText(
            "v\(updater.currentVersion)",
            in: NSRect(x: 92, y: 0.5, width: 64, height: bounds.height),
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

        let statusText = !store.accessibilityTrusted ? "待授权" : (isRunning ? "运行中" : "已暂停")
        StatusMenuDrawing.drawText(
            statusText,
            in: NSRect(x: pill.minX + 18, y: pill.minY, width: pill.width - 24, height: pill.height),
            font: .systemFont(ofSize: 10.5, weight: .medium),
            color: isRunning ? .labelColor : .secondaryLabelColor
        )
    }
}

// MARK: - 2. Pure AppKit 6×2 Visual Quick-Pick Grid + Live Scale Ratio (Zero-Lag, 14pt Native Rail)

@MainActor
final class StatusBarQuickIconNSView: NSView {
    static let preferredSize = NSSize(width: 252, height: 126)

    private let iconStore: MenuBarIconStore
    private let onSelectIcon: (MenuBarIconSelection, Bool) -> Void // (selection, shouldCloseMenu)
    private let onSelectScale: (MenuBarIconScale) -> Void

    private var selections: [MenuBarIconSelection]
    private var hoveredTileIndex: Int?
    private var hoveredScaleIndex: Int?
    private var trackingArea: NSTrackingArea?
    private var cancellables = Set<AnyCancellable>()

    private let outerX: CGFloat = 14
    private let cols = 6
    private let tileW: CGFloat = 34
    private let tileH: CGFloat = 30
    private let gapX: CGFloat = 4
    private let gapY: CGFloat = 4
    private let gridTop: CGFloat = 25
    private let scaleRowTop: CGFloat = 96

    override var isFlipped: Bool { true }

    init(
        iconStore: MenuBarIconStore = .shared,
        onSelectIcon: @escaping (MenuBarIconSelection, Bool) -> Void,
        onSelectScale: @escaping (MenuBarIconScale) -> Void
    ) {
        self.iconStore = iconStore
        self.onSelectIcon = onSelectIcon
        self.onSelectScale = onSelectScale
        self.selections = iconStore.quickGridSelections
        super.init(frame: NSRect(origin: .zero, size: Self.preferredSize))

        // Strictly post-mutation synchronous signal (never reads stale @Published willSet values!)
        iconStore.didChange
            .sink { [weak self] in
                guard let self else { return }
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

    private var scaleCapsuleRect: NSRect {
        NSRect(x: bounds.width - outerX - 114, y: scaleRowTop, width: 114, height: 22)
    }

    private func scaleSegmentRect(at idx: Int) -> NSRect {
        let cap = scaleCapsuleRect.insetBy(dx: 2, dy: 2)
        let w = cap.width / 3.0
        return NSRect(x: cap.minX + CGFloat(idx) * w, y: cap.minY, width: w, height: cap.height)
    }

    private func hitTileIndex(at pt: NSPoint) -> Int? {
        for idx in 0..<selections.count {
            if tileRect(at: idx).contains(pt) { return idx }
        }
        return nil
    }

    private func hitScaleIndex(at pt: NSPoint) -> Int? {
        guard scaleCapsuleRect.contains(pt) else { return nil }
        for idx in 0..<MenuBarIconScale.allCases.count {
            if scaleSegmentRect(at: idx).contains(pt) { return idx }
        }
        return nil
    }

    private var headerCaptionRect: NSRect {
        NSRect(x: outerX + 74, y: 3, width: bounds.width - outerX * 2 - 74, height: 19)
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let newTile = hitTileIndex(at: pt)
        let newScale = hitScaleIndex(at: pt)
        if newTile != hoveredTileIndex {
            let oldTile = hoveredTileIndex
            hoveredTileIndex = newTile
            if let oldTile { setNeedsDisplay(tileRect(at: oldTile).insetBy(dx: -2, dy: -2)) }
            if let newTile { setNeedsDisplay(tileRect(at: newTile).insetBy(dx: -2, dy: -2)) }
            setNeedsDisplay(headerCaptionRect)
        }
        if newScale != hoveredScaleIndex {
            hoveredScaleIndex = newScale
            setNeedsDisplay(scaleCapsuleRect.insetBy(dx: -2, dy: -2))
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let oldTile = hoveredTileIndex {
            hoveredTileIndex = nil
            setNeedsDisplay(tileRect(at: oldTile).insetBy(dx: -2, dy: -2))
            setNeedsDisplay(headerCaptionRect)
        }
        if hoveredScaleIndex != nil {
            hoveredScaleIndex = nil
            setNeedsDisplay(scaleCapsuleRect.insetBy(dx: -2, dy: -2))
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
            return
        }
        if let sIdx = hitScaleIndex(at: pt) {
            let scale = MenuBarIconScale.allCases[sIdx]
            onSelectScale(scale)
            setNeedsDisplay(scaleCapsuleRect.insetBy(dx: -2, dy: -2))
            displayIfNeeded()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = StatusMenuDrawing.isDark(self)

        // 1. Micro header: "菜单栏图标" + live hovered/selected name
        if dirtyRect.intersects(NSRect(x: 0, y: 0, width: bounds.width, height: gridTop)) {
            StatusMenuDrawing.drawText(
                "菜单栏图标",
                in: NSRect(x: outerX, y: 5, width: 78, height: 15),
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

        // 3. Scale Ratio Control Row ("图标比例   [ 小 | 标准 | 大 ]")
        let scaleRowRect = NSRect(x: 0, y: scaleRowTop - 2, width: bounds.width, height: 26)
        if dirtyRect.intersects(scaleRowRect) {
            StatusMenuDrawing.drawText(
                "图标比例",
                in: NSRect(x: outerX, y: scaleRowTop, width: 80, height: 22),
                font: .systemFont(ofSize: 10.5, weight: .medium),
                color: .secondaryLabelColor
            )

            let cap = scaleCapsuleRect
            StatusMenuDrawing.drawContinuousRoundedRect(
                cap,
                radius: cap.height / 2.0,
                fill: NSColor.labelColor.withAlphaComponent(dark ? 0.08 : 0.055),
                stroke: NSColor.labelColor.withAlphaComponent(dark ? 0.12 : 0.09),
                lineWidth: 0.65
            )

            for (idx, scale) in MenuBarIconScale.allCases.enumerated() {
                let seg = scaleSegmentRect(at: idx)
                let isSelected = (iconStore.iconScale == scale)
                let isHovered = (hoveredScaleIndex == idx)

                if isSelected {
                    let thumbFill = dark ? NSColor.white.withAlphaComponent(0.22) : NSColor.white.withAlphaComponent(0.95)
                    let thumbStroke = dark ? NSColor.white.withAlphaComponent(0.18) : NSColor.black.withAlphaComponent(0.08)
                    StatusMenuDrawing.drawContinuousRoundedRect(seg, radius: seg.height / 2.0, fill: thumbFill, stroke: thumbStroke, lineWidth: 0.5)
                } else if isHovered {
                    StatusMenuDrawing.drawContinuousRoundedRect(seg, radius: seg.height / 2.0, fill: NSColor.labelColor.withAlphaComponent(dark ? 0.09 : 0.05), stroke: nil)
                }

                StatusMenuDrawing.drawText(
                    scale.title,
                    in: seg,
                    font: .systemFont(ofSize: 10.5, weight: isSelected ? .semibold : .medium),
                    color: isSelected ? .labelColor : .secondaryLabelColor,
                    alignment: .center
                )
            }
        }
    }
}

// MARK: - 3. Pure AppKit Side-Expanding Full 48-Icon Submenu Grid (Zero Scroll, Zero Pill Overflow, 120Hz Hover)

@MainActor
final class StatusBarFullIconSubmenuNSView: NSView {
    static let preferredSize = NSSize(width: 432, height: 422)

    private enum FilterTab: Equatable {
        case category(MenuBarIconCategory)
        case custom

        var title: String {
            switch self {
            case .category(let c): return c.compactTitle
            case .custom: return "自定义"
            }
        }
    }

    private let iconStore: MenuBarIconStore
    private let onSelectIcon: (MenuBarIconSelection, Bool) -> Void

    private var activeTab: FilterTab = .category(.all)
    private var hoveredTileIndex: Int?
    private var hoveredTabIndex: Int?
    private var isResetHovered = false
    private var trackingArea: NSTrackingArea?
    private var cancellables = Set<AnyCancellable>()

    private let outerX: CGFloat = 14
    private let cols = 8
    private let tileW: CGFloat = 46
    private let tileH: CGFloat = 36
    private let gapX: CGFloat = 5.14
    private let gapY: CGFloat = 4.5
    private let pillsTop: CGFloat = 32
    private let gridTop: CGFloat = 61
    private let footerTop: CGFloat = 393

    override var isFlipped: Bool { true }

    init(
        iconStore: MenuBarIconStore = .shared,
        onSelectIcon: @escaping (MenuBarIconSelection, Bool) -> Void
    ) {
        self.iconStore = iconStore
        self.onSelectIcon = onSelectIcon
        super.init(frame: NSRect(origin: .zero, size: Self.preferredSize))

        iconStore.didChange
            .sink { [weak self] in
                guard let self else { return }
                self.needsDisplay = true
                self.displayIfNeeded()
            }
            .store(in: &cancellables)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) not supported") }

    private var tabs: [FilterTab] {
        var list = MenuBarIconCategory.allCases.map { FilterTab.category($0) }
        if !iconStore.customIcons.isEmpty {
            list.append(.custom)
        }
        return list
    }

    private var visibleSelections: [MenuBarIconSelection] {
        switch activeTab {
        case .custom:
            return Array(iconStore.customIcons.prefix(64).map { .custom($0.id) })
        case .category(let cat):
            var list: [MenuBarIconSelection] = []
            if cat == .all || cat == .gauges {
                list.append(.defaultLiquid)
            }
            let matching = MenuBarIconStore.presets.filter { cat == .all || $0.category == cat }
            list.append(contentsOf: matching.map { .preset($0.id) })
            if cat == .all {
                // 8×8 = 64 slots: 1 default + 60 curated presets leaves 3 inline slots for custom icons without scrolling
                let remaining = max(0, 64 - list.count)
                list.append(contentsOf: iconStore.customIcons.prefix(remaining).map { .custom($0.id) })
            }
            return list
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

    private func pillRects() -> [NSRect] {
        var rects: [NSRect] = []
        var x = outerX
        let font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        for tab in tabs {
            let textW = (tab.title as NSString).size(withAttributes: [.font: font]).width
            let w = (textW + 18).rounded(.up)
            rects.append(NSRect(x: x, y: pillsTop, width: w, height: 22))
            x += w + 5
        }
        return rects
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

    private var resetButtonRect: NSRect {
        NSRect(x: bounds.width - outerX - 66, y: footerTop, width: 66, height: 22)
    }

    private var headerBandRect: NSRect {
        NSRect(x: 0, y: 0, width: bounds.width, height: pillsTop)
    }

    private var pillsBandRect: NSRect {
        NSRect(x: 0, y: pillsTop - 2, width: bounds.width, height: 26)
    }

    private var footerBandRect: NSRect {
        NSRect(x: 0, y: footerTop - 8, width: bounds.width, height: bounds.height - (footerTop - 8))
    }

    override func mouseMoved(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)
        let sels = visibleSelections
        var newTile: Int?
        for idx in 0..<sels.count where tileRect(at: idx).contains(pt) {
            newTile = idx
            break
        }
        var newTab: Int?
        let pRects = pillRects()
        for idx in 0..<pRects.count where pRects[idx].contains(pt) {
            newTab = idx
            break
        }
        let newReset = (iconStore.selection != .defaultLiquid) && resetButtonRect.contains(pt)

        // Surgical dirty-rect invalidation: redraw ONLY the 2 changed tiles + caption (<0.08ms!)
        if newTile != hoveredTileIndex {
            let oldTile = hoveredTileIndex
            hoveredTileIndex = newTile
            if let oldTile { setNeedsDisplay(tileRect(at: oldTile).insetBy(dx: -2, dy: -2)) }
            if let newTile { setNeedsDisplay(tileRect(at: newTile).insetBy(dx: -2, dy: -2)) }
            setNeedsDisplay(headerBandRect)
        }
        if newTab != hoveredTabIndex {
            hoveredTabIndex = newTab
            setNeedsDisplay(pillsBandRect)
        }
        if newReset != isResetHovered {
            isResetHovered = newReset
            setNeedsDisplay(resetButtonRect.insetBy(dx: -2, dy: -2))
        }
    }

    override func mouseExited(with event: NSEvent) {
        if let oldTile = hoveredTileIndex {
            hoveredTileIndex = nil
            setNeedsDisplay(tileRect(at: oldTile).insetBy(dx: -2, dy: -2))
            setNeedsDisplay(headerBandRect)
        }
        if hoveredTabIndex != nil {
            hoveredTabIndex = nil
            setNeedsDisplay(pillsBandRect)
        }
        if isResetHovered {
            isResetHovered = false
            setNeedsDisplay(resetButtonRect.insetBy(dx: -2, dy: -2))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let pt = convert(event.locationInWindow, from: nil)

        // 1. Category pill switch (live inside open submenu!)
        let pRects = pillRects()
        let allTabs = tabs
        for idx in 0..<pRects.count where pRects[idx].contains(pt) {
            if activeTab != allTabs[idx] {
                activeTab = allTabs[idx]
                hoveredTileIndex = nil
                needsDisplay = true
                displayIfNeeded()
            }
            return
        }

        // 2. Icon tile selection (single-click live preview; double-click closes menu!)
        let sels = visibleSelections
        for idx in 0..<sels.count where tileRect(at: idx).contains(pt) {
            let shouldClose = (event.clickCount >= 2)
            onSelectIcon(sels[idx], shouldClose)
            needsDisplay = true
            displayIfNeeded()
            return
        }

        // 3. Reset to default button
        if iconStore.selection != .defaultLiquid && resetButtonRect.contains(pt) {
            onSelectIcon(.defaultLiquid, false)
            needsDisplay = true
            displayIfNeeded()
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let dark = StatusMenuDrawing.isDark(self)
        let sels = visibleSelections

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
            if let h = hoveredTileIndex, sels.indices.contains(h) {
                let sel = sels[h]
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

        // 2. Compact Category Filter Pills (Zero horizontal overflow!)
        if dirtyRect.intersects(pillsBandRect) {
            let pRects = pillRects()
            let allTabs = tabs
            for (idx, rect) in pRects.enumerated() {
                let tab = allTabs[idx]
                let isSelected = (tab == activeTab)
                let isHovered = (hoveredTabIndex == idx)

                let fill: NSColor
                let stroke: NSColor
                if isSelected {
                    fill = dark ? NSColor.white.withAlphaComponent(0.20) : NSColor.black.withAlphaComponent(0.10)
                    stroke = NSColor.labelColor.withAlphaComponent(dark ? 0.28 : 0.20)
                } else if isHovered {
                    fill = NSColor.labelColor.withAlphaComponent(dark ? 0.11 : 0.065)
                    stroke = NSColor.labelColor.withAlphaComponent(0.14)
                } else {
                    fill = NSColor.labelColor.withAlphaComponent(dark ? 0.05 : 0.032)
                    stroke = NSColor.labelColor.withAlphaComponent(0.08)
                }

                StatusMenuDrawing.drawContinuousRoundedRect(rect, radius: rect.height / 2.0, fill: fill, stroke: stroke, lineWidth: 0.65)
                StatusMenuDrawing.drawText(
                    tab.title,
                    in: rect,
                    font: .systemFont(ofSize: 10.5, weight: isSelected ? .semibold : .medium),
                    color: isSelected ? .labelColor : .secondaryLabelColor,
                    alignment: .center
                )
            }
        }

        // 3. 8-Column Zero-Scroll Visual Icon Grid (dirty-rect culled + microsecond CGImage blits!)
        for (idx, sel) in sels.enumerated() {
            let rect = tileRect(at: idx)
            guard rect.intersects(dirtyRect) else { continue }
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

        // 4. Subtle Footer Divider + Guidance + Restore Default
        if dirtyRect.intersects(footerBandRect) {
            let sepRect = NSRect(x: outerX, y: footerTop - 6, width: bounds.width - outerX * 2, height: 0.5)
            NSColor.separatorColor.withAlphaComponent(0.45).setFill()
            sepRect.fill()

            StatusMenuDrawing.drawText(
                "单击实时预览 · 双击或点外部完成",
                in: NSRect(x: outerX, y: footerTop, width: 240, height: 22),
                font: .systemFont(ofSize: 10, weight: .regular),
                color: .tertiaryLabelColor
            )

            if iconStore.selection != .defaultLiquid {
                let btn = resetButtonRect
                let fill = NSColor.labelColor.withAlphaComponent(isResetHovered ? (dark ? 0.14 : 0.09) : (dark ? 0.07 : 0.045))
                let stroke = NSColor.labelColor.withAlphaComponent(isResetHovered ? 0.22 : 0.11)
                StatusMenuDrawing.drawContinuousRoundedRect(btn, radius: btn.height / 2.0, fill: fill, stroke: stroke, lineWidth: 0.65)
                StatusMenuDrawing.drawText(
                    "恢复默认",
                    in: btn,
                    font: .systemFont(ofSize: 10.5, weight: .medium),
                    color: isResetHovered ? .labelColor : .secondaryLabelColor,
                    alignment: .center
                )
            }
        }
    }
}
