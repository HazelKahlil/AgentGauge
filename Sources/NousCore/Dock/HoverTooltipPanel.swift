import AppKit
import QuartzCore
import SwiftUI

@MainActor
private enum TooltipIconCache {
    private static var cacheByKey: [String: NSImage] = [:]

    static func icon(for agentID: AgentID, preferredAppURL: URL? = nil) -> NSImage? {
        let key = preferredAppURL?.standardizedFileURL.path ?? "agent:\(agentID.rawValue)"
        if let hit = cacheByKey[key] { return hit }
        if let preferredAppURL, FileManager.default.fileExists(atPath: preferredAppURL.path) {
            let img = NSWorkspace.shared.icon(forFile: preferredAppURL.path)
            cacheByKey[key] = img
            return img
        }
        if let url = agentID.installedAppURL {
            let img = NSWorkspace.shared.icon(forFile: url.path)
            cacheByKey[key] = img
            return img
        }
        if let bundled = Bundle.main.url(forResource: agentID.rawValue, withExtension: "png", subdirectory: "AgentIcons"),
           let img = NSImage(contentsOf: bundled) {
            cacheByKey[key] = img
            return img
        }
        return nil
    }
}

@MainActor
private final class TooltipPresentationModel: ObservableObject {
    @Published var snapshot: QuotaSnapshot?
    @Published var detailMode: TooltipDetailMode = .multiModel
    @Published var showPercentageSign: Bool = true
    @Published var accentColor: NSColor = .systemBlue
    @Published var appIcon: NSImage?
    @Published var isVisibleOnScreen: Bool = false
    @Published var cardAlignment: Alignment = .bottom
}

@MainActor
private final class TooltipDisplayLinkProxy: NSObject {
    weak var owner: HoverTooltipPanel?

    init(owner: HoverTooltipPanel) {
        self.owner = owner
    }

    @objc func onFrame(_ link: CADisplayLink) {
        owner?.handleDisplayLinkTick(link)
    }
}

@MainActor
public final class HoverTooltipPanel {
    private let panel: NSPanel
    private let containerView: NSView
    private let hostingView: NSHostingView<TooltipRootContainer>
    private let model = TooltipPresentationModel()

    private var currentAgentID: AgentID?
    private var pendingHideWorkItem: DispatchWorkItem?
    private var animationGeneration: Int = 0
    private var isHiding: Bool = false

    // 120Hz critically-damped spring state (never cancelled by async SwiftUI layout resizes)
    private var displayLink: CADisplayLink?
    private var displayLinkProxy: TooltipDisplayLinkProxy?
    private var lastMotionTimestamp: CFTimeInterval = 0

    private var latestAnchorRect: NSRect = .zero
    private var latestOrientation: DockOrientation = .bottom
    private var hasAnchorPosition: Bool = false
    private var hasAXConfirmedCurrentAgent: Bool = false
    private var cachedDockMetrics: (tileSize: CGFloat, largeSize: CGFloat) = (58, 58)
    private var lastDockMetricsFetch: CFTimeInterval = 0

    /// Logical anchor point of the visual card (excluding shadowInset):
    /// - `.bottom`: (centerX, bottomY) — bottomY is locked to one constant rail across the entire Dock
    /// - `.left`:   (leftX, centerY)   — leftX is locked to one constant rail across the entire Dock
    /// - `.right`:  (rightX, centerY)  — rightX is locked to one constant rail across the entire Dock
    private var currentAnchor: NSPoint = .zero
    private var targetAnchor: NSPoint = .zero
    private var velocity: NSPoint = .zero
    private var settleChecksRemaining: Int = 0

    /// Transparent outer margin inside NSPanel so native Liquid Glass shadow & spring bloom never clip at window edges.
    private static let shadowInset: CGFloat = 16

