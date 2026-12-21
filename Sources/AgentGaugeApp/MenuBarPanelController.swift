import AgentGaugeCore
import AppKit
import QuartzCore
import SwiftUI

/// Align the top of the reveal with the status item on its own screen.
struct MenuBarPanelPlacement {
    static let size = CGSize(width: 448, height: 344)
    let frame: CGRect
    let anchor: CGPoint

    init(button: CGRect, visibleFrame: CGRect, scale: CGFloat) {
        let size = Self.size
        let left = max(visibleFrame.minX + 6, min(button.midX - size.width / 2, visibleFrame.maxX - size.width - 6))
        let top = min(button.minY, visibleFrame.maxY) - 4
        frame = CGRect(x: (left * scale).rounded() / scale,
                       y: (top * scale).rounded() / scale - size.height,
                       width: size.width, height: size.height)
        // Near a display edge the button need not be above the card's centre.
        anchor = CGPoint(x: button.midX - frame.minX, y: size.height)
    }
}

/// A reversal starts at the last frame actually displayed, including when
/// two clicks arrive within one refresh interval.
struct MenuBarPanelTransition {
    let start: CGFloat
    let opening: Bool
    let reduceMotion: Bool
    private(set) var lastTime: TimeInterval?
    private(set) var elapsed: TimeInterval = 0

    var duration: TimeInterval {
        let distance = opening ? 1 - start : start
        return (reduceMotion ? 0.12 : opening ? 0.52 : 0.30) * sqrt(distance)
    }

    mutating func progress(at time: TimeInterval) -> CGFloat {
        // Start with the first presented frame. A late callback (e.g. during
        // app activation) must not jump over the handoff from icon to card.
        let interval = max(0, time - (lastTime ?? time))
        lastTime = time
        elapsed += min(interval, 1.0 / 30)
        guard duration > 0, elapsed < duration else { return opening ? 1 : 0 }
        let t = elapsed / duration
        // Give the glyph time to travel. Retraction eases into motion so the
        // arrow lingers briefly, without a delayed action or a queued timer.
        let eased = opening && !reduceMotion ? t * (2 - t) : t * t * (3 - 2 * t)
        return opening ? start + (1 - start) * eased : start * (1 - eased)
    }
}

/// All three elements sample one reversible timeline. AppKit's positive Y
/// points up in both the image and the unflipped panel viewport.
struct MenuBarPanelFrame {
    let iconOpacity: CGFloat
    let iconOffset: CGFloat
    let chevronOpacity: CGFloat
    let chevronOffset: CGFloat
    let highlightOpacity: CGFloat
    let scale: CGFloat
    let alpha: CGFloat

    init(progress: CGFloat, reduceMotion: Bool) {
        func smooth(_ x: CGFloat) -> CGFloat {
            let t = min(1, max(0, x))
            return t * t * (3 - 2 * t)
        }

        // The icon leads, sliding down at its original size. The card follows
        // progressively, while the up chevron settles into the vacated slot.
        highlightOpacity = smooth(progress / 0.24)
        let exit = min(1, progress / 0.66)
        iconOpacity = 1 - smooth(exit)
        iconOffset = reduceMotion ? 0 : -0.55 * exit
        chevronOpacity = smooth((progress - 0.43) / 0.46)
        chevronOffset = reduceMotion ? 0 : -0.15 * (1 - chevronOpacity)
        scale = reduceMotion ? 1 : 0.12 + 0.88 * progress
        alpha = reduceMotion ? progress : smooth((progress - 0.04) / 0.72)
    }

    func surfaceRect(anchor: CGPoint) -> CGRect {
        let size = MenuBarPanelPlacement.size
        return CGRect(x: anchor.x * (1 - scale), y: anchor.y * (1 - scale),
                      width: size.width * scale, height: size.height * scale)
    }
}

/// Forward the click that brings a window forward to its SwiftUI control.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class MenuBarPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var dismiss: (() -> Void)?
    override func cancelOperation(_ sender: Any?) { dismiss?() }
    override func performClose(_ sender: Any?) { dismiss?() }
}

