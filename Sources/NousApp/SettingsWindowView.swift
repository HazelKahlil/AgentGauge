import NousCore
import AppKit
import SwiftUI

struct SettingsWindowView: View {
    @ObservedObject var store = NousStore.shared
    @ObservedObject var updater = UpdateManager.shared
    @ObservedObject var iconStore = MenuBarIconStore.shared
    @ObservedObject private var langStore = AppLanguageStore.shared

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var windowState
    @State private var reminderVersion: String?

    @AppStorage(SettingsLayoutPreference.topNavigationKey) private var useTopNavigation = SettingsLayoutPreference.defaultTopNavigation
    @State private var route = SettingsRouteState()
    @State private var showLogsSheet = false
    @State private var showCatalog = false
    @State private var showUpdateInspector = false
    @State private var isVersionPillHovered = false

    private var hasActiveSheetOrPopover: Bool {
        showLogsSheet || showCatalog || showUpdateInspector
    }

    private var showsUpdateBanner: Bool {
        // On the overview the footer already shows an available release. Keep
        // download progress, failures and manual updates visible as usual.
        if route.page == .overview, updater.autoCheckUpdates, case .available = updater.state { return false }
        return route.page != .general && updater.state.hasUnreadUpdate
    }

    private var rightCanvasBackground: Color {
        if scheme == .dark {
            return reduceTransparency
                ? Color(white: 0.135)
                : Color(red: 0.128, green: 0.133, blue: 0.148).opacity(0.93)
        } else {
            return reduceTransparency
                ? Color(white: 0.968)
                : Color(red: 0.966, green: 0.969, blue: 0.977).opacity(0.91)
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            if !useTopNavigation {
                SettingsSidebarView(
                    store: store,
                    currentPage: route.page,
                    onSelectPage: select,
                    onManageApps: { showCatalog = true }
                )

                Divider().opacity(0.55)
            }

            VStack(spacing: 0) {
                if useTopNavigation {
                    SettingsTopNavigationBar(
                        currentPage: route.page,
                        onSelectPage: select
                    )

                    Divider().opacity(0.55)
                }
                if route.page == .spend {
                    TokenSpendDetailSheet(
                        spendStore: .shared,
                        isEmbedded: true,
                        onClose: { select(.overview) }
                    )
                    .frame(maxWidth: 900)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.opacity)
                } else {
                    ScrollViewReader { proxy in
                        SettingsScrollColumn(maximum: 850) {
                            VStack(alignment: .leading, spacing: 0) {
                                Color.clear
                                    .frame(maxWidth: .infinity, minHeight: 0, maxHeight: 0)
                                    .id("settingsPageTop")

                                if showsUpdateBanner {
                                    updateAvailableCallout
                                        .padding(.top, 18)
                                }
                                if !store.accessibilityTrusted {
                                    permissionCallout
                                        .padding(.top, showsUpdateBanner ? 10 : 18)
                                }

                                pageContent
                            }
                            .padding(.bottom, 20)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .settingsScrollFeedback()
                        .onChange(of: route.page) { _, _ in
                            var tx = Transaction()
                            tx.disablesAnimations = true
                            withTransaction(tx) {
                                proxy.scrollTo("settingsPageTop", anchor: .top)
                            }
                        }
                        .onChange(of: route.appearanceTab) { _, _ in
                            if route.page == .appearance {
                                var tx = Transaction()
                                tx.disablesAnimations = true
                                withTransaction(tx) {
                                    proxy.scrollTo("settingsPageTop", anchor: .top)
                                }
                            }
                        }
                    }
                    .transition(.opacity)
                }

                footer
                    .padding(.horizontal, SettingsWindowMetrics.inset)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(rightCanvasBackground)
            .overlay(alignment: .bottomTrailing) {
                if let reminderVersion {
                    UpdateReminderCard(version: reminderVersion) {
                        self.reminderVersion = nil
                    } review: {
                        self.reminderVersion = nil
                        showUpdateInspector = true
                    }
                    .padding(.trailing, SettingsWindowMetrics.inset)
                    .padding(.bottom, 54)
                    .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    .task {
                        do { try await Task.sleep(for: .seconds(12)) } catch { return }
                        self.reminderVersion = nil
                    }
                }
            }
            .animation(GaugeMotion.selection(reduceMotion), value: reminderVersion)
        }
        .background(VisualEffectBackdrop(material: .sidebar, blendingMode: .behindWindow))
        .ignoresSafeArea()
        .focusEffectDisabled()
        .onChange(of: windowState, initial: true) { _, state in
            guard state == .key, route.page == .overview, !hasActiveSheetOrPopover else {
                reminderVersion = nil
                return
            }
            reminderVersion = UpdateReminder.take(updater.state, automatic: updater.autoCheckUpdates)
        }
        .onChange(of: route.page) { reminderVersion = nil }
        .onChange(of: hasActiveSheetOrPopover) { reminderVersion = nil }
        .onChange(of: updater.state) { reminderVersion = nil }
        .onChange(of: updater.autoCheckUpdates) { reminderVersion = nil }
        .onExitCommand {
            if reminderVersion != nil { reminderVersion = nil; return }
            if let destination = route.page.escapeDestination(hasModal: hasActiveSheetOrPopover) {
                select(destination)
            }
        }
        .sheet(isPresented: $showCatalog) {
            AgentCatalogSheet(store: store, isPresented: $showCatalog)
                .focusEffectDisabled()
        }
        .sheet(isPresented: $showLogsSheet) {
            RunningLogsSheet(isPresented: $showLogsSheet)
                .focusEffectDisabled()
        }
        .onReceive(NotificationCenter.default.publisher(for: .agentGaugeOpenMenuBarIconPicker)) { _ in
            dismissTransientPanels()
            route.openMenuBarIconAppearance()
        }
        .onReceive(NotificationCenter.default.publisher(for: .agentGaugeOpenUpdateInspector)) { _ in
            showUpdateInspector = true
        }
        .onChange(of: store.pinnedAgents) { _, ids in
            route.page = route.page.reconciled(with: ids)
        }
        .onAppear {
            CountrySpriteStore.shared.prewarmAllAsync()
            if CommandLine.arguments.contains("--promo-badge-studio") {
                route.openDockBadgeAppearance()
            }
        }
    }

    private func dismissTransientPanels() {
        showCatalog = false
        showLogsSheet = false
    }

    private func select(_ next: SettingsPage) {
        guard route.page != next else { return }
        // Keep the selection feedback local. Animating the entire transaction
        // lays out two long scroll views on each frame during rapid paging.
        route.page = next
    }

    private func navigateToAppearance(_ tab: AppearanceTab) {
        switch tab {
        case .dock: route.openDockBadgeAppearance()
        case .menuBar: route.openMenuBarIconAppearance()
        }
    }

    // MARK: - Footer Bar

    private var footer: some View {
        HStack(spacing: 10) {
            Button {
                showLogsSheet = true
            } label: {
                Label(L10n.tr("运行日志", lang: langStore.language), systemImage: "terminal")
            }
            .buttonStyle(SettingsSubtlePillButtonStyle())

            CountryLanguageFooterButton(onOpenSpend: { select(.spend) })

            Spacer()

            if route.page != .general {
                Button {
                    showUpdateInspector.toggle()
                    if case .idle = updater.state {
                        Task { await updater.checkForUpdates(userInitiated: true) }
                    }
                } label: {
                    versionUpdatePillContent
                        .frame(height: 28)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .onHover { isVersionPillHovered = $0 }
                .help(versionUpdateHelpText)
                .popover(isPresented: $showUpdateInspector, arrowEdge: .top) {
                    UpdateInspectorPopover(updater: updater)
                        .focusEffectDisabled()
                }
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(.secondary)
        .frame(height: 52)
        .overlay(alignment: .top) {
            Divider().opacity(0.55)
        }
    }

    // MARK: - Page Router

    @ViewBuilder
    private var pageContent: some View {
        switch route.page {
        case .overview:
            overviewPage
                .transition(.opacity)
        case .spend:
            EmptyView()
        case .general:
            generalPage
                .transition(.opacity)
        case .appearance:
            SettingsAppearanceView(
                store: store,
                iconStore: iconStore,
                tab: $route.appearanceTab
            )
            .transition(.opacity)
        case .alerts:
            MonitoringPreferencesView(store: store)
                .transition(.opacity)
        case .agent(let id):
            SettingsApplicationDetail(
                store: store,
                id: id,
                onBack: { select(.overview) },
                openSpend: { select(.spend) }
            )
            .id(id)
            .transition(.opacity)
        }
    }

    // MARK: - Overview Page

    private var overviewPage: some View {
        VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader(
                "概览",
                subtitle: SettingsRouteState.overviewSubtitle(
                    pinned: store.pinnedAgents,
                    enabled: store.enabledAgents,
                    isMasterEnabled: store.isMasterEnabled
                )
            ) {
                HStack(spacing: 8) {
                    if useTopNavigation {
                        SettingsOverviewTopStatusControls(store: store)
                    }

                    Button {
                        showCatalog = true
                    } label: {
                        Label(L10n.tr("管理应用", lang: langStore.language), systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(SettingsCapsuleButtonStyle())
                }
            }

            if store.pinnedAgents.isEmpty {
                SettingsSectionHeader("监控应用", topPadding: 0)

                HStack(spacing: 12) {
                    Text(L10n.tr("尚未选择监控应用", lang: langStore.language))
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(L10n.tr("添加应用", lang: langStore.language)) {
                        showCatalog = true
                    }
                    .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 18)
                .settingsPlate()
            } else {
                SettingsUsageList(store: store, ids: store.pinnedAgents) { select(.agent($0)) }
            }

            SettingsSectionHeader("常用设置")

            VStack(spacing: 0) {
                menuBarJumpRow

                Divider().opacity(0.45).padding(.leading, 17)

                SettingsSplitToggleRule(
                    title: "Dock 图标余量",
                    valueLabel: store.badgeStyle.shortTitle,
                    symbolName: store.badgeStyle.symbolName,
                    isOn: $store.showDockBadge
                ) {
                    navigateToAppearance(.dock)
                }

                Divider().opacity(0.45).padding(.leading, 17)

                SettingsToggleRule("本地通知", isOn: $store.alertSettings.enabled)
            }
            .settingsPlate()
        }
    }

    private var menuBarJumpRow: some View {
        SettingsJumpRule("菜单栏图标") {
            let img = iconStore.image(pointSize: 18)
            HStack(spacing: 7) {
                Image(nsImage: img)
                    .renderingMode(img.isTemplate ? .template : .original)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.primary)
                    .frame(width: 17, height: 17)
                Text(iconStore.currentSelectionTitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
        } action: {
            navigateToAppearance(.menuBar)
        }
        .accessibilityLabel("更换菜单栏图标，当前为 \(iconStore.currentSelectionTitle)")
    }

    // MARK: - General Page

    private var generalPage: some View {
        let launchBinding = Binding<Bool>(
            get: { store.launchAtLogin },
            set: { store.toggleLaunchAtLogin($0) }
        )

        return VStack(alignment: .leading, spacing: 0) {
            SettingsPageHeader("通用")
            GeneralUpdatesSection(updater: updater, showInspector: $showUpdateInspector)

            SettingsSectionHeader("界面与运行")
            VStack(spacing: 0) {
                SettingsRule("设置导航") {
                    SmoothCapsuleSegment(
                        options: [
                            .init(title: "顶部", value: true),
                            .init(title: "侧边栏", value: false)
                        ],
                        selection: $useTopNavigation,
                        width: 164,
                        accessibilityTitle: "设置导航"
                    )
                    .focusEffectDisabled()
                }

                Divider().opacity(0.45).padding(.leading, 17)

                SettingsJumpRule(
                    "监控状态",
                    hint: !store.accessibilityTrusted
                        ? "需要辅助功能权限以感应 Dock 悬停"
                        : (store.isMasterEnabled ? "悬停 Dock 图标实时展示液态水位" : "已暂停所有 Dock 图标液态覆盖")
                ) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(!store.accessibilityTrusted ? Color.orange : (store.isMasterEnabled ? Color.green : Color.secondary.opacity(0.55)))
                            .frame(width: 8, height: 8)
                        Text(L10n.tr(!store.accessibilityTrusted ? "去授权" : (store.isMasterEnabled ? "运行中" : "已暂停"), lang: langStore.language))
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(!store.accessibilityTrusted ? Color.orange : .secondary)
                    }
                } action: {
                    if !store.accessibilityTrusted {
                        store.requestAccessibility()
                    } else {
                        store.isMasterEnabled.toggle()
                    }
                }

                Divider().opacity(0.45).padding(.leading, 17)

                CountryLanguageGeneralRow()

                Divider().opacity(0.45).padding(.leading, 17)

                SettingsToggleRule(
                    "开机自启",
                    hint: "登录后在菜单栏启动 \(AppIdentity.name)",
                    isOn: launchBinding
                )
            }
            .settingsPlate()
        }
    }

    // MARK: - Version Pill, OTA Banner & Permission Banner

    @ViewBuilder
    private var versionUpdatePillContent: some View {
        switch updater.state {
        case .available(let m):
            HStack(spacing: 4.5) {
                Circle()
                    .fill(Color.red)
                    .frame(width: 5.5, height: 5.5)
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                Text("v\(m.version)")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                Text(L10n.tr("可更新", lang: langStore.language))
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8.5)
            .frame(height: 22)
            .background(Color.accentColor.opacity(isVersionPillHovered ? 0.22 : 0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.75))
            .fixedSize()

        case .checking:
            HStack(spacing: 4.5) {
                Text("v\(updater.currentVersion)")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                SettingsRefreshIcon(isRefreshing: true, size: 10.5)
            }
            .padding(.horizontal, 8)
            .frame(height: 23)
            .contentShape(Capsule())
            .fixedSize()

        case .downloading(_, let progress):
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("\(Int(round(progress * 100)))%")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8.5)
            .frame(height: 22)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.40), lineWidth: 0.75))
            .fixedSize()

        case .installing:
            HStack(spacing: 4) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.66)
                Text("安装中")
                    .font(.system(size: 10.5, weight: .semibold))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 8.5)
            .frame(height: 22)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .fixedSize()