    public init() {
        let root = TooltipRootContainer(model: model, shadowInset: Self.shadowInset)
        let hosting = NSHostingView(rootView: root)
        // Keep .intrinsicContentSize on hostingView so fittingSize/intrinsicContentSize ALWAYS measure the full card,
        // while placing hostingView inside a plain containerView so AppKit NEVER auto-resizes NSPanel from top-left!
        hosting.sizingOptions = [.intrinsicContentSize]
        hosting.frame = NSRect(x: 0, y: 0, width: 320, height: 140)
        hosting.autoresizingMask = []

        let container = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 140))
        container.wantsLayer = false
        container.autoresizesSubviews = false
        container.addSubview(hosting)

        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 140),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        // Shadow is rendered smoothly around the continuous squircle inside SwiftUI so WindowServer never draws rectangular shadow fringes
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.popUpMenuWindow)))
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .transient, .fullScreenAuxiliary]
        panel.contentView = container

        self.containerView = container
        self.hostingView = hosting
        self.panel = panel
    }

    public func show(
        snapshot: QuotaSnapshot,
        anchorRect: NSRect,
        orientation: DockOrientation,
        detailMode: TooltipDetailMode,
        showPercentageSign: Bool,
        accentColor: NSColor,
        appURL: URL? = nil,
        isLiveAXRect: Bool = true
    ) {
        pendingHideWorkItem?.cancel()
        pendingHideWorkItem = nil

        let wasVisible = panel.isVisible && panel.alphaValue > 0.08 && currentAgentID != nil && hasAnchorPosition
        let switchedAgent = wasVisible && currentAgentID != snapshot.agentID
        let orientationChanged = wasVisible && latestOrientation != orientation
        let wasMidHide = isHiding
        isHiding = false

        let desiredAlignment: Alignment = switch orientation {
        case .bottom: .bottom
        case .left: .leading
        case .right: .trailing
        }

        let followsDockIcon = snapshot.agentID == .codex && appURL != nil
        let selected = followsDockIcon ? appURL.flatMap { CodexDockIcons.shared.image(for: $0) } : nil
        let contentChanged = (followsDockIcon && model.appIcon !== selected)
            || (model.snapshot != snapshot)
            || (model.detailMode != detailMode)
            || (model.showPercentageSign != showPercentageSign)
            || (model.accentColor.srgbHexString != accentColor.srgbHexString)
            || (model.cardAlignment != desiredAlignment)

        if contentChanged {
            let icon = followsDockIcon ? selected : TooltipIconCache.icon(for: snapshot.agentID, preferredAppURL: appURL)
            model.snapshot = snapshot
            model.detailMode = detailMode
            model.showPercentageSign = showPercentageSign
            model.accentColor = accentColor
            model.appIcon = icon
            model.cardAlignment = desiredAlignment
            hostingView.invalidateIntrinsicContentSize()
            hostingView.layoutSubtreeIfNeeded()
        }

        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

        if !wasVisible || orientationChanged {
            // Fresh appearance: lock dead-center on the constant Dock rail, then spring-pop in
            latestAnchorRect = anchorRect
            latestOrientation = orientation
            currentAgentID = snapshot.agentID
            hasAXConfirmedCurrentAgent = isLiveAXRect

            let (panelSize, cardSize) = measurePanelAndCardSize()
            let nextTarget = computeTargetAnchor(anchorRect: anchorRect, orientation: orientation, cardSize: cardSize)
            targetAnchor = nextTarget
            currentAnchor = nextTarget
            velocity = .zero
            hasAnchorPosition = true
            settleChecksRemaining = 6
            animationGeneration += 1
            model.isVisibleOnScreen = reduceMotion

            applyPanelFrame(anchor: currentAnchor, panelSize: panelSize, cardSize: cardSize, orientation: orientation)
            panel.alphaValue = 1.0
            panel.orderFrontRegardless()

            if !reduceMotion {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.80)) {
                    model.isVisibleOnScreen = true
                }
            }
            ensureDisplayLinkRunning()
        } else if switchedAgent {
            // Switched to another app (sliding left/right or jumping across Dock):
            // Update target ONCE along the constant horizontal rail, glide smoothly, then lock rock-solid.
            latestAnchorRect = anchorRect
            latestOrientation = orientation
            currentAgentID = snapshot.agentID
            hasAXConfirmedCurrentAgent = isLiveAXRect
            animationGeneration += 1
            settleChecksRemaining = 10

            let (panelSize, cardSize) = measurePanelAndCardSize()
            let nextTarget = computeTargetAnchor(anchorRect: anchorRect, orientation: orientation, cardSize: cardSize)
            targetAnchor = nextTarget

            if wasMidHide || !model.isVisibleOnScreen {
                withAnimation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.84)) {
                    model.isVisibleOnScreen = true
                }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    panel.animator().alphaValue = 1.0
                }
            } else if panel.alphaValue < 0.99 {
                panel.alphaValue = 1.0
            }

            if reduceMotion {
                currentAnchor = nextTarget
                velocity = .zero
                applyPanelFrame(anchor: currentAnchor, panelSize: panelSize, cardSize: cardSize, orientation: orientation)
                ensureDisplayLinkRunning()
            } else {
                applyPanelFrame(anchor: currentAnchor, panelSize: panelSize, cardSize: cardSize, orientation: orientation)
                ensureDisplayLinkRunning()
            }
        } else {
            // Staying on the SAME app:
            // Allow at most ONE initial AX center lock if Frame 0 came from unmagnified cache;
            // after that, anchor is 100% locked (zero wobble, zero vertical shift!).
            if wasMidHide || !model.isVisibleOnScreen {
                animationGeneration += 1
                withAnimation(reduceMotion ? nil : .spring(response: 0.20, dampingFraction: 0.84)) {
                    model.isVisibleOnScreen = true
                }
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.12
                    panel.animator().alphaValue = 1.0
                }
            } else if panel.alphaValue < 0.99 {
                panel.alphaValue = 1.0
            }

            var needsUpdate = contentChanged
            if !hasAXConfirmedCurrentAgent && isLiveAXRect {
                hasAXConfirmedCurrentAgent = true
                latestAnchorRect = anchorRect
                needsUpdate = true
            }

            if needsUpdate {
                let (panelSize, cardSize) = measurePanelAndCardSize()
                targetAnchor = computeTargetAnchor(
                    anchorRect: latestAnchorRect,
                    orientation: latestOrientation,
                    cardSize: cardSize
                )
                if reduceMotion {
                    currentAnchor = targetAnchor
                    velocity = .zero
                }
                settleChecksRemaining = max(settleChecksRemaining, 6)
                applyPanelFrame(anchor: currentAnchor, panelSize: panelSize, cardSize: cardSize, orientation: latestOrientation)
                ensureDisplayLinkRunning()
            }
        }
    }

    private func measurePanelAndCardSize() -> (panelSize: NSSize, cardSize: NSSize) {
        let fitting = hostingView.fittingSize
        let intrinsic = hostingView.intrinsicContentSize
        let pad = Self.shadowInset
        let rawW = max(fitting.width, intrinsic.width.isFinite ? intrinsic.width : 0)
        let rawH = max(fitting.height, intrinsic.height.isFinite ? intrinsic.height : 0)
        let width = ceil(max(290 + pad * 2, rawW))
        let height = ceil(max(66 + pad * 2, rawH))
        return (
            NSSize(width: width, height: height),
            NSSize(width: width - pad * 2, height: height - pad * 2)
        )
    }

    private func screenVisibleBounds(for anchorRect: NSRect) -> NSRect? {
        guard let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorRect) }) ?? NSScreen.main else {
            return nil
        }
        return screen.frame.insetBy(dx: 10, dy: 10)
    }

    private func currentDockMetrics() -> (tileSize: CGFloat, largeSize: CGFloat) {
        let now = CACurrentMediaTime()
        if now - lastDockMetricsFetch > 2.5 {
            lastDockMetricsFetch = now
            let defaults = UserDefaults(suiteName: "com.apple.dock")
            let rawTile = CGFloat(defaults?.double(forKey: "tilesize") ?? 0)
            let tileSize = rawTile >= 16 ? min(128, rawTile) : 58
            let magEnabled = defaults?.bool(forKey: "magnification") ?? false
            let rawLarge = CGFloat(defaults?.double(forKey: "largesize") ?? 0)
            let largeSize = magEnabled ? min(160, max(tileSize, rawLarge)) : tileSize
            cachedDockMetrics = (tileSize, largeSize)
        }
        return cachedDockMetrics
    }

    private func computeTargetAnchor(
        anchorRect: NSRect,
        orientation: DockOrientation,
        cardSize: NSSize
    ) -> NSPoint {
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchorRect) }) ?? NSScreen.main
        let (tileSize, largeSize) = currentDockMetrics()
        let magBoost = max(0, largeSize - tileSize)

        var pt: NSPoint
        switch orientation {
        case .bottom:
            // Constant horizontal rail derived from screen + Dock metrics so EVERY app sits at the exact same height
            let railY: CGFloat
            if let screen {
                let baseTopY = max(screen.visibleFrame.minY, screen.frame.minY + tileSize + 14)
                railY = round(baseTopY + magBoost + 44)
            } else {
                railY = round(anchorRect.maxY + 58)
            }
            pt = NSPoint(x: anchorRect.midX, y: railY)
        case .left:
            let railX: CGFloat
            if let screen {
                let baseRightX = max(screen.visibleFrame.minX, screen.frame.minX + tileSize + 14)
                railX = round(baseRightX + magBoost + 22)
            } else {
                railX = round(anchorRect.maxX + 26)
            }
            pt = NSPoint(x: railX, y: anchorRect.midY)
        case .right:
            let railX: CGFloat
            if let screen {
                let baseLeftX = min(screen.visibleFrame.maxX, screen.frame.maxX - tileSize - 14)
                railX = round(baseLeftX - magBoost - 22)
            } else {
                railX = round(anchorRect.minX - 26)
            }
            pt = NSPoint(x: railX, y: anchorRect.midY)
        }
        return clampAnchor(pt, anchorRect: anchorRect, orientation: orientation, cardSize: cardSize)
    }

    private func clampAnchor(
        _ pt: NSPoint,
        anchorRect: NSRect,
        orientation: DockOrientation,
        cardSize: NSSize
    ) -> NSPoint {
        guard let visible = screenVisibleBounds(for: anchorRect) else { return pt }
        var out = pt
        switch orientation {
        case .bottom:
            let minX = visible.minX + cardSize.width / 2.0
            let maxX = visible.maxX - cardSize.width / 2.0
            out.x = minX <= maxX ? max(minX, min(maxX, out.x)) : visible.midX
            out.y = max(visible.minY, min(visible.maxY - cardSize.height, out.y))
        case .left:
            out.x = max(visible.minX, min(visible.maxX - cardSize.width, out.x))
            let minY = visible.minY + cardSize.height / 2.0
            let maxY = visible.maxY - cardSize.height / 2.0
            out.y = minY <= maxY ? max(minY, min(maxY, out.y)) : visible.midY
        case .right:
            out.x = max(visible.minX + cardSize.width, min(visible.maxX, out.x))
            let minY = visible.minY + cardSize.height / 2.0
            let maxY = visible.maxY - cardSize.height / 2.0
            out.y = minY <= maxY ? max(minY, min(maxY, out.y)) : visible.midY
        }
        return out
    }

    private func applyPanelFrame(
        anchor: NSPoint,
        panelSize: NSSize,
        cardSize: NSSize,
        orientation: DockOrientation
    ) {
        let pad = Self.shadowInset
        let clamped = clampAnchor(anchor, anchorRect: latestAnchorRect, orientation: orientation, cardSize: cardSize)
        let cardOrigin: NSPoint
        switch orientation {
        case .bottom:
            cardOrigin = NSPoint(x: clamped.x - cardSize.width / 2.0, y: clamped.y)
        case .left:
            cardOrigin = NSPoint(x: clamped.x, y: clamped.y - cardSize.height / 2.0)
        case .right:
            cardOrigin = NSPoint(x: clamped.x - cardSize.width, y: clamped.y - cardSize.height / 2.0)
        }

        let targetFrame = NSRect(
            x: round(cardOrigin.x - pad),
            y: round(cardOrigin.y - pad),
            width: panelSize.width,
            height: panelSize.height
        )

        let sizeChanged = abs(panel.frame.width - targetFrame.width) > 0.5
            || abs(panel.frame.height - targetFrame.height) > 0.5
        let originChanged = abs(panel.frame.origin.x - targetFrame.origin.x) > 0.25
            || abs(panel.frame.origin.y - targetFrame.origin.y) > 0.25

        if sizeChanged {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            panel.setFrame(targetFrame, display: false)
            containerView.frame = NSRect(origin: .zero, size: targetFrame.size)
            hostingView.frame = NSRect(origin: .zero, size: targetFrame.size)
            hostingView.layoutSubtreeIfNeeded()
            panel.displayIfNeeded()
            CATransaction.commit()
        } else if originChanged {
            panel.setFrameOrigin(targetFrame.origin)
        }
    }

    private func ensureDisplayLinkRunning() {
        if displayLink == nil {
            let proxy = TooltipDisplayLinkProxy(owner: self)
            let link = panel.displayLink(target: proxy, selector: #selector(TooltipDisplayLinkProxy.onFrame(_:)))
            link.add(to: .main, forMode: .common)
            self.displayLinkProxy = proxy
            self.displayLink = link
        }
        if displayLink?.isPaused == true {
            lastMotionTimestamp = CACurrentMediaTime()
            displayLink?.isPaused = false
        }
    }

    private func pauseDisplayLink() {
        displayLink?.isPaused = true
        lastMotionTimestamp = 0
    }

    fileprivate func handleDisplayLinkTick(_ link: CADisplayLink) {
        guard panel.isVisible, hasAnchorPosition else {
            pauseDisplayLink()
            return
        }

        let now = link.timestamp > 0 ? link.timestamp : CACurrentMediaTime()
        let rawDt = lastMotionTimestamp > 0 ? (now - lastMotionTimestamp) : (1.0 / 60.0)
        lastMotionTimestamp = now
        let dt = CGFloat(min(0.04, max(0.004, rawDt)))

        // Re-measure SwiftUI card every frame so async width/height transitions stay perfectly centered
        let (panelSize, cardSize) = measurePanelAndCardSize()
        let freshTarget = computeTargetAnchor(
            anchorRect: latestAnchorRect,
            orientation: latestOrientation,
            cardSize: cardSize
        )
        targetAnchor = freshTarget

        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            currentAnchor = freshTarget
            velocity = .zero
        } else {
            // Critically-damped spring (zeta = 1.0, omega = 26 rad/s -> ~0.20s silky glide matching website)
            let omega: CGFloat = 26.0
            let omegaSq = omega * omega
            let twoOmega = 2.0 * omega

            let dx = targetAnchor.x - currentAnchor.x
            let dy = targetAnchor.y - currentAnchor.y
            let ax = omegaSq * dx - twoOmega * velocity.x
            let ay = omegaSq * dy - twoOmega * velocity.y

            velocity.x += ax * dt
            velocity.y += ay * dt
            currentAnchor.x += velocity.x * dt
            currentAnchor.y += velocity.y * dt
        }

        let remainingX = abs(targetAnchor.x - currentAnchor.x)
        let remainingY = abs(targetAnchor.y - currentAnchor.y)
        let speed = hypot(velocity.x, velocity.y)

        let settled = remainingX < 0.35 && remainingY < 0.35 && speed < 2.0
        if settled {
            currentAnchor = targetAnchor
            velocity = .zero
        }

        applyPanelFrame(
            anchor: currentAnchor,
            panelSize: panelSize,
            cardSize: cardSize,
            orientation: latestOrientation
        )

        if settled {
            if settleChecksRemaining > 0 {
                settleChecksRemaining -= 1
            } else {
                pauseDisplayLink()
            }
        }
    }

    public var currentFrame: NSRect {
        panel.frame.insetBy(dx: Self.shadowInset, dy: Self.shadowInset)
    }

    public var windowNumber: Int {
        panel.windowNumber
    }

    public var rawWindowFrame: NSRect {
        panel.frame
    }

    public func saveDiagnosticPNG(to path: String) {
        let bounds = hostingView.bounds
        guard bounds.width > 10, bounds.height > 10,
              let rep = hostingView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
        hostingView.cacheDisplay(in: bounds, to: rep)
        if let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
    }

    public func hide(immediate: Bool = false) {
        pendingHideWorkItem?.cancel()
        pendingHideWorkItem = nil

        if immediate {
            animationGeneration += 1
            currentAgentID = nil
            hasAnchorPosition = false
            hasAXConfirmedCurrentAgent = false
            velocity = .zero
            isHiding = false
            pauseDisplayLink()
            model.isVisibleOnScreen = false
            if panel.isVisible {
                panel.orderOut(nil)
            }
            return
        }

        guard panel.isVisible, !isHiding else { return }

        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.performAnimatedHide()
            }
        }
        pendingHideWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.085, execute: work)
    }

    private func performAnimatedHide() {
        guard panel.isVisible else { return }
        isHiding = true
        animationGeneration += 1
        let gen = animationGeneration

        withAnimation(.easeIn(duration: 0.14)) {
            model.isVisibleOnScreen = false
        }

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.15
            ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0.0, 0.2, 1.0)
            panel.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.animationGeneration == gen else { return }
                self.isHiding = false
                self.currentAgentID = nil
                self.hasAnchorPosition = false
                self.hasAXConfirmedCurrentAgent = false
                self.velocity = .zero
                self.pauseDisplayLink()
                self.panel.orderOut(nil)
            }
        })
    }
}