/// A single, unflipped coordinate space for the material, moving icon and
/// chevron. The status button retains ownership of its hit area and actions.
final class MenuBarSelectionView: NSView {
    private let material = NSVisualEffectView()
    private let tint = CAGradientLayer()
    private let icon = NSImageView()
    private let arrow = CAShapeLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        autoresizingMask = [.width, .height]
        setAccessibilityElement(false)
        material.material = .menu
        material.blendingMode = .behindWindow
        material.state = .active
        material.wantsLayer = true
        addSubview(material)
        // AppKit may reorder view-backed layers when joining the window.
        tint.zPosition = 1
        layer?.addSublayer(tint)
        icon.imageScaling = .scaleNone
        icon.wantsLayer = true
        icon.setAccessibilityElement(false)
        addSubview(icon)
        icon.layer?.zPosition = 2
        arrow.zPosition = 3
        arrow.fillColor = nil
        arrow.lineWidth = 1.4
        arrow.lineCap = .round
        arrow.lineJoin = .round
        layer?.addSublayer(arrow)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    private func updateColors() {
        // Some menu-bar hosts flatten the backdrop. Keep noise and contrast
        // bounded even there, and honour Reduce Transparency without sampling.
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let opaque = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        let alpha: CGFloat = opaque ? 1 : 0.92
        func gray(_ value: CGFloat) -> CGColor {
            NSColor(srgbRed: value, green: value, blue: value, alpha: alpha).cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        material.isHidden = opaque
        tint.colors = dark ? [gray(0.383), gray(0.372)] : [gray(0.814), gray(0.802)]
        tint.startPoint = CGPoint(x: 0.5, y: 1)
        tint.endPoint = CGPoint(x: 0.5, y: 0)
        icon.contentTintColor = dark ? .white : .black
        arrow.strokeColor = NSColor(white: dark ? 1 : 0, alpha: dark ? 0.90 : 0.80).cgColor
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        let size = CGSize(width: min(48, bounds.width), height: min(24, bounds.height))
        guard size.width > 0, size.height > 0 else { return }
        let frame = CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                           width: size.width, height: size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if material.frame != frame {
            material.frame = frame
            material.maskImage = NSImage(size: size, flipped: false) { rect in
                NSColor.black.setFill()
                NSBezierPath(roundedRect: rect, xRadius: rect.height / 2, yRadius: rect.height / 2).fill()
                return true
            }
        }
        tint.frame = frame
        tint.cornerRadius = frame.height / 2
        icon.setFrameSize(bounds.size)
        arrow.frame = bounds
        arrow.contentsScale = window?.backingScaleFactor ?? 2
        // 9.5 × 5.5 pt including the round caps, independent of the user's
        // icon size. Lower only the chevron by 1 pt (2 px at Retina scale)
        // for optical alignment in the menu bar's unflipped coordinate space.
        let center = CGPoint(x: bounds.midX, y: bounds.midY - 1)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: center.x - 4.05, y: center.y - 2.05))
        path.addLine(to: CGPoint(x: center.x, y: center.y + 2.05))
        path.addLine(to: CGPoint(x: center.x + 4.05, y: center.y - 2.05))
        arrow.path = path
        CATransaction.commit()
    }

    func setIcon(_ image: NSImage) {
        icon.image = image
        updateColors()
    }

    func render(_ frame: MenuBarPanelFrame) {
        let height = icon.image?.size.height ?? 0
        material.alphaValue = frame.highlightOpacity
        tint.opacity = Float(frame.highlightOpacity)
        icon.alphaValue = frame.iconOpacity
        icon.setFrameOrigin(CGPoint(x: 0, y: height * frame.iconOffset))
        arrow.opacity = Float(frame.chevronOpacity)
        arrow.setAffineTransform(CGAffineTransform(translationX: 0, y: height * frame.chevronOffset))
    }
}

@MainActor
final class MenuBarPanelController: NSObject {
    private let panel: MenuBarPanel
    private let surface: NSView
    private let resetContent: () -> Void
    private weak var statusItem: NSStatusItem?
    private var transition: MenuBarPanelTransition?
    private var displayLink: CADisplayLink?
    private var localMonitor: Any?
    private var globalMonitor: Any?
    private var progress: CGFloat = 0
    private var anchor = CGPoint.zero
    // NSStatusBarButton's press highlight belongs to mouse tracking. Keep
    // selection separate so mouse-up and pointer exit cannot remove it.
    private let selection = MenuBarSelectionView(frame: .zero)
    private var restingIcon = NSImage()
    private(set) var isExpanded = false