        default:
            HStack(spacing: 4.5) {
                Text("v\(updater.currentVersion)")
                    .font(.system(size: 11.5, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(isVersionPillHovered ? Color.primary : Color.secondary)
                SettingsRefreshIcon(isRefreshing: false, size: 10.5)
                    .foregroundStyle(isVersionPillHovered ? Color.primary.opacity(0.88) : Color.secondary.opacity(0.82))
            }
            .padding(.horizontal, 8)
            .frame(height: 23)
            .background(
                Color.primary.opacity(isVersionPillHovered ? 0.055 : 0.0),
                in: Capsule()
            )
            .contentShape(Capsule())
            .fixedSize()
        }
    }

    private var versionUpdateHelpText: String {
        switch updater.state {
        case .available(let m):
            return "发现新版本 v\(m.version)，点击查看更新详情"
        case .checking:
            return "正在检查更新…"
        default:
            return "当前版本 v\(updater.currentVersion) · 点击检查更新"
        }
    }

    @ViewBuilder
    private var updateAvailableCallout: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            switch updater.state {
            case .available(let m):
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("发现新版本 v\(m.version)")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    if let title = m.title, !title.isEmpty {
                        Text(title)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 6)

                Button(L10n.tr("详情", lang: langStore.language)) {
                    showUpdateInspector = true
                }
                .buttonStyle(SettingsCapsuleButtonStyle(compact: true))

                Button(L10n.tr("一键更新", lang: langStore.language)) {
                    Task { await updater.installUpdate(m) }
                }
                .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))

            case .downloading(let m, let progress):
                Text("正在下载 v\(m.version)… \(Int(round(progress * 100)))%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                Spacer(minLength: 8)
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 130)

            case .installing(let m):
                Text("正在安装 v\(m.version)…")
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 8)
                ProgressView()
                    .controlSize(.small)

            case .failed(let msg, let retryable):
                Text(msg)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                Spacer(minLength: 6)
                if let m = retryable {
                    Button("重试") {
                        Task { await updater.installUpdate(m) }
                    }
                    .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
                }

            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.accentColor.opacity(0.085), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.75)
        )
    }

    private var permissionCallout: some View {
        HStack(spacing: 10) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.orange)

            Text("需要「辅助功能」权限以感应 Dock 悬停并绘制液态水位")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(1)

            Spacer()

            Button("去授权") {
                store.requestAccessibility()
            }
            .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
            .help("在 系统设置 → 隐私与安全性 → 辅助功能 中勾选 \(AppIdentity.name)")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .settingsPlate(cornerRadius: 13)
    }
}