private struct TooltipRootContainer: View {
    @ObservedObject var model: TooltipPresentationModel
    let shadowInset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TooltipContentView(
            snapshot: model.snapshot,
            detailMode: model.detailMode,
            showPercentageSign: model.showPercentageSign,
            accentColor: model.accentColor,
            appIcon: model.appIcon
        )
        .scaleEffect(reduceMotion || model.isVisibleOnScreen ? 1.0 : 0.94, anchor: .bottom)
        .offset(y: reduceMotion || model.isVisibleOnScreen ? 0 : 5)
        .opacity(model.isVisibleOnScreen ? 1.0 : 0.0)
        .padding(shadowInset)
    }
}

struct TooltipHeaderTitleView: View {
    let agentDisplayName: String
    let badge: String?
    let identityLine: String?
    let accentColor: NSColor
    var primaryTextColor: Color = .primary
    var secondaryTextColor: Color = .secondary

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5.5) {
                Text(agentDisplayName)
                    .font(NousType.label(agentDisplayName, size: 13, weight: .semibold))
                    .foregroundStyle(primaryTextColor)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)

                if let badge {
                    PlanTierBadgePill(text: badge, accentColor: accentColor, size: .regular)
                        .fixedSize()
                }
            }
            .fixedSize()

            if let identityLine {
                let box = TooltipContentView.measuredIdentitySize(for: identityLine)
                PrivateAccountText(identityLine)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(secondaryTextColor)
                    .lineLimit(nil)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(width: box.width, alignment: .leading)
                    .frame(minHeight: box.height, alignment: .topLeading)
            }
        }
        .fixedSize()
    }
}