    init(statusItem: NSStatusItem, content: MenuBarPopoverView) {
        self.statusItem = statusItem
        let didClose = content.didClose
        resetContent = { didClose.send() }
        let bounds = CGRect(origin: .zero, size: MenuBarPanelPlacement.size)
        panel = MenuBarPanel(contentRect: bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let host = FirstMouseHostingView(rootView: content)
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = bounds
        host.autoresizingMask = [.width, .height]

        let radius: CGFloat = 20
        let effect = NSVisualEffectView(frame: bounds)
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.addSubview(host)
        surface = NSView(frame: bounds)
        surface.autoresizesSubviews = false
        surface.addSubview(effect)
        super.init()
        surface.wantsLayer = true
        surface.layer?.cornerCurve = .continuous
        surface.layer?.cornerRadius = radius
        surface.layer?.masksToBounds = true

        panel.title = AppIdentity.name
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.animationBehavior = .none
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .popUpMenu
        panel.collectionBehavior = [.moveToActiveSpace, .transient, .fullScreenAuxiliary, .ignoresCycle]
        let viewport = NSView(frame: bounds)
        viewport.wantsLayer = true
        panel.contentView = viewport
        panel.dismiss = { [weak self] in self?.dismiss() }
    }

    /// Mount the fixed-size SwiftUI hierarchy once. Keep its view identity
    /// across orders so reopening does not rebuild all rows and glass buttons.
    func prepare() {
        guard surface.superview == nil else { return }
        panel.contentView?.addSubview(surface)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    func updateIcon(_ image: NSImage) {
        restingIcon = image
        guard let button = statusItem?.button else { return }
        if selection.superview == nil {
            button.image = image
        } else {
            button.image = NSImage(size: image.size)
            selection.setIcon(image)
        }
    }

    func show(from button: NSStatusBarButton, preview: Bool = false) {
        guard !isExpanded, let window = button.window, let screen = window.screen else { return }
        isExpanded = true
        if !preview { startMonitoring() }
        let rect = window.convertToScreen(button.convert(button.bounds, to: nil))
        let layout = MenuBarPanelPlacement(button: rect, visibleFrame: screen.visibleFrame,
                                           scale: screen.backingScaleFactor)
        anchor = layout.anchor
        if panel.frame != layout.frame {
            panel.setFrame(layout.frame, display: false)
        }
        if !panel.isVisible {
            panel.alphaValue = 0
            prepare()
        }
        panel.ignoresMouseEvents = false
        button.setAccessibilityExpanded(true)
        prepareSelection(on: button)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(nil)
        animate(opening: true, animated: !preview, screen: screen)
    }

    func dismiss() {
        guard isExpanded else { return }
        isExpanded = false
        stopMonitoring()
        statusItem?.button?.setAccessibilityExpanded(false)
        panel.ignoresMouseEvents = true
        animate(opening: false, animated: true, screen: panel.screen)
    }

    private func animate(opening: Bool, animated: Bool, screen: NSScreen?) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let motion = MenuBarPanelTransition(start: progress, opening: opening, reduceMotion: reduceMotion)
        transition = motion
        guard animated, motion.duration > 0, let screen else {
            render(motion, progress: opening ? 1 : 0)
            return
        }
        // Anchor the first sample after setup, instead of waiting a second
        // refresh interval before the first visible movement.
        _ = transition?.progress(at: CACurrentMediaTime())
        if displayLink == nil {
            let link = screen.displayLink(target: self, selector: #selector(step(_:)))
            displayLink = link
            link.add(to: .main, forMode: .common)
        }
    }

    @objc private func step(_ link: CADisplayLink) {
        guard link === displayLink, let next = transition?.progress(at: link.targetTimestamp),
              let transition else { return }
        render(transition, progress: next)
    }

    private func render(_ motion: MenuBarPanelTransition, progress: CGFloat) {
        self.progress = progress
        let frame = MenuBarPanelFrame(progress: progress, reduceMotion: motion.reduceMotion)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // Scale only the wrapper. A layer-only transform would leave events
        // in the full-size coordinates until the animation finished.
        let rect = frame.surfaceRect(anchor: anchor)
        if surface.frame != rect {
            surface.frame = rect
            surface.bounds = CGRect(origin: .zero, size: MenuBarPanelPlacement.size)
        }
        panel.alphaValue = frame.alpha
        selection.render(frame)
        CATransaction.commit()

        guard progress == (motion.opening ? 1 : 0) else { return }
        displayLink?.invalidate()
        displayLink = nil
        transition = nil
        if !motion.opening {
            panel.orderOut(nil)
            statusItem?.button?.image = restingIcon
            selection.removeFromSuperview()
            resetContent()
        } else {
            panel.invalidateShadow()
        }
    }

    private func prepareSelection(on button: NSStatusBarButton) {
        button.wantsLayer = true
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if selection.superview !== button {
            selection.frame = button.bounds
            button.addSubview(selection)
            // Reserve the original width; the overlay now draws the icon.
            button.image = NSImage(size: restingIcon.size)
            selection.setIcon(restingIcon)
            selection.layoutSubtreeIfNeeded()
            selection.render(MenuBarPanelFrame(progress: progress, reduceMotion: false))
        }
        CATransaction.commit()
    }

    private func startMonitoring() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            guard let self, let window = event.window, window !== self.statusItem?.button?.window,
                  window !== self.panel, window.parent !== self.panel,
                  window.level < .popUpMenu else { return event }
            self.dismiss()
            return event
        }
        // The system can deliver the menu-bar press to a global monitor
        // before the status item's action. Never treat that press as outside.
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            guard let self, let button = self.statusItem?.button, let window = button.window else { return }
            let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
            if Self.isOutside(NSEvent.mouseLocation, anchor: anchor, panel: self.panel.frame) {
                self.dismiss()
            }
        }
        // A nonactivating panel does not require an app activation round trip.
        // App-level resign notifications can also precede a second icon click.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(resigned),
                              name: NSWorkspace.activeSpaceDidChangeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(switchedApp(_:)),
                              name: NSWorkspace.didActivateApplicationNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resigned),
                                               name: NSApplication.didChangeScreenParametersNotification, object: NSApp)
    }

    nonisolated static func isOutside(_ point: CGPoint, anchor: CGRect, panel: CGRect) -> Bool {
        !anchor.insetBy(dx: -1, dy: -1).contains(point) && !panel.contains(point)
    }

    @objc private func switchedApp(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        dismiss()
    }

    @objc private func resigned() { dismiss() }

    private func stopMonitoring() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
}
