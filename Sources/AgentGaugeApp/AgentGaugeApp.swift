import AgentGaugeCore
import AppKit
import Combine
import QuartzCore
import SwiftUI

@main
@MainActor
final class AgentGaugeAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var popover: NSPopover!
    private var settingsWindow: NSWindow?
    private var tokenSpendWindow: NSWindow?
    private var cancellables = Set<AnyCancellable>()

    static func main() {
        let argv = CommandLine.arguments
        if argv.contains("--audit-token-spend") {
            SpendDemoRenderer.runCLIAudit()
            exit(0)
        }
        if let idx = argv.firstIndex(of: "--render-spend-demo"), idx + 1 < argv.count {
            SpendDemoRenderer.renderDemoScreenshots(to: URL(fileURLWithPath: argv[idx + 1], isDirectory: true))
            exit(0)
        }
        if argv.contains("--json") {
            let filter: String? = {
                if let idx = argv.firstIndex(of: "--agent"), idx + 1 < argv.count {
                    return argv[idx + 1]
                }
                for a in argv where a.hasPrefix("--agent=") {
                    return String(a.dropFirst("--agent=".count))
                }
                return nil
            }()
            print(QuotaJSONReport.cliJSONString(filterAgentRawValue: filter))
            exit(0)
        }
        SubprocessEnvSanitizer.sanitizeCurrentProcessEnvironment()
        let app = NSApplication.shared
        let delegate = AgentGaugeAppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    private var promoPopoverAgent: AgentID? {
        for arg in CommandLine.arguments where arg.hasPrefix("--promo-popover=") {
            let raw = String(arg.dropFirst("--promo-popover=".count))
            return AgentID(rawValue: raw) ?? .antigravity
        }
        return nil
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ensure any older running instance (e.g. v1.1.0–v1.2.1 in memory after Finder drag-replace) yields cleanly!
        UpdateManager.terminateOlderRunningInstancesIfNeeded()

        if CommandLine.arguments.contains("--promo-dark") {
            NSApp.appearance = NSAppearance(named: .darkAqua)
        }

        let store = AgentGaugeStore.shared
        if CommandLine.arguments.contains("--promo-demo-data") {
            store.enablePromoDemoMode()
        }

        NotificationCenter.default.publisher(for: WebUsageFetcher.loginWindowsDidChange)
            .sink { [weak self] _ in self?.updateWindowActivation() }
            .store(in: &cancellables)

        setupMainMenu()
        setupPopover()
        setupStatusItem()
        setupSignalHandlers()

        // Pre-warm installed macOS app discovery & bundled icons off-main-thread so opening Settings/Catalog is 0ms instant.
        AgentID.prewarmInstalledAppsAsync()
        AppIconCache.prewarmBundledIconsAsync()

        store.start()
        if !CommandLine.arguments.contains("--promo-demo-data") {
            UpdateManager.shared.start()
            // Quietly pre-warm the incremental Token Spend file cache after UI settles so clicking `花费` is instant (0ms).
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                TokenSpendStore.shared.warmInBackground()
            }
        }

        if promoPopoverAgent != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                guard let self, let btn = self.statusItem.button else { return }
                self.popover.show(relativeTo: btn.bounds, of: btn, preferredEdge: .minY)
                self.popover.contentViewController?.view.window?.makeKey()
                self.popover.contentViewController?.view.window?.makeFirstResponder(nil)
            }
        } else if !store.accessibilityTrusted
            || CommandLine.arguments.contains("--open-settings")
            || CommandLine.arguments.contains("--promo-badge-studio") {
            openSettingsWindow()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        UpdateManager.shared.stop()
        AgentGaugeStore.shared.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if WebUsageFetcher.shared.hasOpenLoginWindows { return true }
        openSettingsWindow()
        return true
    }

    private func setupPopover() {
        let pop = NSPopover()
        pop.contentSize = NSSize(width: 448, height: 344)
        pop.behavior = (promoPopoverAgent != nil) ? .applicationDefined : .transient
        pop.animates = (promoPopoverAgent == nil)

        let rootView = MenuBarPopoverView(
            onOpenSettings: { [weak self] in
                self?.popover.performClose(nil)
                self?.openSettingsWindow()
            },
            onOpenLogin: { [weak self] agentID in
                self?.popover.performClose(nil)
                AgentGaugeStore.shared.openWebLogin(for: agentID)
            },
            onQuit: { [weak self] in
                self?.popover.performClose(nil)
                self?.quitApp()
            },
            onOpenTokenSpend: { [weak self] in
                self?.popover.performClose(nil)
                self?.openTokenSpendWindow()
            },
            initialAgent: promoPopoverAgent
        )
        pop.contentViewController = NSHostingController(rootView: rootView)
        self.popover = pop
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.image = Self.makeMenuBarTemplateIcon(hasUpdateDot: UpdateManager.shared.state.hasUnreadUpdate)
            button.image?.isTemplate = true
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        UpdateManager.shared.$state
            .map(\.hasUnreadUpdate)
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] hasUpdate in
                guard let btn = self?.statusItem?.button else { return }
                btn.image = Self.makeMenuBarTemplateIcon(hasUpdateDot: hasUpdate)
                btn.image?.isTemplate = true
            }
            .store(in: &cancellables)
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if popover.isShown {
            popover.performClose(sender)
        } else {
            AgentGaugeStore.shared.syncFastLocalStateOnUIWake()
            NSApp.activate(ignoringOtherApps: true)
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
            popover.contentViewController?.view.window?.makeFirstResponder(nil)
        }
    }

    /// Crisp 18x18 monochrome template icon matching Concept 01 (Liquid Wave Vessel + back wave + knockout bubble + optional update dot).
    private static func makeMenuBarTemplateIcon(hasUpdateDot: Bool = false) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let img = NSImage(size: size, flipped: false) { _ in
            let rect = NSRect(x: 1.8, y: 1.8, width: 14.4, height: 14.4)
            let squircle = NSBezierPath(roundedRect: rect, xRadius: 3.6, yRadius: 3.6)

            NSGraphicsContext.saveGraphicsState()
            if hasUpdateDot {
                // Carve clean halo around top-right update dot so it reads sharply on any wallpaper
                let clipPath = NSBezierPath(rect: NSRect(origin: .zero, size: size))
                clipPath.windingRule = .evenOdd
                clipPath.appendOval(in: NSRect(x: 12.1, y: 12.1, width: 5.2, height: 5.2))
                clipPath.addClip()
            }

            NSColor.black.setStroke()
            squircle.lineWidth = 1.4
            squircle.stroke()

            NSGraphicsContext.saveGraphicsState()
            let inner = NSBezierPath(roundedRect: rect.insetBy(dx: 1.15, dy: 1.15), xRadius: 2.5, yRadius: 2.5)
            inner.addClip()

            let backWave = NSBezierPath()
            backWave.move(to: NSPoint(x: 2.2, y: 9.8))
            backWave.curve(
                to: NSPoint(x: 15.8, y: 9.6),
                controlPoint1: NSPoint(x: 6.2, y: 11.8),
                controlPoint2: NSPoint(x: 11.2, y: 7.8)
            )
            NSColor.black.withAlphaComponent(0.48).setStroke()
            backWave.lineWidth = 1.0
            backWave.stroke()

            let front = NSBezierPath()
            front.windingRule = .evenOdd
            front.move(to: NSPoint(x: 2.0, y: 2.0))
            front.line(to: NSPoint(x: 2.0, y: 8.2))
            front.curve(
                to: NSPoint(x: 16.0, y: 8.6),
                controlPoint1: NSPoint(x: 6.4, y: 6.4),
                controlPoint2: NSPoint(x: 11.4, y: 10.6)
            )
            front.line(to: NSPoint(x: 16.0, y: 2.0))
            front.close()

            front.appendOval(in: NSRect(x: 5.5, y: 4.1, width: 2.3, height: 2.3))

            NSColor.black.setFill()
            front.fill()
            NSGraphicsContext.restoreGraphicsState()
            NSGraphicsContext.restoreGraphicsState()

            if hasUpdateDot {
                NSColor.black.setFill()
                NSBezierPath(ovalIn: NSRect(x: 13.0, y: 13.0, width: 3.4, height: 3.4)).fill()
            }
            return true
        }
        img.isTemplate = true
        return img
    }

    private func updateWindowActivation(closing: NSWindow? = nil) {
        let hasSettings = (settingsWindow?.isVisible == true && settingsWindow !== closing)
        let hasTokenSpend = (tokenSpendWindow?.isVisible == true && tokenSpendWindow !== closing)
        if WebUsageFetcher.shared.hasOpenLoginWindows || hasSettings || hasTokenSpend {
            NSApp.setActivationPolicy(.regular)
        } else {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    @objc private func openTokenSpendWindow() {
        NSApp.setActivationPolicy(.regular)
        TokenSpendStore.shared.ensureLoaded()

        if let window = tokenSpendWindow {
            centerWindowOnActiveScreen(window)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(nil)
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let windowHeight: CGFloat = 660
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 652, height: windowHeight),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "本地 Token 花费与统计校验"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.initialFirstResponder = nil
        window.collectionBehavior = [.moveToActiveSpace, .managed]
        window.isReleasedWhenClosed = false

        let rootView = TokenSpendDetailSheet(
            spendStore: .shared,
            fixedHeight: windowHeight,
            isStandaloneWindow: true
        ) { [weak window] in
            window?.close()
        }
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        window.contentView = hosting

        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
            .receive(on: RunLoop.main)
            .sink { [weak self, weak window] _ in
                self?.updateWindowActivation(closing: window)
            }
            .store(in: &cancellables)

        self.tokenSpendWindow = window
        centerWindowOnActiveScreen(window)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func openSettingsWindow() {
        NSApp.setActivationPolicy(.regular)

        if let window = settingsWindow {
            centerWindowOnActiveScreen(window)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(nil)
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let initialHeight = SettingsWindowMetrics.height(
            accessibilityTrusted: AgentGaugeStore.shared.accessibilityTrusted
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsWindowMetrics.width, height: initialHeight),
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = "AgentGauge"
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.initialFirstResponder = nil
        window.collectionBehavior = [.moveToActiveSpace, .managed]
        window.isReleasedWhenClosed = false

        let rootView = SettingsWindowView(
            onHeightChange: { [weak window] newHeight in
                guard let window else { return }
                let currentHeight = window.frame.height
                guard abs(currentHeight - newHeight) > 0.5 else { return }
                var frame = window.frame
                let delta = newHeight - currentHeight
                frame.size.height = newHeight
                frame.origin.y -= delta
                frame.size.width = SettingsWindowMetrics.width
                window.setFrame(frame, display: true, animate: false)
            },
            onOpenTokenSpend: { [weak self] in
                self?.openTokenSpendWindow()
            }
        )
        let hosting = NSHostingView(rootView: rootView)
        hosting.sizingOptions = []
        hosting.safeAreaRegions = []
        window.contentView = hosting

        NotificationCenter.default.publisher(for: NSWindow.willCloseNotification, object: window)
            .receive(on: RunLoop.main)
            .sink { [weak self, weak window] _ in
                self?.updateWindowActivation(closing: window)
            }
            .store(in: &cancellables)

        self.settingsWindow = window
        centerWindowOnActiveScreen(window)
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(nil)
        window.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
    }

    private func centerWindowOnActiveScreen(_ window: NSWindow) {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else {
            window.center()
            return
        }
        let wSize = window.frame.size
        let x = visible.midX - wSize.width / 2.0
        let y = visible.midY - wSize.height / 2.0
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    @objc private func quitApp() {
        AgentGaugeStore.shared.shutdown()
        NSApp.terminate(nil)
    }

    /// Installs a standard macOS main menu with an Edit menu so `Cmd+V/C/X/A/Z` work natively
    /// across every SwiftUI `TextField`, `SecureField`, `NSPopover`, Sheet, and `WKWebView`
    /// even when AgentGauge runs as a menu bar (`.accessory`) app.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. Application Menu
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "AgentGauge")
        appMenu.addItem(withTitle: "隐藏 AgentGauge", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: "隐藏其他", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: "全部显示", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: "退出 AgentGauge", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu

        // 2. Edit Menu (Enables Cmd+V / Cmd+C / Cmd+X / Cmd+A / Cmd+Z / Cmd+Shift+Z globally)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(withTitle: "撤销", action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: "重做", action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let pastePlain = NSMenuItem(title: "粘贴并匹配样式", action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
        pastePlain.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(pastePlain)
        editMenu.addItem(withTitle: "删除", action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "全选", action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        // 3. Window Menu (Cmd+W to close Settings / Token Spend / Login window cleanly)
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(withTitle: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        for sig in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                AgentGaugeStore.shared.shutdown()
                NSApp.terminate(nil)
            }
            source.resume()
            objc_setAssociatedObject(self, "sig_\(sig)", source, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}