struct TooltipContentView: View {
    let snapshot: QuotaSnapshot?
    let detailMode: TooltipDetailMode
    let showPercentageSign: Bool
    let accentColor: NSColor
    var appIcon: NSImage? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    private static let cardCornerRadius: CGFloat = 18

    init(
        snapshot: QuotaSnapshot?,
        detailMode: TooltipDetailMode,
        showPercentageSign: Bool,
        accentColor: NSColor,
        appIcon: NSImage? = nil
    ) {
        self.snapshot = snapshot
        self.detailMode = detailMode
        self.showPercentageSign = showPercentageSign
        self.accentColor = accentColor
        self.appIcon = appIcon
    }

    var body: some View {
        if let snapshot {
            let palette = TooltipReadabilityPalette.resolve(
                colorScheme: colorScheme,
                accentColor: accentColor,
                reduceTransparency: reduceTransparency,
                colorSchemeContrast: colorSchemeContrast
            )
            let badge = snapshot.compactPlanBadge
            let heroText = resolvedHeroValueString(for: snapshot)

            VStack(alignment: .leading, spacing: 9) {
                // 1. Hero Header: App Squircle Icon + Title & Plan Badge + Account | Big Hero Metric & Countdown
                HStack(alignment: .center, spacing: 9) {
                    ZStack(alignment: .bottomTrailing) {
                        if let appIcon {
                            Image(nsImage: appIcon)
                                .resizable()
                                .interpolation(.high)
                                .frame(width: 28, height: 28)
                        } else {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(palette.calibratedBarAccent.swiftUIColor.opacity(0.20))
                                .frame(width: 28, height: 28)
                        }

                        if snapshot.isWorking {
                            Circle()
                                .fill(palette.semanticGreen.swiftUIColor)
                                .frame(width: 7.5, height: 7.5)
                                .overlay(Circle().strokeBorder(palette.statusDotRing.swiftUIColor, lineWidth: 1.2))
                                .offset(x: 1.5, y: 1.5)
                        }
                    }

                    TooltipHeaderTitleView(
                        agentDisplayName: snapshot.agentID.displayName,
                        badge: badge,
                        identityLine: Self.headerIdentitySubtitle(for: snapshot, badge: badge),
                        accentColor: accentColor,
                        primaryTextColor: palette.primaryText.swiftUIColor,
                        secondaryTextColor: palette.secondaryText.swiftUIColor
                    )

                    Spacer(minLength: 16)

                    // Right Hero Quota Readout
                    VStack(alignment: .trailing, spacing: 1.5) {
                        if let heroText {
                            Text(heroText)
                                .font(.system(size: snapshot.isCreditsBased ? 13.5 : 16, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(palette.heroTextColor(forRemainingPercent: snapshot.remainingPercent).swiftUIColor)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .contentTransition(.numericText())
                        }

                        if let statusLine = heroSubstatusString(for: snapshot) {
                            Text(statusLine)
                                .font(.system(size: 10, weight: .medium).monospacedDigit())
                                .foregroundStyle((snapshot.isWorking ? palette.semanticGreen : palette.secondaryText).swiftUIColor)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                        }
                    }
                }

                // 2. Multi-Window Visual Gauge Rows (with sleek Liquid Capsule bars!)
                if detailMode == .multiModel && snapshot.windows.count > 1 {
                    Divider().opacity(palette.dividerOpacity)

                    VStack(alignment: .leading, spacing: 5.5) {
                        ForEach(Array(snapshot.windows.prefix(8).enumerated()), id: \.offset) { _, win in
                            let isFeatured = win.isPrimary || win.label.contains("周")
                            let barGrad = palette.barGradient(forRemainingPercent: win.remainingPercent)

                            HStack(spacing: 9) {
                                Text(win.label)
                                    .font(.system(size: 11, weight: isFeatured ? .semibold : .regular))
                                    .foregroundStyle((isFeatured ? palette.primaryText : palette.secondaryText).swiftUIColor)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)

                                Spacer(minLength: 10)

                                // Crisp 52pt visual quota bar
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(palette.barTrack.swiftUIColor)
                                    Capsule()
                                        .fill(
                                            LinearGradient(
                                                colors: [barGrad.leading.swiftUIColor, barGrad.trailing.swiftUIColor],
                                                startPoint: .leading,
                                                endPoint: .trailing
                                            )
                                        )
                                        .frame(width: max(3.5, 52.0 * TooltipReadoutFormatter.barProgressFraction(win.remainingPercent)))
                                        .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: win.remainingPercent)
                                }
                                .frame(width: 52, height: isFeatured ? 5.5 : 4.5)

                                Text(formatNum(win.remainingPercent))
                                    .font(.system(size: 11, weight: isFeatured ? .bold : .semibold, design: .rounded).monospacedDigit())
                                    .foregroundStyle(palette.rowPercentTextColor(forRemainingPercent: win.remainingPercent).swiftUIColor)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(minWidth: 33, alignment: .trailing)
                                    .contentTransition(.numericText())

                                Text(win.formattedCountdown())
                                    .font(.system(size: 10).monospacedDigit())
                                    .foregroundStyle(palette.secondaryText.swiftUIColor)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                    .frame(minWidth: 44, alignment: .trailing)
                            }
                        }
                    }
                } else if let rem = snapshot.remainingPercent, rem.isFinite {
                    // Single-window or `.primaryOnly` sleek full-width liquid bar
                    GeometryReader { geo in
                        let barGrad = palette.barGradient(forRemainingPercent: rem)
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(palette.barTrack.swiftUIColor)
                            Capsule()
                                .fill(
                                    LinearGradient(
                                        colors: [barGrad.leading.swiftUIColor, barGrad.trailing.swiftUIColor],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(5, geo.size.width * TooltipReadoutFormatter.barProgressFraction(rem)))
                                .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: rem)
                        }
                    }
                    .frame(height: 5)
                }

                // 3. Footer Metadata Pill (Credits / Reset Vouchers / Imminent Burn-Rate Warning)
                if detailMode == .multiModel, let forecast = snapshot.urgentBurnRateForecast(), forecast.isImminent {
                    HStack(spacing: 5) {
                        Image(systemName: "flame.fill")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.semanticOrange.swiftUIColor)
                        Text(forecast.formattedSummary)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.semanticOrange.swiftUIColor)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.top, 1)
                }

                if detailMode == .multiModel, let sub = snapshot.subtitle, !sub.isEmpty {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.calibratedBarAccent.swiftUIColor)
                        Text(AccountPrivacy.redacted(sub))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(palette.secondaryText.swiftUIColor)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                    }
                    .padding(.top, 1)
                }
            }
            .frame(minWidth: 262)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .fixedSize(horizontal: true, vertical: true)
            .modifier(TooltipNativeLiquidGlassModifier(cornerRadius: Self.cardCornerRadius, surface: palette.surface))
        } else {
            EmptyView()
        }
    }

    private func resolvedHeroValueString(for snap: QuotaSnapshot) -> String? {
        TooltipReadoutFormatter.heroValueText(
            balanceDisplay: snap.balanceDisplay,
            creditsRemaining: snap.creditsRemaining,
            creditsTotal: snap.creditsTotal,
            remainingPercent: snap.remainingPercent,
            showPercentageSign: showPercentageSign
        )
    }

    private func heroSubstatusString(for snap: QuotaSnapshot) -> String? {
        let rawCD = snap.formattedCountdown()
        let formattedCD: String? = {
            guard rawCD != "—", !rawCD.isEmpty else { return nil }
            if rawCD.contains("重置") || rawCD.contains("计费") || rawCD.contains("到期") || rawCD.contains("刷新") {
                return rawCD
            }
            return "\(rawCD) 重置"
        }()

        if snap.isWorking {
            if snap.windows.count <= 1, let cd = formattedCD {
                return "工作中 · \(cd)"
            }
            return "正在工作中"
        }
        return formattedCD
    }

    static let maxIdentityLineWidth: CGFloat = 245

    static func headerIdentitySubtitle(for snap: QuotaSnapshot, badge: String?) -> String? {
        if let acct = snap.accountEmail ?? snap.accountHandle {
            return acct
        }
        if badge == nil, let tier = snap.planTier {
            return tier
        }
        return snap.sourceDescription
    }

    static func measuredIdentitySize(for rawText: String, maxWidth: CGFloat = maxIdentityLineWidth) -> CGSize {
        let font = NSFont.systemFont(ofSize: 10.5, weight: .medium)
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        let attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .kern: 0.12,
            .paragraphStyle: paragraph
        ]
        let singleWidth = ceil((rawText as NSString).size(withAttributes: attrs).width) + 2
        let minMaskedWidth: CGFloat = rawText.contains("@") ? 92 : 0
        let targetWidth = min(maxWidth, max(singleWidth, minMaskedWidth))
        let measureWidth = singleWidth > maxWidth ? max(1, maxWidth - 4) : targetWidth
        let rect = (rawText as NSString).boundingRect(
            with: NSSize(width: measureWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let lineHeight = ceil(font.ascender - font.descender + font.leading)
        // AppKit rounds a 10.5 pt line to 12 pt. SwiftUI reserves 13 pt per line.
        // Measure the actual line count before reserving space for a shorter alias.
        let singleLine = ("Ag" as NSString).boundingRect(
            with: NSSize(width: targetWidth, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: attrs
        )
        let lines = max(1, (rect.height / max(1, singleLine.height)).rounded())
        return CGSize(width: targetWidth, height: max(ceil(rect.height), lineHeight * lines))
    }

    private func formatNum(_ val: Double) -> String {
        TooltipReadoutFormatter.formattedPercent(val, showPercentageSign: showPercentageSign)
    }
}

private struct TooltipNativeLiquidGlassModifier: ViewModifier {
    let cornerRadius: CGFloat
    let surface: TooltipSurfaceSpec

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let matteGradient = LinearGradient(
            colors: [surface.topFill.swiftUIColor, surface.bottomFill.swiftUIColor],
            startPoint: .top,
            endPoint: .bottom
        )
        let borderGradient = LinearGradient(
            colors: [surface.borderTop.swiftUIColor, surface.borderBottom.swiftUIColor],
            startPoint: .top,
            endPoint: .bottom
        )

        content
            .background {
                if surface.usesTranslucentBackdrop {
                    ZStack {
                        if #available(macOS 26.0, *) {
                            Color.clear
                                .glassEffect(.regular, in: shape)
                                .shadow(color: Color.black.opacity(surface.shadowOpacity), radius: 12, y: 5)
                        } else {
                            shape
                                .fill(.regularMaterial)
                                .shadow(color: Color.black.opacity(surface.shadowOpacity), radius: 12, y: 5)
                        }
                        shape.fill(matteGradient)
                    }
                } else {
                    shape
                        .fill(matteGradient)
                        .shadow(color: Color.black.opacity(surface.shadowOpacity), radius: 12, y: 5)
                }
            }
            .overlay {
                shape.strokeBorder(borderGradient, lineWidth: surface.borderLineWidth)
            }
    }
}

