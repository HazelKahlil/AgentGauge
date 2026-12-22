import NousCore
import AppKit
import Combine
import QuartzCore
import SwiftUI

extension Notification.Name {
    static let agentGaugeOpenMenuBarIconPicker = Notification.Name("AgentGauge.OpenMenuBarIconPicker")
    static let agentGaugeOpenUpdateInspector = Notification.Name("AgentGauge.OpenUpdateInspector")
}

@main
@MainActor
final class NousAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var statusUpdateBadgeLayer: CALayer?
    private var checkUpdatesMenuItem: NSMenuItem?
    private var menuPanel: MenuBarPanelController!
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
        if let idx = argv.firstIndex(of: "--render-menu-demo"), idx + 1 < argv.count {
            SpendDemoRenderer.renderContextMenuPreviews(to: URL(fileURLWithPath: argv[idx + 1], isDirectory: true))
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
        let delegate = NousAppDelegate()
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

        let store = NousStore.shared
        if CommandLine.arguments.contains("--promo-demo-data") {
            store.enablePromoDemoMode()
        }

        NotificationCenter.default.publisher(for: WebUsageFetcher.loginWindowsDidChange)
            .sink { [weak self] _ in self?.updateWindowActivation() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .nousLanguageDidChange)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.setupMainMenu()
                self?.tokenSpendWindow?.title = L10n.tr("本地 Token 花费与统计校验")
            }
            .store(in: &cancellables)

        if NousAppIcon.shared.pinnedID != nil { NousAppIcon.shared.apply(to: NSApp) }
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)
            .compactMap { $0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication }
            .filter { $0.bundleIdentifier == "com.apple.dock" }
            .receive(on: RunLoop.main)
            .sink { _ in
                if NSApp.activationPolicy() == .regular {
                    NousAppIcon.shared.scheduleApply(to: NSApp)
                }
            }
            .store(in: &cancellables)
        AccountPrivacy.shared.start()
        setupMainMenu()
        setupStatusItem()
        setupSignalHandlers()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            self?.menuPanel.prepare()
        }

        // Pre-warm installed macOS app discovery, 90 brand icons & 60 curated menu bar SVGs off-main-thread so first open is 0ms instant.
        AgentID.prewarmInstalledAppsAsync()
        AppIconCache.prewarmBundledIconsAsync()
        MenuBarIconStore.shared.prewarmPresetsAsync()

        store.start()
        if !CommandLine.arguments.contains("--promo-demo-data") {
            UpdateManager.shared.start()
            LegacyInstallMigration.schedule { [weak self] in
                guard let self, !menuPanel.isExpanded, NSApp.modalWindow == nil else { return false }
                switch UpdateManager.shared.state {
                case .downloading, .installing: return false
                default: return true
                }
            }
            // Immediately hydrate last verified Token Spend snapshot (<0.5ms off-main-thread) for 0ms instant first open,
            // then quietly warm incremental file scan after UI settles.
            TokenSpendStore.shared.prehydrateStartupSnapshotAsync()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                TokenSpendStore.shared.warmInBackground()
            }
        }

        if promoPopoverAgent != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) { [weak self] in
                guard let self, let btn = self.statusItem.button else { return }
                self.menuPanel.show(from: btn, preview: true)
            }
        } else if !store.accessibilityTrusted
            || CommandLine.arguments.contains("--open-settings")
            || CommandLine.arguments.contains("--promo-badge-studio") {
            openSettingsWindow()
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // An update can finish activating after the first post-promotion frame.
        if NSApp.activationPolicy() == .regular {
            NousAppIcon.shared.scheduleApply(to: NSApp)
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        AccountPrivacy.shared.stop()
        UpdateManager.shared.stop()
        NousStore.shared.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if WebUsageFetcher.shared.hasOpenLoginWindows { return true }
        openSettingsWindow()
        return true
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let rootView = MenuBarPopoverView(
            onOpenSettings: { [weak self] in
                self?.menuPanel.dismiss()
                self?.openSettingsWindow()
            },
            onOpenLogin: { [weak self] agentID in
                self?.menuPanel.dismiss()
                NousStore.shared.openWebLogin(for: agentID)
            },
            onQuit: { [weak self] in
                self?.menuPanel.dismiss()
                self?.quitApp()
            },
            onOpenTokenSpend: { [weak self] in
                self?.menuPanel.dismiss()
                self?.openTokenSpendWindow()
            },
            initialAgent: promoPopoverAgent
        )
        menuPanel = MenuBarPanelController(statusItem: statusItem, content: rootView)
        if let button = statusItem.button {
            button.setAccessibilityExpanded(false)
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            // One primary toggle per press, before mouse-up tracking or focus changes.
            button.sendAction(on: [.leftMouseDown, .rightMouseUp])
            button.toolTip = "\(AppIdentity.name)（左键查看额度与花费 · 右键快捷切换图标与检查更新）"
        }
        refreshStatusItemAppearance()

        // Pass explicit emitted `newState` from `@Published` (avoids willSet stale-read!),
        // and use post-mutation `MenuBarIconStore.didChange` so clicking an icon
        // updates the live top macOS status bar synchronously in <0.2ms even while NSMenu is open!
        UpdateManager.shared.$state
            .sink { [weak self] newState in
                UpdateReminder.observe(newState)
                self?.refreshStatusItemAppearance(overrideHasUpdate: newState.hasUnreadUpdate)
                self?.refreshCheckUpdatesMenuItem(state: newState)
            }
            .store(in: &cancellables)

        MenuBarIconStore.shared.didChange
            .sink { [weak self] in
                self?.refreshStatusItemAppearance()
            }
            .store(in: &cancellables)
    }

    private func refreshStatusItemAppearance(overrideHasUpdate: Bool? = nil) {
        guard let btn = statusItem?.button else { return }
        let hasUpdate = overrideHasUpdate ?? UpdateManager.shared.state.hasUnreadUpdate
        let img = MenuBarIconStore.shared.image()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        menuPanel.updateIcon(img)
        btn.wantsLayer = true

        if hasUpdate {
            let dot: CALayer
            if let existing = statusUpdateBadgeLayer {
                dot = existing
            } else {
                let d = CALayer()
                d.zPosition = 1 // Keep the update badge above the expanded status-item material.
                d.cornerRadius = 3.0
                d.backgroundColor = NSColor.systemRed.cgColor
                d.borderColor = NSColor.white.withAlphaComponent(0.85).cgColor
                d.borderWidth = 0.75
                d.shadowColor = NSColor.black.cgColor
                d.shadowOpacity = 0.35
                d.shadowRadius = 1.2
                d.shadowOffset = CGSize(width: 0, height: -0.5)
                btn.layer?.addSublayer(d)
                statusUpdateBadgeLayer = d
                dot = d
            }
            btn.layoutSubtreeIfNeeded()
            let b = btn.bounds
            let dotSize: CGFloat = 6.0
            dot.frame = CGRect(
                x: max(12, b.width - dotSize - 2.5),
                y: max(2.5, b.height - dotSize - 3.0),
                width: dotSize,
                height: dotSize
            )
            dot.isHidden = false
            btn.toolTip = "\(AppIdentity.name) · 发现新版本可更新（左键查看 · 右键快捷菜单）"
        } else {
            statusUpdateBadgeLayer?.isHidden = true
            btn.toolTip = "\(AppIdentity.name)（左键查看额度与花费 · 右键快捷切换图标与检查更新）"
        }

        // Force synchronous WindowServer repaint during NSMenu NSEventTrackingRunLoopMode!
        btn.needsDisplay = true
        btn.displayIfNeeded()
        CATransaction.commit()
        CATransaction.flush()
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = (event?.type == .rightMouseUp)
            || (event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            menuPanel.dismiss()
            showStatusItemContextMenu(from: sender)
        } else {
            togglePopover(sender)
        }
    }

    private func showStatusItemContextMenu(from sender: NSStatusBarButton) {
        let menu = buildStatusItemContextMenu()
        statusItem.menu = menu
        sender.performClick(nil)
        statusItem.menu = nil
    }

    private func buildStatusItemContextMenu() -> NSMenu {
        let menu = NSMenu(title: AppIdentity.name)
        let updater = UpdateManager.shared

        // 0. Compact Status / Update Header (live Run/Pause toggle or vivid accent Update banner)
        let headerItem = NSMenuItem()
        let headerView = StatusBarMenuHeaderView(
            store: .shared,
            updater: updater,
            onToggleMaster: {
                NousStore.shared.isMasterEnabled.toggle()
            },
            onTriggerUpdate: { [weak self, weak menu] in
                menu?.cancelTracking()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) {
                    self?.openUpdateInspectorAction()
                }
            }
        )
        headerItem.view = headerView
        menu.addItem(headerItem)
        menu.addItem(NSMenuItem.separator())

        // 1. Pure AppKit 6×2 Visual Quick-Pick Grid (14pt native rail)
        let visualGridItem = NSMenuItem()
        let quickGridView = StatusBarQuickIconNSView(
            iconStore: .shared,
            onSelectIcon: { [weak menu] selection, shouldClose in
                MenuBarIconStore.shared.select(selection)
                if shouldClose {
                    menu?.cancelTracking()
                }
            }
        )
        visualGridItem.view = quickGridView
        menu.addItem(visualGridItem)

        // 2. Native Side-Expanding Submenu for All 60 Curated Icons (Pure AppKit, zero scroll, 120Hz hover, live preview!)
        let allIconsTitle = MenuBarIconStore.presets.count == 60
            ? L10n.tr("全部 60 款图标")
            : "All \(MenuBarIconStore.presets.count) Icons"
        let allIconsItem = NSMenuItem(title: allIconsTitle, action: nil, keyEquivalent: "")
        allIconsItem.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        let allIconsSubmenu = NSMenu(title: allIconsTitle)
        let fullGridMenuItem = NSMenuItem()
        let fullGridView = StatusBarFullIconSubmenuNSView(
            iconStore: .shared,
            onSelectIcon: { [weak menu] selection, shouldClose in
                MenuBarIconStore.shared.select(selection)
                if shouldClose {
                    menu?.cancelTracking()
                }
            }
        )
        fullGridMenuItem.view = fullGridView
        allIconsSubmenu.addItem(fullGridMenuItem)
        allIconsItem.submenu = allIconsSubmenu
        menu.addItem(allIconsItem)

        let importCustom = NSMenuItem(title: L10n.tr("导入自定义图标…"), action: #selector(importCustomMenuBarIconAction), keyEquivalent: "")
        importCustom.target = self
        importCustom.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil)
        menu.addItem(importCustom)

        menu.addItem(NSMenuItem.separator())

        // 3. Core Actions (Zero duplicates, native shortcut alignment)
        let refreshItem = NSMenuItem(title: L10n.tr("刷新全部额度"), action: #selector(refreshAllQuotasAction), keyEquivalent: "")
        refreshItem.target = self
        refreshItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(refreshItem)

        let spendItem = NSMenuItem(title: L10n.tr("本地 Token 花费…"), action: #selector(openTokenSpendWindow), keyEquivalent: "t")
        spendItem.target = self
        spendItem.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: nil)
        menu.addItem(spendItem)

        let settingsItem = NSMenuItem(title: L10n.tr("设置…"), action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        if !updater.state.hasUnreadUpdate {
            let checkUpdateItem = NSMenuItem(title: L10n.tr("检查更新…"), action: #selector(checkForUpdatesFromMenuAction), keyEquivalent: "")
            checkUpdateItem.target = self
            checkUpdateItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
            menu.addItem(checkUpdateItem)
        }

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: L10n.tr("退出 \(AppIdentity.name)"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func importCustomMenuBarIconAction() {
        MenuBarIconImportPanel.present(renderAsTemplate: true)
    }

    @objc private func openMenuBarIconPickerAction() {
        openSettingsWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            NotificationCenter.default.post(name: .agentGaugeOpenMenuBarIconPicker, object: nil)
        }
    }

    @objc private func openUpdateInspectorAction() {
        openSettingsWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            NotificationCenter.default.post(name: .agentGaugeOpenUpdateInspector, object: nil)
        }
    }

    @objc private func checkForUpdatesFromMenuAction() {
        openSettingsWindow()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            NotificationCenter.default.post(name: .agentGaugeOpenUpdateInspector, object: nil)
        }
        Task { await UpdateManager.shared.checkForUpdates(userInitiated: true) }
    }

    @objc private func refreshAllQuotasAction() {
        Task { await NousStore.shared.refreshAll(forceWebProbe: true) }
    }

    @objc private func showAboutPanelAction() {
        NSApp.activate(ignoringOtherApps: true)
        let updater = UpdateManager.shared
        let credits = NSAttributedString(
            string: "https://usage.komorebi.date",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: AppIdentity.name,
            .applicationVersion: "v\(updater.currentVersion)",
            .version: "",
            .credits: credits
        ])
    }

    private func refreshCheckUpdatesMenuItem(state: UpdateState? = nil) {
        guard let item = checkUpdatesMenuItem else { return }
        switch state ?? UpdateManager.shared.state {
        case .available(let m):
            item.title = "发现新版本 v\(m.version) — 立即更新…"
        case .checking:
            item.title = "正在检查更新…"
        case .downloading(let m, let progress):
            item.title = "正在下载 v\(m.version)（\(Int(round(progress * 100)))%）…"
        case .installing(let m):
            item.title = "正在安装 v\(m.version)…"
        default:
            item.title = "检查更新…"
        }
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton) {
        if menuPanel.isExpanded {
            menuPanel.dismiss()
        } else {
            menuPanel.show(from: sender)
            Task { @MainActor in
                NousStore.shared.syncFastLocalStateOnUIWake()
            }
        }
    }

    private func updateWindowActivation(closing: NSWindow? = nil) {
        let hasSettings = (settingsWindow?.isVisible == true && settingsWindow !== closing)
        let hasTokenSpend = (tokenSpendWindow?.isVisible == true && tokenSpendWindow !== closing)
        let visible = WebUsageFetcher.shared.hasOpenLoginWindows || hasSettings || hasTokenSpend
        NousAppIcon.shared.setDockVisible(visible, in: NSApp)
    }

    @objc private func openTokenSpendWindow() {
        NousAppIcon.shared.setDockVisible(true, in: NSApp)
        TokenSpendStore.shared.ensureLoaded()

        if let window = tokenSpendWindow {
            if window.isMiniaturized { window.deminiaturize(nil) }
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
        window.title = L10n.tr("本地 Token 花费与统计校验")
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
        let hosting = FirstMouseHostingView(rootView: rootView)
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
        NousAppIcon.shared.setDockVisible(true, in: NSApp)

        if let window = settingsWindow {
            if window.isMiniaturized { window.deminiaturize(nil) }
            centerWindowOnActiveScreen(window)
            window.makeKeyAndOrderFront(nil)
            window.makeFirstResponder(nil)
            window.orderFrontRegardless()
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: SettingsWindowMetrics.width, height: SettingsWindowMetrics.height),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = AppIdentity.name
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.titlebarSeparatorStyle = .none
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.initialFirstResponder = nil
        window.collectionBehavior = [.moveToActiveSpace, .managed]
        window.isReleasedWhenClosed = false

        window.minSize = NSSize(width: SettingsWindowMetrics.width, height: SettingsWindowMetrics.height)
        let rootView = SettingsWindowView()
        let hosting = FirstMouseHostingView(rootView: rootView)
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
        NousStore.shared.shutdown()
        NSApp.terminate(nil)
    }

    /// Installs a standard macOS main menu with an Edit menu so `Cmd+V/C/X/A/Z` work natively
    /// across every SwiftUI `TextField`, `SecureField`, `NSPopover`, Sheet, and `WKWebView`
    /// even when AgentGauge runs as a menu bar (`.accessory`) app.
    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // 1. Application Menu (Native macOS Apple-adjacent menu: About, Check for Updates, Settings, Icon Picker, Quit)
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: AppIdentity.name)

        let aboutItem = NSMenuItem(title: L10n.tr("关于 \(AppIdentity.name)"), action: #selector(showAboutPanelAction), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)

        let checkUpdatesItem = NSMenuItem(title: L10n.tr("检查更新…"), action: #selector(checkForUpdatesFromMenuAction), keyEquivalent: "")
        checkUpdatesItem.target = self
        appMenu.addItem(checkUpdatesItem)
        self.checkUpdatesMenuItem = checkUpdatesItem

        appMenu.addItem(NSMenuItem.separator())

        let settingsMenuItem = NSMenuItem(title: L10n.tr("设置…"), action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsMenuItem.target = self
        appMenu.addItem(settingsMenuItem)

        let iconPickerMenuItem = NSMenuItem(title: L10n.tr("菜单栏图标…"), action: #selector(openMenuBarIconPickerAction), keyEquivalent: "")
        iconPickerMenuItem.target = self
        appMenu.addItem(iconPickerMenuItem)

        let spendMenuItem = NSMenuItem(title: L10n.tr("本地 Token 花费…"), action: #selector(openTokenSpendWindow), keyEquivalent: "t")
        spendMenuItem.target = self
        appMenu.addItem(spendMenuItem)

        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: L10n.tr("隐藏 \(AppIdentity.name)"), action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        let hideOthers = NSMenuItem(title: L10n.tr("隐藏其他"), action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthers)
        appMenu.addItem(withTitle: L10n.tr("全部显示"), action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: "")
        appMenu.addItem(NSMenuItem.separator())
        let quitItem = NSMenuItem(title: L10n.tr("退出 \(AppIdentity.name)"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        appMenu.addItem(quitItem)
        appMenuItem.submenu = appMenu
        refreshCheckUpdatesMenuItem()

        // 2. Edit Menu (Enables Cmd+V / Cmd+C / Cmd+X / Cmd+A / Cmd+Z / Cmd+Shift+Z globally)
        let editMenuItem = NSMenuItem()
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: L10n.tr("编辑"))
        editMenu.addItem(withTitle: L10n.tr("撤销"), action: Selector(("undo:")), keyEquivalent: "z")
        let redoItem = NSMenuItem(title: L10n.tr("重做"), action: Selector(("redo:")), keyEquivalent: "z")
        redoItem.keyEquivalentModifierMask = [.command, .shift]
        editMenu.addItem(redoItem)
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: L10n.tr("剪切"), action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: L10n.tr("拷贝"), action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: L10n.tr("粘贴"), action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        let pastePlain = NSMenuItem(title: L10n.tr("粘贴并匹配样式"), action: #selector(NSTextView.pasteAsPlainText(_:)), keyEquivalent: "v")
        pastePlain.keyEquivalentModifierMask = [.command, .option, .shift]
        editMenu.addItem(pastePlain)
        editMenu.addItem(withTitle: L10n.tr("删除"), action: #selector(NSText.delete(_:)), keyEquivalent: "")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: L10n.tr("全选"), action: #selector(NSResponder.selectAll(_:)), keyEquivalent: "a")
        editMenuItem.submenu = editMenu

        // 3. Window Menu (Cmd+W to close Settings / Token Spend / Login window cleanly)
        let windowMenuItem = NSMenuItem()
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: L10n.tr("窗口"))
        windowMenu.addItem(withTitle: L10n.tr("关闭窗口"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        windowMenu.addItem(withTitle: L10n.tr("最小化"), action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenuItem.submenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func setupSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)
        for sig in [SIGINT, SIGTERM] {
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            source.setEventHandler {
                NousStore.shared.shutdown()
                NSApp.terminate(nil)
            }
            source.resume()
            objc_setAssociatedObject(self, "sig_\(sig)", source, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        }
    }
}