// MARK: - Wide Running Logs Sheet (Adapted for Split Settings Window)

private struct RunningLogsSheet: View {
    @ObservedObject var logger = AppLogger.shared
    @Binding var isPresented: Bool
    @State private var copied = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let recent = Array(logger.entries.suffix(80).reversed())

        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("运行日志")
                    .font(.system(size: 15, weight: .semibold))

                Text("\(logger.entries.count)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.075), in: Capsule())

                Spacer()

                Button {
                    let text = logger.entries.map {
                        "\($0.timeString) [\($0.category)] \(AccountPrivacy.redacted($0.message))"
                    }.joined(separator: "\n")
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                } label: {
                    Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .frame(minWidth: 58)
                }
                .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
                .disabled(logger.entries.isEmpty)

                Button {
                    logger.clear()
                } label: {
                    Label("清空", systemImage: "trash")
                }
                .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
                .disabled(logger.entries.isEmpty)

                Button("完成") {
                    isPresented = false
                }
                .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Divider().opacity(0.45)

            SettingsScrollColumn(inset: 20) {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if recent.isEmpty {
                        Text("暂无运行日志")
                            .font(.system(size: 12.5))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 280)
                    } else {
                        ForEach(recent) { entry in
                            LogEntryItemRow(
                                entry: entry,
                                categoryTint: Self.categoryColor(entry.category)
                            )
                        }
                    }
                }
                .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 580, height: 424)
        .onExitCommand { isPresented = false }
    }

    static func categoryColor(_ cat: String) -> Color {
        switch cat {
        case "Antigravity": return Color(nsColor: AgentID.antigravity.defaultAccentColor)
        case "Cursor", "Grok Build", "Grok Build (Cursor)": return Color(nsColor: AgentID.cursor.defaultAccentColor)
        case "ChatGPT / Codex": return Color(nsColor: AgentID.codex.defaultAccentColor)
        case "Claude": return Color(nsColor: AgentID.claude.defaultAccentColor)
        case "WorkBuddy": return Color(nsColor: AgentID.workbuddy.defaultAccentColor)
        case "Grok Bot": return Color(nsColor: AgentID.grokbot.defaultAccentColor)
        case "Kimi Code": return Color(nsColor: AgentID.kimicode.defaultAccentColor)
        case "Metal", "NativeTile": return Color(nsColor: MineralColorPreset.curated[2].nsColor)
        case "Update": return .accentColor
        default: return .secondary
        }
    }
}