// MARK: - Pure Frosted Matte Surface & Day/Night High-Contrast Readability Engine

struct TooltipSRGB: Sendable, Equatable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    static let white = TooltipSRGB(red: 1, green: 1, blue: 1)
    static let black = TooltipSRGB(red: 0, green: 0, blue: 0)
    static let defaultAccent = TooltipSRGB(red: 0.0, green: 0.478, blue: 1.0)

    init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = Self.clamp01(red)
        self.green = Self.clamp01(green)
        self.blue = Self.clamp01(blue)
        self.alpha = Self.clamp01(alpha)
    }

    init(nsColor: NSColor) {
        guard let converted = nsColor.usingColorSpace(.sRGB) else {
            self = .defaultAccent
            return
        }
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        converted.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))
    }

    init(hue: Double, saturation: Double, brightness: Double, alpha: Double = 1.0) {
        let hNorm = hue.isFinite ? (hue - floor(hue)) : 0.0
        let s = Self.clamp01(saturation)
        let v = Self.clamp01(brightness)
        if s <= 1e-7 {
            self.init(red: v, green: v, blue: v, alpha: alpha)
            return
        }
        let scaled = hNorm * 6.0
        let sector = Int(floor(scaled)) % 6
        let f = scaled - floor(scaled)
        let p = v * (1.0 - s)
        let q = v * (1.0 - s * f)
        let t = v * (1.0 - s * (1.0 - f))
        switch sector {
        case 0: self.init(red: v, green: t, blue: p, alpha: alpha)
        case 1: self.init(red: q, green: v, blue: p, alpha: alpha)
        case 2: self.init(red: p, green: v, blue: t, alpha: alpha)
        case 3: self.init(red: p, green: q, blue: v, alpha: alpha)
        case 4: self.init(red: t, green: p, blue: v, alpha: alpha)
        default: self.init(red: v, green: p, blue: q, alpha: alpha)
        }
    }

    var hsv: (hue: Double, saturation: Double, brightness: Double) {
        let maxC = max(red, max(green, blue))
        let minC = min(red, min(green, blue))
        let delta = maxC - minC
        let brightness = maxC
        guard maxC > 1e-7, delta > 1e-7 else {
            return (0.0, 0.0, brightness)
        }
        let saturation = delta / maxC
        let rawHue: Double
        if maxC == red {
            rawHue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6.0)
        } else if maxC == green {
            rawHue = ((blue - red) / delta) + 2.0
        } else {
            rawHue = ((red - green) / delta) + 4.0
        }
        let divided = rawHue / 6.0
        let normalized = divided < 0.0 ? divided + 1.0 : divided
        return (normalized >= 1.0 ? 0.0 : normalized, saturation, brightness)
    }

    var relativeLuminance: Double {
        0.2126 * Self.linearize(red) + 0.7152 * Self.linearize(green) + 0.0722 * Self.linearize(blue)
    }

    func composited(over backdrop: TooltipSRGB) -> TooltipSRGB {
        let inv = 1.0 - alpha
        return TooltipSRGB(
            red: alpha * red + inv * backdrop.red,
            green: alpha * green + inv * backdrop.green,
            blue: alpha * blue + inv * backdrop.blue,
            alpha: 1.0
        )
    }

    func mixed(with other: TooltipSRGB, ratio: Double) -> TooltipSRGB {
        let t = Self.clamp01(ratio)
        return TooltipSRGB(
            red: red + (other.red - red) * t,
            green: green + (other.green - green) * t,
            blue: blue + (other.blue - blue) * t,
            alpha: alpha + (other.alpha - alpha) * t
        )
    }

    func withAlpha(_ newAlpha: Double) -> TooltipSRGB {
        TooltipSRGB(red: red, green: green, blue: blue, alpha: newAlpha)
    }

    func contrastRatio(with other: TooltipSRGB) -> Double {
        let l1 = relativeLuminance
        let l2 = other.relativeLuminance
        let hi = max(l1, l2)
        let lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    var swiftUIColor: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    private static func clamp01(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(1.0, max(0.0, value))
    }

    private static func linearize(_ channel: Double) -> Double {
        let c = clamp01(channel)
        if c <= 0.04045 {
            return c / 12.92
        }
        return pow((c + 0.055) / 1.055, 2.4)
    }
}

