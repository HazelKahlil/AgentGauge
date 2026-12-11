import AgentGaugeCore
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
final class AgentGaugeAppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var statusUpdateBadgeLayer: CALayer?
    private var checkUpdatesMenuItem: NSMenuItem?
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
            button.target = self
            button.action = #selector(statusItemClicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "AgentGauge（左键查看额度与花费 · 右键快捷切换图标与检查更新）"
        }
        refreshStatusItemAppearance()

        UpdateManager.shared.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshStatusItemAppearance()
                self?.refreshCheckUpdatesMenuItem()
            }
            .store(in: &cancellables)

        MenuBarIconStore.shared.$selection
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshStatusItemAppearance()
            }
            .store(in: &cancellables)

        MenuBarIconStore.shared.$customIcons
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.refreshStatusItemAppearance()
            }
            .store(in: &cancellables)
    }

    private func refreshStatusItemAppearance() {
        guard let btn = statusItem?.button else { return }
        let hasUpdate = UpdateManager.shared.state.hasUnreadUpdate
        let img = MenuBarIconStore.shared.image(pointSize: 18)
        btn.image = img
        btn.wantsLayer = true

        if hasUpdate {
            let dot: CALayer
            if let existing = statusUpdateBadgeLayer {
                dot = existing
            } else {
                let d = CALayer()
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
            btn.toolTip = "AgentGauge · 发现新版本可更新（左键查看 · 右键快捷菜单）"
        } else {
            statusUpdateBadgeLayer?.isHidden = true
            btn.toolTip = "AgentGauge（左键查看额度与花费 · 右键快捷切换图标与检查更新）"
        }
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = (event?.type == .rightMouseUp)
            || (event?.modifierFlags.contains(.control) == true)

        if isRightClick {
            if popover.isShown {
                popover.performClose(sender)
            }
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
        let menu = NSMenu(title: "AgentGauge")
        let iconStore = MenuBarIconStore.shared
        let updater = UpdateManager.shared

        // Prominent top update item whenever an update is pushed
        if case .available(let manifest) = updater.state {
            let updateNow = NSMenuItem(
                title: "发现新版本 v\(manifest.version) — 立即更新…",
                action: #selector(openUpdateInspectorAction),
                keyEquivalent: ""
            )
            updateNow.target = self
            updateNow.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
            menu.addItem(updateNow)
            menu.addItem(NSMenuItem.separator())
        }

        // 1. Quick Menu Bar Icon Switcher Submenu
        let iconMenuItem = NSMenuItem(title: "切换菜单栏图标", action: nil, keyEquivalent: "")
        iconMenuItem.image = iconStore.image(pointSize: 16)
        let iconSubmenu = NSMenu(title: "切换菜单栏图标")

        // Default liquid icon
        let defaultItem = NSMenuItem(
            title: "默认 · 液位量规",
            action: #selector(selectDefaultMenuBarIcon),
            keyEquivalent: ""
        )
        defaultItem.target = self
        defaultItem.image = MenuBarIconStore.makeDefaultLiquidTemplateIcon(pointSize: 16)
        defaultItem.state = (iconStore.selection == .defaultLiquid) ? .on : .off
        iconSubmenu.addItem(defaultItem)

        // Quick favorites (recents first, then curated signatures)
        var quickIDs: [String] = []
        for id in iconStore.recentPresetIDs + MenuBarIconStore.quickFavoritePresetIDs {
            if !quickIDs.contains(id) {
                quickIDs.append(id)
            }
            if quickIDs.count >= 8 { break }
        }
        if !quickIDs.isEmpty {
            iconSubmenu.addItem(NSMenuItem.separator())
            let header = NSMenuItem(title: "快捷切换", action: nil, keyEquivalent: "")
            header.isEnabled = false
            iconSubmenu.addItem(header)
            for id in quickIDs {
                guard let preset = MenuBarIconStore.preset(for: id) else { continue }
                let item = NSMenuItem(title: preset.title, action: #selector(selectPresetMenuBarIcon(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = preset.id
                item.image = iconStore.presetImage(for: preset.id, pointSize: 16)
                item.state = (iconStore.selection == .preset(preset.id)) ? .on : .off
                iconSubmenu.addItem(item)
            }
        }

        // All 5 categorized submenus (full 48-icon catalog 1-click accessible!)
        iconSubmenu.addItem(NSMenuItem.separator())
        for category in MenuBarIconCategory.concreteCategories {
            let presetsInCat = MenuBarIconStore.presets.filter { $0.category == category }
            let catItem = NSMenuItem(title: "\(category.title)（\(presetsInCat.count)）", action: nil, keyEquivalent: "")
            if let first = presetsInCat.first {
                catItem.image = iconStore.presetImage(for: first.id, pointSize: 15)
            }
            let catSub = NSMenu(title: category.title)
            for preset in presetsInCat {
                let pItem = NSMenuItem(title: preset.title, action: #selector(selectPresetMenuBarIcon(_:)), keyEquivalent: "")
                pItem.target = self
                pItem.representedObject = preset.id
                pItem.image = iconStore.presetImage(for: preset.id, pointSize: 16)
                pItem.state = (iconStore.selection == .preset(preset.id)) ? .on : .off
                catSub.addItem(pItem)
            }
            catItem.submenu = catSub
            iconSubmenu.addItem(catItem)
        }

        // Custom imported icons section (when user has imported any)
        if !iconStore.customIcons.isEmpty {
            iconSubmenu.addItem(NSMenuItem.separator())
            let customHeader = NSMenuItem(title: "我的自定义图标", action: nil, keyEquivalent: "")
            customHeader.isEnabled = false
            iconSubmenu.addItem(customHeader)
            for custom in iconStore.customIcons {
                let cItem = NSMenuItem(title: custom.name, action: #selector(selectCustomMenuBarIcon(_:)), keyEquivalent: "")
                cItem.target = self
                cItem.representedObject = custom.id
                cItem.image = iconStore.customImage(for: custom, pointSize: 16)
                cItem.state = (iconStore.selection == .custom(custom.id)) ? .on : .off
                iconSubmenu.addItem(cItem)
            }
        }

        iconSubmenu.addItem(NSMenuItem.separator())
        let browseAll = NSMenuItem(title: "打开图标库选择全部 48 款…", action: #selector(openMenuBarIconPickerAction), keyEquivalent: "")
        browseAll.target = self
        browseAll.image = NSImage(systemSymbolName: "square.grid.2x2", accessibilityDescription: nil)
        iconSubmenu.addItem(browseAll)

        let importCustom = NSMenuItem(title: "导入自定义图标…", action: #selector(importCustomMenuBarIconAction), keyEquivalent: "")
        importCustom.target = self
        importCustom.image = NSImage(systemSymbolName: "plus.circle", accessibilityDescription: nil)
        iconSubmenu.addItem(importCustom)

        iconMenuItem.submenu = iconSubmenu
        menu.addItem(iconMenuItem)

        menu.addItem(NSMenuItem.separator())

        // 2. Quick Actions & Check for Updates
        let refreshItem = NSMenuItem(title: "立即刷新全部额度", action: #selector(refreshAllQuotasAction), keyEquivalent: "")
        refreshItem.target = self
        refreshItem.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: nil)
        menu.addItem(refreshItem)

        let spendItem = NSMenuItem(title: "本地 Token 花费…", action: #selector(openTokenSpendWindow), keyEquivalent: "")
        spendItem.target = self
        spendItem.image = NSImage(systemSymbolName: "chart.bar.xaxis", accessibilityDescription: nil)
        menu.addItem(spendItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsItem.target = self
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: nil)
        menu.addItem(settingsItem)

        let checkUpdateTitle: String = {
            if case .available(let m) = updater.state {
                return "发现新版本 v\(m.version)…"
            }
            return "检查更新…（v\(updater.currentVersion)）"
        }()
        let checkUpdateItem = NSMenuItem(title: checkUpdateTitle, action: #selector(checkForUpdatesFromMenuAction), keyEquivalent: "")
        checkUpdateItem.target = self
        checkUpdateItem.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: nil)
        menu.addItem(checkUpdateItem)

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "退出 AgentGauge", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        return menu
    }

    @objc private func selectDefaultMenuBarIcon() {
        MenuBarIconStore.shared.select(.defaultLiquid)
    }

    @objc private func selectPresetMenuBarIcon(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        MenuBarIconStore.shared.select(.preset(id))
    }

    @objc private func selectCustomMenuBarIcon(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        MenuBarIconStore.shared.select(.custom(id))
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
        Task { await AgentGaugeStore.shared.refreshAll(forceWebProbe: true) }
    }

    @objc private func showAboutPanelAction() {
        NSApp.activate(ignoringOtherApps: true)
        let updater = UpdateManager.shared
        let credits = NSAttributedString(
            string: "原生 macOS 26 Tahoe AI 算力水位监控与本地 Token 花费统计\n官网：https://usage.komorebi.date",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .foregroundColor: NSColor.secondaryLabelColor
            ]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "AgentGauge",
            .applicationVersion: "v\(updater.currentVersion)",
            .version: "build \(updater.currentBuild)",
            .credits: credits
        ])
    }

    private func refreshCheckUpdatesMenuItem() {
        guard let item = checkUpdatesMenuItem else { return }
        switch UpdateManager.shared.state {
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
            accessibilityTrusted: AgentGaugeStore.shared.accessibilityTrusted,
            hasUpdateBanner: UpdateManager.shared.state.hasUnreadUpdate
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

        // 1. Application Menu (Native macOS Apple-adjacent menu: About, Check for Updates, Settings, Icon Picker, Quit)
        let appMenuItem = NSMenuItem()
        mainMenu.addItem(appMenuItem)
        let appMenu = NSMenu(title: "AgentGauge")

        let aboutItem = NSMenuItem(title: "关于 AgentGauge", action: #selector(showAboutPanelAction), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)

        let checkUpdatesItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdatesFromMenuAction), keyEquivalent: "")
        checkUpdatesItem.target = self
        appMenu.addItem(checkUpdatesItem)
        self.checkUpdatesMenuItem = checkUpdatesItem

        appMenu.addItem(NSMenuItem.separator())

        let settingsMenuItem = NSMenuItem(title: "设置…", action: #selector(openSettingsWindow), keyEquivalent: ",")
        settingsMenuItem.target = self
        appMenu.addItem(settingsMenuItem)

        let iconPickerMenuItem = NSMenuItem(title: "菜单栏图标…", action: #selector(openMenuBarIconPickerAction), keyEquivalent: "")
        iconPickerMenuItem.target = self
        appMenu.addItem(iconPickerMenuItem)

        let spendMenuItem = NSMenuItem(title: "本地 Token 花费…", action: #selector(openTokenSpendWindow), keyEquivalent: "t")
        spendMenuItem.target = self
        appMenu.addItem(spendMenuItem)

        appMenu.addItem(NSMenuItem.separator())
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
        refreshCheckUpdatesMenuItem()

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