private struct LogEntryItemRow: View {
    let entry: LogEntry
    let categoryTint: Color

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(entry.timeString)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 58, alignment: .leading)

            Text(entry.category)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(categoryTint)
                .padding(.horizontal, 6.5)
                .padding(.vertical, 1.5)
                .background(categoryTint.opacity(0.14), in: Capsule())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Text(AccountPrivacy.redacted(entry.message))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.90))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            isHovered ? Color.primary.opacity(colorScheme == .dark ? 0.075 : 0.045) : Color.clear,
            in: RoundedRectangle(cornerRadius: 7, style: .continuous)
        )
        .onHover { isHovered = $0 }
    }
}

// MARK: - Per-Agent Account, Subscription Tier & Quota Inspector Popover

struct AgentDetailPopover: View {
    @ObservedObject private var codexIcons = CodexDockIcons.shared
    @ObservedObject var store = NousStore.shared
    let agentID: AgentID
    let snapshot: QuotaSnapshot?
    let accent: Color
    let waterColor: NSColor
    let onRefresh: () -> Void
    let onLogin: () -> Void

    private var liveSnap: QuotaSnapshot? {
        store.snapshots[agentID] ?? snapshot
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                if let icon = AppIconCache.icon(for: agentID) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 26, height: 26)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5.5) {
                        Text(agentID.displayName)
                            .font(NousType.label(agentID.displayName, size: 13, weight: .semibold))
                        if let badge = liveSnap?.compactPlanBadge {
                            SettingsPlan(id: agentID, text: badge, customAccent: waterColor)
                        }
                    }
                    Text(AccountPrivacy.redacted(liveSnap?.sourceDescription ?? agentID.themeColorName))
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            Divider().opacity(0.45)

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("登录账号")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    PrivateAccountText(liveSnap?.displayAccountStatus ?? "未识别 / 未登录")
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(
                            (liveSnap?.accountEmail != nil || liveSnap?.accountHandle != nil || liveSnap?.hasLiveReading == true)
                                ? .primary
                                : .secondary
                        )
                        .textSelection(.enabled)
                }

                HStack {
                    Text("订阅套餐")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(liveSnap?.planTier ?? "—")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(liveSnap?.planTier != nil ? .primary : .secondary)
                }
            }

            if agentID.supportsPlanMultiplierBadge, liveSnap?.planTier != nil {
                let email = liveSnap?.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                let currentMult = store.planMultiplier(for: agentID, email: email)
                let canEditMult = (email != nil)
                HStack(spacing: 6) {
                    Text("套餐倍率")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    HStack(spacing: 2.5) {
                        ForEach(agentID.supportedMultiplierChoices) { mult in
                            let isSelected = (currentMult == mult)
                            Button {
                                guard let email else { return }
                                store.setPlanMultiplier(mult, for: agentID, email: email)
                            } label: {
                                Text(mult.shortTitle)
                                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                    .padding(.horizontal, 8)
                                    .frame(height: 21)
                                    .background(isSelected ? accent.opacity(0.18) : Color.clear, in: Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(isSelected ? accent.opacity(0.42) : Color.clear, lineWidth: 0.7)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(!canEditMult)
                        }
                    }
                    .padding(2)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                    .opacity(canEditMult ? 1.0 : 0.45)
                }
                .help(canEditMult ? "按当前应用与登录账号独立记忆套餐倍率（自动 / 3x / 5x / 20x）" : "识别到具体登录邮箱后方可独立保存该账号的套餐倍率")
            }

            if let statusReport = store.serviceStatuses[agentID] {
                ServiceStatusBadgeRow(report: statusReport)
            }

            if let err = liveSnap?.errorMessage, !err.isEmpty {
                Text(AccountPrivacy.redacted(err))
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }

            ProviderCredentialEditorView(agentID: agentID, store: store)

            if let diag = store.diagnosticsByAgent[agentID], !diag.entries.isEmpty {
                ConnectionDiagnosticsDisclosure(summary: diag)
            }

            Divider().opacity(0.45)

            HStack {
                Button(action: onRefresh) {
                    Label("立即刷新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SettingsCapsuleButtonStyle(compact: true))

                Spacer()

                if let liveSnap, agentID.supportsBrowserLoginSync, let url = agentID.webLoginURL {
                    QuotaConnectionActions(
                        url: url,
                        needsLogin: liveSnap.requiresWebLogin || !liveSnap.hasLiveReading,
                        onRefresh: nil,
                        onLogin: onLogin,
                        onEmbeddedLogin: agentID.usesWebKitSessionForQuota ? { store.openEmbeddedWebLogin(for: agentID) } : nil,
                        onRestoreLocal: store.hasPreferredWebOverride(for: agentID) ? {
                            store.restoreLocalAutoDetection(for: agentID)
                        } : nil
                    )
                    .font(.system(size: 11.5, weight: .medium))
                } else if let url = agentID.webLoginURL {
                    Button("打开官网 ↗") {
                        NSWorkspace.shared.open(url)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                }
            }
        }
        .padding(14)
        .frame(width: 348)
    }
}

// MARK: - Per-Agent Theme Color Popover (Brand Default + Curated Swatches + Native ColorPicker)

struct AgentColorPopover: View {
    let agentID: AgentID
    let waterColor: NSColor
    let isCustomColor: Bool
    let numberColorMode: NumberColorMode
    let onColorChange: (String?) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draftColor: NSColor
    @State private var localIsCustom: Bool
    @State private var pendingPickerHex: String?
    @State private var commitTask: Task<Void, Never>?
    @State private var commitGeneration: UInt64 = 0

    init(
        agentID: AgentID,
        waterColor: NSColor,
        isCustomColor: Bool,
        numberColorMode: NumberColorMode,
        onColorChange: @escaping (String?) -> Void
    ) {
        self.agentID = agentID
        self.waterColor = waterColor
        self.isCustomColor = isCustomColor
        self.numberColorMode = numberColorMode
        self.onColorChange = onColorChange
        let initialColor = waterColor.usingColorSpace(.sRGB) ?? waterColor
        self._draftColor = State(initialValue: initialColor)
        self._localIsCustom = State(initialValue: isCustomColor)
    }

    private var activeHex: String {
        draftColor.srgbHexString
    }

    private var curatedPresets: [MineralColorPreset] {
        MineralColorPreset.curated.filter {
            $0.hex.caseInsensitiveCompare(agentID.defaultAccentHex) != .orderedSame
        }
    }

    private var isBrandDefaultSelected: Bool {
        !localIsCustom || activeHex.caseInsensitiveCompare(agentID.defaultAccentHex) == .orderedSame
    }

    private var previewNumberColor: Color {
        switch numberColorMode {
        case .smartInvert, .smokeGray, .obsidianBlack, .white:
            return .white
        case .adaptiveInk:
            return Color(nsColor: draftColor.adaptiveDigitColor(isDarkIcon: false))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(nsColor: draftColor).opacity(0.50),
                                    Color(nsColor: draftColor).opacity(0.92)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                        )
                    Text("68")
                        .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(previewNumberColor)
                        .shadow(color: .black.opacity(0.50), radius: 1.8, y: 0.5)
                }
                .frame(width: 34, height: 28)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(agentID.displayName)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1)
                    Text(localIsCustom ? "自定义 · \(activeHex)" : "默认 · \(agentID.themeColorName)")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }

            HStack(alignment: .center, spacing: 6) {
                WaterSwatchButton(
                    hex: agentID.defaultAccentHex,
                    fallbackColor: agentID.defaultAccentColor,
                    label: "品牌默认 · \(agentID.themeColorName)",
                    isSelected: isBrandDefaultSelected,
                    reduceMotion: reduceMotion
                ) {
                    applyBrandDefault()
                }

                ForEach(curatedPresets) { preset in
                    WaterSwatchButton(
                        hex: preset.hex,
                        fallbackColor: preset.nsColor,
                        label: preset.name,
                        isSelected: !isBrandDefaultSelected
                            && activeHex.caseInsensitiveCompare(preset.hex) == .orderedSame,
                        reduceMotion: reduceMotion
                    ) {
                        applyPreset(preset)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)
            .padding(.vertical, 1)

            Divider().opacity(0.45)

            HStack(spacing: 8) {
                ColorPicker(
                    "自定义色盘",
                    selection: Binding(
                        get: { Color(nsColor: draftColor) },
                        set: { newColor in
                            let resolved = NSColor(newColor).usingColorSpace(.sRGB) ?? NSColor(newColor)
                            let nextHex = resolved.srgbHexString
                            guard nextHex.caseInsensitiveCompare(draftColor.srgbHexString) != .orderedSame else {
                                return
                            }
                            draftColor = resolved
                            localIsCustom = true
                            scheduleThrottledColorCommit(hex: nextHex)
                        }
                    ),
                    supportsOpacity: false
                )
                .font(.system(size: 11.5))

                Spacer(minLength: 8)

                Button("恢复默认") {
                    applyBrandDefault()
                }
                .font(.system(size: 11.5, weight: .medium))
                .buttonStyle(SettingsSwatchPressStyle(reduceMotion: reduceMotion))
                .foregroundStyle(localIsCustom ? Color.accentColor : Color.secondary.opacity(0.45))
                .disabled(!localIsCustom)
                .accessibilityHint("恢复为 \(agentID.themeColorName)")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 13)
        .frame(width: 298)
        .onChange(of: waterColor) { _, newColor in
            if pendingPickerHex == nil && commitTask == nil {
                draftColor = newColor.usingColorSpace(.sRGB) ?? newColor
            }
        }
        .onChange(of: isCustomColor) { _, newValue in
            if pendingPickerHex == nil && commitTask == nil {
                localIsCustom = newValue
            }
        }
        .onDisappear {
            let remainingHex = pendingPickerHex
            cancelPendingCommit()
            if let remainingHex {
                onColorChange(remainingHex)
            }
        }
    }

    private func cancelPendingCommit() {
        commitGeneration &+= 1
        pendingPickerHex = nil
        commitTask?.cancel()
        commitTask = nil
    }

    private func applyBrandDefault() {
        cancelPendingCommit()
        let base = agentID.defaultAccentColor
        draftColor = base.usingColorSpace(.sRGB) ?? base
        localIsCustom = false
        onColorChange(nil)
    }

    private func applyPreset(_ preset: MineralColorPreset) {
        cancelPendingCommit()
        let resolved = preset.nsColor
        draftColor = resolved.usingColorSpace(.sRGB) ?? resolved
        localIsCustom = true
        onColorChange(preset.hex)
    }

    private func scheduleThrottledColorCommit(hex: String) {
        pendingPickerHex = hex
        guard commitTask == nil else { return }
        let generation = commitGeneration
        commitTask = Task { @MainActor in
            defer {
                if generation == commitGeneration {
                    commitTask = nil
                }
            }
            while !Task.isCancelled, generation == commitGeneration, let nextHex = pendingPickerHex {
                pendingPickerHex = nil
                onColorChange(nextHex)
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
        }
    }
}

// MARK: - 90 Mainstream AI & Coding Agents Selector Sheet (Async Discovery + Pre-Indexed Search)

private enum AgentCatalogSearchIndex {
    static let haystacks: [AgentID: String] = {
        var map: [AgentID: String] = [:]
        map.reserveCapacity(AgentID.allCases.count)
        for id in AgentID.allCases {
            var parts: [String] = [
                id.displayName,
                id.shortName,
                id.catalogDisplayName,
                id.rawValue,
                id.category.rawValue,
                id.authKind.badgeLabel
            ]
            parts.append(contentsOf: id.searchKeywords)
            map[id] = parts.joined(separator: " ").lowercased()
        }
        return map
    }()
}

private struct AgentCatalogSheet: View {
    @ObservedObject private var codexIcons = CodexDockIcons.shared
    @ObservedObject var store: NousStore
    @Binding var isPresented: Bool

    @State private var searchText: String = ""
    @State private var showInstalledOnly: Bool = false
    @State private var selectedCategory: AgentCategory? = nil
    @State private var installedSet: Set<AgentID> = []

    private var installedCount: Int { installedSet.count }
    private static let contentWidth: CGFloat = 436
    private static let columnSpacing: CGFloat = 8
    private static let tileWidth: CGFloat = (contentWidth - columnSpacing) / 2.0

    private var filteredAgents: [AgentID] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return AgentID.allCases.filter { id in
            if showInstalledOnly && !installedSet.contains(id) {
                return false
            }
            if let cat = selectedCategory, id.category != cat {
                return false
            }
            if q.isEmpty { return true }
            return (AgentCatalogSearchIndex.haystacks[id] ?? "").contains(q)
        }
    }

    private func pairedRows(for items: [AgentID]) -> [[AgentID]] {
        var rows: [[AgentID]] = []
        rows.reserveCapacity((items.count + 1) / 2)
        var idx = 0
        while idx < items.count {
            let end = min(idx + 2, items.count)
            rows.append(Array(items[idx..<end]))
            idx += 2
        }
        return rows
    }

    var body: some View {
        let pinnedSet = Set(store.pinnedAgents)
        let matching = filteredAgents

        VStack(spacing: 11) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("管理监控应用")
                        .font(.system(size: 15, weight: .semibold))
                    Text("支持 \(AgentID.allCases.count) 款主流 AI / Coding Agent · 本机已装 \(installedCount) 款")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("完成") {
                    isPresented = false
                }
                .buttonStyle(SettingsCapsuleButtonStyle(prominent: true))
                .keyboardShortcut(.cancelAction)
            }
            .frame(width: Self.contentWidth)

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    TextField("搜索 Claude、DeepSeek、Kiro、智谱、网关…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12))
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .background(Color.primary.opacity(0.06), in: Capsule())

                SmoothCapsuleSegment(
                    options: [
                        .init(title: "全部 \(AgentID.allCases.count)", value: false),
                        .init(title: "已装 \(installedCount)", value: true)
                    ],
                    selection: $showInstalledOnly,
                    width: 162,
                    height: 28,
                    accessibilityTitle: "筛选已安装应用"
                )
            }
            .frame(width: Self.contentWidth)

            HStack(spacing: 5) {
                categoryFilterPill(title: "全部分类", category: nil)
                ForEach(AgentCategory.allCases, id: \.self) { cat in
                    categoryFilterPill(title: cat.shortTabTitle, category: cat)
                }
                Spacer()
                Text("已选 \(store.pinnedAgents.count) · 显示 \(matching.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .frame(width: Self.contentWidth)

            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(AgentCategory.allCases, id: \.self) { category in
                        let items = matching.filter { $0.category == category }
                        if !items.isEmpty {
                            Text(category.rawValue)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)
                                .padding(.top, 3)

                            let rows = pairedRows(for: items)
                            ForEach(rows, id: \.first) { row in
                                HStack(spacing: Self.columnSpacing) {
                                    ForEach(row) { agentID in
                                        let accentColor = store.waterColor(for: agentID)
                                        CatalogTileView(
                                            agentID: agentID,
                                            isPinned: pinnedSet.contains(agentID),
                                            isInstalled: installedSet.contains(agentID),
                                            accentHex: accentColor.srgbHexString,
                                            accentColor: Color(nsColor: accentColor),
                                            tileWidth: Self.tileWidth
                                        ) { newPinned in
                                            store.setAgentPinned(agentID, pinned: newPinned)
                                        }
                                        .equatable()
                                    }
                                    if row.count == 1 {
                                        Color.clear
                                            .frame(width: Self.tileWidth, height: 36)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
                .frame(width: Self.contentWidth, alignment: .topLeading)
                .transaction { $0.animation = nil }
            }
            .frame(width: Self.contentWidth)
        }
        .padding(18)
        .frame(width: 472, height: 488)
        .task {
            let discovered = await Task.detached(priority: .userInitiated) {
                Set(AgentID.allCases.filter(\.isInstalledOnMac))
            }.value
            installedSet = discovered
        }
    }

    private func categoryFilterPill(title: String, category: AgentCategory?) -> some View {
        let active = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            Text(title)
                .font(.system(size: 11, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .primary : .secondary)
                .padding(.horizontal, 10)
                .frame(height: 24)
                .background(active ? Color.primary.opacity(0.115) : Color.primary.opacity(0.045), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

private struct CatalogTileView: View, Equatable {
    let agentID: AgentID
    let isPinned: Bool
    let isInstalled: Bool
    let accentHex: String
    let accentColor: Color
    let tileWidth: CGFloat
    let onToggle: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    nonisolated static func == (lhs: CatalogTileView, rhs: CatalogTileView) -> Bool {
        lhs.agentID == rhs.agentID
            && lhs.isPinned == rhs.isPinned
            && lhs.isInstalled == rhs.isInstalled
            && lhs.accentHex == rhs.accentHex
            && lhs.tileWidth == rhs.tileWidth
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        HStack(spacing: 0) {
            // Left+Middle zone toggles pinning once without colliding with the right NSSwitch
            Button {
                onToggle(!isPinned)
            } label: {
                HStack(spacing: 6.5) {
                    if let icon = AppIconCache.icon(for: agentID) {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 20, height: 20)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(accentColor.opacity(0.20))
                            Text(String(agentID.shortName.prefix(1)).uppercased())
                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                .foregroundStyle(accentColor)
                        }
                        .frame(width: 20, height: 20)
                    }

                    HStack(spacing: 4) {
                        Text(agentID.catalogDisplayName)
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.80)

                        if isInstalled {
                            Circle()
                                .fill(Color.green)
                                .frame(width: 5, height: 5)
                                .help("本机已安装")
                        }
                    }

                    Spacer(minLength: 2)

                    Circle()
                        .fill(accentColor)
                        .frame(width: 6.5, height: 6.5)
                }
                .padding(.leading, 9)
                .padding(.trailing, 6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)

            Toggle("监控 \(agentID.catalogDisplayName)", isOn: Binding(
                get: { isPinned },
                set: { onToggle($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
            .padding(.trailing, 8.5)
        }
        .frame(width: tileWidth, height: 36)
        .background(
            colorScheme == .dark
                ? Color.white.opacity(isHovered ? 0.105 : 0.068)
                : Color.white.opacity(isHovered ? 0.94 : 0.78),
            in: shape
        )
        .overlay(
            shape.strokeBorder(
                colorScheme == .dark
                    ? Color.white.opacity(isHovered ? 0.18 : 0.12)
                    : Color.primary.opacity(isHovered ? 0.14 : 0.085),
                lineWidth: 0.65
            )
        )
        .onHover { isHovered = $0 }
    }
}

// MARK: - Remote Push Update Inspector & One-Click Installer Popover

struct UpdateInspectorPopover: View {
    @ObservedObject var updater: UpdateManager

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text("软件更新")
                        .font(.system(size: 13, weight: .semibold))
                    Text("当前版本 v\(updater.currentVersion)")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            Divider().opacity(0.45)

            switch updater.state {
            case .available(let m):
                VStack(alignment: .leading, spacing: 7) {
                    Text(m.title ?? "发现新版本 v\(m.version)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.accentColor)

                    if !m.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 3.5) {
                            ForEach(Array(m.notes.prefix(4).enumerated()), id: \.offset) { _, note in
                                HStack(alignment: .top, spacing: 5) {
                                    Text("•")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                    Text(note)
                                        .font(.system(size: 11))
                                        .foregroundStyle(.primary.opacity(0.88))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }

                    Button {
                        Task { await updater.installUpdate(m) }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "bolt.horizontal.circle.fill")
                                .font(.system(size: 11.5))
                            Text("立即更新至 v\(m.version)")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))
                    .padding(.top, 2)
                }

            case .downloading(let m, let progress):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("正在下载 v\(m.version)…")
                            .font(.system(size: 11.5, weight: .medium))
                        Spacer()
                        Text("\(Int(round(progress * 100)))%")
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                }

            case .installing(let m):
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在安装 v\(m.version) 并准备重启…")
                        .font(.system(size: 11.5, weight: .medium))
                }

            case .checking:
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在检查更新…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                }

            case .upToDate:
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.green)
                    Text("当前已是最新版本（v\(updater.currentVersion)）")
                        .font(.system(size: 11.5, weight: .medium))
                }

            case .failed(let msg, let retryable):
                VStack(alignment: .leading, spacing: 7) {
                    Text(msg)
                        .font(.system(size: 11))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    if let m = retryable {
                        Button("重试更新 v\(m.version)") {
                            Task { await updater.installUpdate(m) }
                        }
                        .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))
                    }
                }

            case .idle:
                Text("发现新版本时会在菜单栏与设置页提示，支持一键安装并自动重启。")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().opacity(0.45)

            // The macOS switch only handles clicks on its thumb. Give the label
            // and empty space their own pointer target but a single keyboard stop.
            let autoCheckTitle = "启动与后台自动检查更新"
            HStack(spacing: 0) {
                Button {
                    updater.autoCheckUpdates.toggle()
                } label: {
                    Text(autoCheckTitle)
                        .font(.system(size: 11.5))
                        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusable(false)
                .accessibilityHidden(true)

                SettingsSwitch(autoCheckTitle, $updater.autoCheckUpdates)
                    .controlSize(.mini)
            }
            .focusEffectDisabled()

            HStack {
                Button {
                    Task { await updater.checkForUpdates(userInitiated: true) }
                } label: {
                    Label("立即检查更新", systemImage: "arrow.clockwise")
                }
                .buttonStyle(SettingsCapsuleButtonStyle(compact: true))

                Spacer()

                Link("更新说明 ↗", destination: GeneralUpdatesSection.historyURL)
                .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
            }
        }
        .padding(14)
        .frame(width: 288)
    }
}