struct TooltipSurfaceSpec: Sendable, Equatable {
    let usesTranslucentBackdrop: Bool
    let topFill: TooltipSRGB
    let bottomFill: TooltipSRGB
    let borderTop: TooltipSRGB
    let borderBottom: TooltipSRGB
    let borderLineWidth: CGFloat
    let shadowOpacity: Double
    let nominalBackdrop: TooltipSRGB

    var averageMatteFill: TooltipSRGB {
        topFill.mixed(with: bottomFill, ratio: 0.5)
    }

    var nominalCompositeSurface: TooltipSRGB {
        averageMatteFill.composited(over: nominalBackdrop)
    }

    var darkestCompositeSurface: TooltipSRGB {
        bottomFill.composited(over: .black)
    }

    var brightestCompositeSurface: TooltipSRGB {
        topFill.composited(over: .white)
    }
}

struct TooltipBarGradientSpec: Sendable, Equatable {
    let leading: TooltipSRGB
    let trailing: TooltipSRGB
}

struct TooltipReadabilityPalette: Sendable, Equatable {
    let colorScheme: ColorScheme
    let reduceTransparency: Bool
    let increasedContrast: Bool
    let surface: TooltipSurfaceSpec

    let primaryText: TooltipSRGB
    let secondaryText: TooltipSRGB
    let semanticRed: TooltipSRGB
    let semanticOrange: TooltipSRGB
    let semanticGreen: TooltipSRGB

    let barRed: TooltipSRGB
    let barOrange: TooltipSRGB
    let calibratedBarAccent: TooltipSRGB
    let barTrack: TooltipSRGB
    let statusDotRing: TooltipSRGB
    let dividerOpacity: Double

    static func resolve(
        colorScheme: ColorScheme,
        accentColor: NSColor,
        reduceTransparency: Bool = false,
        colorSchemeContrast: ColorSchemeContrast = .standard
    ) -> TooltipReadabilityPalette {
        resolve(
            colorScheme: colorScheme,
            accent: TooltipSRGB(nsColor: accentColor),
            reduceTransparency: reduceTransparency,
            increasedContrast: colorSchemeContrast == .increased
        )
    }

    static func resolve(
        colorScheme: ColorScheme,
        accent: TooltipSRGB,
        reduceTransparency: Bool = false,
        increasedContrast: Bool = false
    ) -> TooltipReadabilityPalette {
        let usesTranslucent = !reduceTransparency

        switch colorScheme {
        case .light:
            let matteAlpha: Double = reduceTransparency ? 1.0 : (increasedContrast ? 0.96 : 0.90)
            let topBase = increasedContrast
                ? TooltipSRGB(red: 0.985, green: 0.987, blue: 0.992, alpha: matteAlpha)
                : TooltipSRGB(red: 0.972, green: 0.975, blue: 0.982, alpha: matteAlpha)
            let bottomBase = increasedContrast
                ? TooltipSRGB(red: 0.972, green: 0.976, blue: 0.984, alpha: matteAlpha)
                : TooltipSRGB(red: 0.953, green: 0.958, blue: 0.969, alpha: matteAlpha)
            let rimAlphaTop = increasedContrast ? 0.28 : 0.13
            let rimAlphaBot = increasedContrast ? 0.34 : 0.17
            let surface = TooltipSurfaceSpec(
                usesTranslucentBackdrop: usesTranslucent,
                topFill: topBase,
                bottomFill: bottomBase,
                borderTop: TooltipSRGB(red: 0.06, green: 0.09, blue: 0.15, alpha: rimAlphaTop),
                borderBottom: TooltipSRGB(red: 0.06, green: 0.09, blue: 0.15, alpha: rimAlphaBot),
                borderLineWidth: increasedContrast ? 1.0 : 0.75,
                shadowOpacity: 0.15,
                nominalBackdrop: TooltipSRGB(red: 0.76, green: 0.78, blue: 0.82)
            )

            let primary = increasedContrast
                ? TooltipSRGB(red: 0.035, green: 0.043, blue: 0.063)
                : TooltipSRGB(red: 0.075, green: 0.090, blue: 0.122)
            let secondary = increasedContrast
                ? TooltipSRGB(red: 0.200, green: 0.224, blue: 0.270)
                : TooltipSRGB(red: 0.275, green: 0.302, blue: 0.353)
            let redText = increasedContrast
                ? TooltipSRGB(red: 0.620, green: 0.067, blue: 0.098)
                : TooltipSRGB(red: 0.690, green: 0.094, blue: 0.122)
            let orangeText = increasedContrast
                ? TooltipSRGB(red: 0.525, green: 0.204, blue: 0.000)
                : TooltipSRGB(red: 0.588, green: 0.239, blue: 0.000)
            let greenText = increasedContrast
                ? TooltipSRGB(red: 0.024, green: 0.357, blue: 0.173)
                : TooltipSRGB(red: 0.039, green: 0.404, blue: 0.200)

            let calibrated = calibrateAccentForSurface(
                accent,
                colorScheme: .light,
                increasedContrast: increasedContrast,
                surface: surface
            )

            return TooltipReadabilityPalette(
                colorScheme: .light,
                reduceTransparency: reduceTransparency,
                increasedContrast: increasedContrast,
                surface: surface,
                primaryText: primary,
                secondaryText: secondary,
                semanticRed: redText,
                semanticOrange: orangeText,
                semanticGreen: greenText,
                barRed: redText,
                barOrange: increasedContrast ? orangeText : TooltipSRGB(red: 0.665, green: 0.280, blue: 0.008),
                calibratedBarAccent: calibrated,
                barTrack: TooltipSRGB(red: 0.08, green: 0.11, blue: 0.16, alpha: increasedContrast ? 0.18 : 0.12),
                statusDotRing: TooltipSRGB(red: 0.98, green: 0.985, blue: 0.995, alpha: 0.95),
                dividerOpacity: increasedContrast ? 0.52 : 0.36
            )

        case .dark:
            fallthrough
        @unknown default:
            let matteAlpha: Double = reduceTransparency ? 1.0 : (increasedContrast ? 0.96 : 0.90)
            let topBase = increasedContrast
                ? TooltipSRGB(red: 0.086, green: 0.092, blue: 0.106, alpha: matteAlpha)
                : TooltipSRGB(red: 0.125, green: 0.133, blue: 0.149, alpha: matteAlpha)
            let bottomBase = increasedContrast
                ? TooltipSRGB(red: 0.068, green: 0.074, blue: 0.086, alpha: matteAlpha)
                : TooltipSRGB(red: 0.102, green: 0.110, blue: 0.125, alpha: matteAlpha)
            let rimAlphaTop = increasedContrast ? 0.34 : 0.18
            let rimAlphaBot = increasedContrast ? 0.24 : 0.10
            let surface = TooltipSurfaceSpec(
                usesTranslucentBackdrop: usesTranslucent,
                topFill: topBase,
                bottomFill: bottomBase,
                borderTop: TooltipSRGB(red: 1.0, green: 1.0, blue: 1.0, alpha: rimAlphaTop),
                borderBottom: TooltipSRGB(red: 1.0, green: 1.0, blue: 1.0, alpha: rimAlphaBot),
                borderLineWidth: increasedContrast ? 1.0 : 0.75,
                shadowOpacity: 0.26,
                nominalBackdrop: TooltipSRGB(red: 0.20, green: 0.22, blue: 0.26)
            )

            let primary = increasedContrast
                ? TooltipSRGB(red: 0.988, green: 0.992, blue: 1.000)
                : TooltipSRGB(red: 0.953, green: 0.961, blue: 0.976)
            let secondary = increasedContrast
                ? TooltipSRGB(red: 0.808, green: 0.831, blue: 0.875)
                : TooltipSRGB(red: 0.718, green: 0.745, blue: 0.796)
            let redText = increasedContrast
                ? TooltipSRGB(red: 1.000, green: 0.635, blue: 0.620)
                : TooltipSRGB(red: 1.000, green: 0.560, blue: 0.545)
            let orangeText = increasedContrast
                ? TooltipSRGB(red: 1.000, green: 0.765, blue: 0.390)
                : TooltipSRGB(red: 1.000, green: 0.714, blue: 0.310)
            let greenText = increasedContrast
                ? TooltipSRGB(red: 0.440, green: 0.925, blue: 0.620)
                : TooltipSRGB(red: 0.345, green: 0.878, blue: 0.545)

            let calibrated = calibrateAccentForSurface(
                accent,
                colorScheme: .dark,
                increasedContrast: increasedContrast,
                surface: surface
            )

            return TooltipReadabilityPalette(
                colorScheme: .dark,
                reduceTransparency: reduceTransparency,
                increasedContrast: increasedContrast,
                surface: surface,
                primaryText: primary,
                secondaryText: secondary,
                semanticRed: redText,
                semanticOrange: orangeText,
                semanticGreen: greenText,
                barRed: increasedContrast ? redText : TooltipSRGB(red: 1.000, green: 0.455, blue: 0.435),
                barOrange: increasedContrast ? orangeText : TooltipSRGB(red: 1.000, green: 0.655, blue: 0.220),
                calibratedBarAccent: calibrated,
                barTrack: TooltipSRGB(red: 1.0, green: 1.0, blue: 1.0, alpha: increasedContrast ? 0.22 : 0.14),
                statusDotRing: TooltipSRGB(red: 0.08, green: 0.09, blue: 0.11, alpha: 0.95),
                dividerOpacity: increasedContrast ? 0.55 : 0.38
            )
        }
    }

    func heroTextColor(forRemainingPercent pct: Double?) -> TooltipSRGB {
        guard let pct, pct.isFinite else { return primaryText }
        if pct <= 15 { return semanticRed }
        if pct <= 30 { return semanticOrange }
        return primaryText
    }

    func rowPercentTextColor(forRemainingPercent pct: Double) -> TooltipSRGB {
        guard pct.isFinite else { return primaryText }
        return pct <= 15 ? semanticRed : primaryText
    }

    func barAccent(forRemainingPercent pct: Double) -> TooltipSRGB {
        guard pct.isFinite else { return calibratedBarAccent }
        if pct <= 15 { return barRed }
        if pct <= 30 { return barOrange }
        return calibratedBarAccent
    }

    func barGradient(forRemainingPercent pct: Double) -> TooltipBarGradientSpec {
        let trailing = barAccent(forRemainingPercent: pct)
        let leading: TooltipSRGB
        switch colorScheme {
        case .light:
            leading = trailing.mixed(with: .white, ratio: increasedContrast ? 0.06 : 0.11)
        case .dark:
            fallthrough
        @unknown default:
            leading = trailing.mixed(with: surface.nominalCompositeSurface, ratio: increasedContrast ? 0.08 : 0.14)
        }
        return TooltipBarGradientSpec(leading: leading, trailing: trailing)
    }

    func minimumContrastAcrossBackdrops(for foreground: TooltipSRGB) -> Double {
        let resolved = foreground.alpha >= 0.999 ? foreground : foreground.composited(over: surface.nominalCompositeSurface)
        let cNominal = surface.nominalCompositeSurface.contrastRatio(with: resolved)
        let cDark = surface.darkestCompositeSurface.contrastRatio(with: resolved)
        let cBright = surface.brightestCompositeSurface.contrastRatio(with: resolved)
        return min(cNominal, min(cDark, cBright))
    }

    private static func calibrateAccentForSurface(
        _ raw: TooltipSRGB,
        colorScheme: ColorScheme,
        increasedContrast: Bool,
        surface: TooltipSurfaceSpec
    ) -> TooltipSRGB {
        let seed = raw.alpha < 0.05 ? TooltipSRGB.defaultAccent : raw.withAlpha(1.0)
        let targetNominal = increasedContrast ? 5.6 : 4.6
        let targetExtreme = increasedContrast ? 4.8 : 4.52

        let meetsTargets: (TooltipSRGB) -> Bool = { candidate in
            let cNom = surface.nominalCompositeSurface.contrastRatio(with: candidate)
            let cDark = surface.darkestCompositeSurface.contrastRatio(with: candidate)
            let cBright = surface.brightestCompositeSurface.contrastRatio(with: candidate)
            return cNom >= targetNominal && min(cDark, cBright) >= targetExtreme
        }

        if meetsTargets(seed) {
            return seed
        }

        let (rawHue, rawSat, rawBri) = seed.hsv
        let isAchromatic = rawSat < 0.06
        let hue = isAchromatic ? (215.0 / 360.0) : rawHue

        switch colorScheme {
        case .light:
            let boostedSat: Double = isAchromatic
                ? 0.08
                : min(0.88, max(rawSat, rawSat + (1.0 - rawSat) * 0.48 * max(0.0, (rawBri - 0.55) / 0.45)))
            let candidateAt: (Double) -> TooltipSRGB = { u in
                let ramp = min(1.0, u / 0.35)
                let sat = rawSat + (boostedSat - rawSat) * ramp
                let bri = max(0.02, rawBri * (1.0 - u))
                return TooltipSRGB(hue: hue, saturation: sat, brightness: bri)
            }
            var lo = 0.0
            var hi = 1.0
            for _ in 0..<12 {
                let mid = 0.5 * (lo + hi)
                if meetsTargets(candidateAt(mid)) {
                    hi = mid
                } else {
                    lo = mid
                }
            }
            return candidateAt(hi)

        case .dark:
            fallthrough
        @unknown default:
            let baseSat = isAchromatic ? 0.08 : max(rawSat, 0.24)
            let candidateAt: (Double) -> TooltipSRGB = { u in
                if u <= 0.55 {
                    let t = u / 0.55
                    let bri = rawBri + (1.0 - rawBri) * t
                    let sat = baseSat * (1.0 - 0.12 * t)
                    return TooltipSRGB(hue: hue, saturation: sat, brightness: bri)
                } else {
                    let t = (u - 0.55) / 0.45
                    let sat = (baseSat * 0.88) * (1.0 - t)
                    return TooltipSRGB(hue: hue, saturation: sat, brightness: 1.0)
                }
            }
            var lo = 0.0
            var hi = 1.0
            for _ in 0..<12 {
                let mid = 0.5 * (lo + hi)
                if meetsTargets(candidateAt(mid)) {
                    hi = mid
                } else {
                    lo = mid
                }
            }
            return candidateAt(hi)
        }
    }
}

enum TooltipReadoutFormatter {
    static func clampedPercent(_ value: Double) -> Double {
        guard value.isFinite else { return 0.0 }
        return min(100.0, max(0.0, value))
    }

    static func barProgressFraction(_ value: Double) -> CGFloat {
        CGFloat(clampedPercent(value) / 100.0)
    }

    static func heroValueText<Credit: AdditiveArithmetic & Comparable>(
        balanceDisplay: String?,
        creditsRemaining: Credit?,
        creditsTotal: Credit?,
        remainingPercent: Double?,
        showPercentageSign: Bool
    ) -> String? {
        if let bal = balanceDisplay?.trimmingCharacters(in: .whitespacesAndNewlines), !bal.isEmpty {
            return bal
        }
        if let c = creditsRemaining {
            if let tot = creditsTotal, tot > .zero {
                return "\(c) / \(tot)"
            }
            return "\(c) 积分"
        }
        guard let rem = remainingPercent, rem.isFinite else { return nil }
        return "\(QuotaSnapshot.displayPercentInt(rem))\(showPercentageSign ? "%" : "")"
    }

    static func formattedPercent(_ value: Double, showPercentageSign: Bool) -> String {
        let safe = value.isFinite ? value : 0.0
        let num = QuotaSnapshot.displayPercentInt(safe)
        return showPercentageSign ? "\(num)%" : "\(num)"
    }
}
