import NousCore
import AppKit
import Combine
import SwiftUI

struct MenuBarPopoverView: View {
    enum PopoverTab: String, CaseIterable {
        case quota = "额度"
        case spend = "花费"

        var localizedTitle: String { L10n.tr(rawValue) }
    }

    static let tabSize = CGSize(width: 104, height: 42)

    @ObservedObject private var langStore = AppLanguageStore.shared
    @ObservedObject private var codexIcons = CodexDockIcons.shared
    @ObservedObject var store = NousStore.shared
    let spendStore: TokenSpendStore
    @ObservedObject var updater = UpdateManager.shared
    let onOpenSettings: () -> Void
    let onOpenLogin: (AgentID) -> Void
    let onQuit: () -> Void
    var onOpenTokenSpend: (() -> Void)? = nil
    var initialAgent: AgentID? = nil
    var initialTab: PopoverTab = .quota
    let didClose = PassthroughSubject<Void, Never>()
    var offscreenSafeGlass: Bool = false

    @State private var selectedAgent: AgentID?
    @State private var activeTab: PopoverTab
    @Namespace private var sidebarNamespace
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    init(
        store: NousStore = .shared,
        spendStore: TokenSpendStore = .shared,
        onOpenSettings: @escaping () -> Void,
        onOpenLogin: @escaping (AgentID) -> Void,
        onQuit: @escaping () -> Void,
        onOpenTokenSpend: (() -> Void)? = nil,
        initialAgent: AgentID? = nil,
        initialTab: PopoverTab = .quota,
        offscreenSafeGlass: Bool = false
    ) {
        self.store = store
        self.spendStore = spendStore
        self.onOpenSettings = onOpenSettings
        self.onOpenLogin = onOpenLogin
        self.onQuit = onQuit
        self.onOpenTokenSpend = onOpenTokenSpend
        self.initialAgent = initialAgent
        self.initialTab = initialTab
        self.offscreenSafeGlass = offscreenSafeGlass
        self._selectedAgent = State(initialValue: initialAgent)
        self._activeTab = State(initialValue: initialTab)
    }

    private var activeAgent: AgentID? {
        if let sel = selectedAgent, store.pinnedAgents.contains(sel) {
            return sel
        }
        return store.pinnedAgents.first
    }

    var body: some View {
        let hasUpdateBanner = updater.state.hasUnreadUpdate

        VStack(spacing: 0) {
            if hasUpdateBanner {
                remoteUpdatePushBanner
                    .frame(height: 32)
                    .overlay(alignment: .bottom) { Divider().opacity(0.38).allowsHitTesting(false) }
            }

            if activeTab == .quota {
                // Main Two-Column Split: Left = Monitored Apps, Right = Live Liquid Gauge Dashboard
                HStack(spacing: 0) {
                    leftAppList
                        .frame(width: 168)
                        .background(Color.primary.opacity(0.024))

                    Divider().opacity(0.38)

                    rightModelDetail
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(height: hasUpdateBanner ? 270 : 302)
            } else {
                MenuBarTokenSpendView(
                    spendStore: spendStore,
                    isCompactHeight: hasUpdateBanner
                ) {
                    onOpenTokenSpend?()
                }
                .frame(height: hasUpdateBanner ? 270 : 302)
            }

            bottomActionBar
                .frame(height: MenuBarPopoverView.tabSize.height)
                .overlay(alignment: .top) { Divider().opacity(0.38).allowsHitTesting(false) }
        }
        .frame(width: MenuBarPanelPlacement.size.width, height: MenuBarPanelPlacement.size.height)
        .background {
            // The popover material blurs the desktop. Limit how much of its
            // contrast and colour can bleed into the text and chart above.
            let dark = colorScheme == .dark
            LinearGradient(colors: [
                Color(white: dark ? 0.18 : 0.995).opacity(reduceTransparency ? 1 : 0.72),
                Color(white: dark ? 0.14 : 0.97).opacity(reduceTransparency ? 1 : 0.57)
            ], startPoint: .top, endPoint: .bottom)
            .allowsHitTesting(false)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(.white.opacity(colorScheme == .dark ? 0.16 : 0.54), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .focusEffectDisabled()
        .onReceive(didClose) {
            if activeTab != initialTab { activeTab = initialTab }
        }
        .onAppear {
            if selectedAgent == nil {
                if let initID = initialAgent, store.pinnedAgents.contains(initID) {
                    selectedAgent = initID
                } else {
                    selectedAgent = store.pinnedAgents.first
                }
            }
        }
    }

    // MARK: - Remote Push Update Banner

    @ViewBuilder
    private var remoteUpdatePushBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            switch updater.state {
            case .available(let m):
                Text(m.title ?? "发现新版本 v\(m.version)")
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                popoverGlassCapsuleButton(prominent: true) {
                    Task { await updater.installUpdate(m) }
                } label: {
                    Text(L10n.tr("一键更新", lang: langStore.language))
                        .font(.system(size: 10.5, weight: .semibold))
                        .padding(.horizontal, 4)
                }

            case .downloading(let m, let progress):
                Text("正在下载 v\(m.version)… \(Int(round(progress * 100)))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                Spacer(minLength: 4)
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 90)

            case .installing(let m):
                Text("正在安装并重启至 v\(m.version)…")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                ProgressView()
                    .controlSize(.mini)

            case .failed(let msg, let retryable):
                Text(msg)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let m = retryable {
                    popoverGlassCapsuleButton(prominent: false) {
                        Task { await updater.installUpdate(m) }
                    } label: {
                        Text("重试")
                            .font(.system(size: 10.5, weight: .semibold))
                    }
                }

            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 12)
        .background(Color.accentColor.opacity(colorScheme == .dark ? 0.16 : 0.10))
        .background(Color.accentColor.opacity(0.08))
    }

    // MARK: - Left Column (Monitored Applications with Silky Sliding Selection Pill)

    private var leftAppList: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 3) {
                ForEach(store.pinnedAgents) { id in
                    let isSelected = (activeAgent == id)
                    let snap = store.snapshots[id]
                    let isEnabled = store.enabledAgents.contains(id)
                    let rowAccent = Color(nsColor: store.waterColor(for: id))

                    HStack(spacing: 7.5) {
                        ZStack(alignment: .bottomTrailing) {
                            if let icon = AppIconCache.icon(for: id) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 21, height: 21)
                                    .opacity(isEnabled ? 1.0 : 0.45)
                            } else {
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(rowAccent.opacity(0.25))
                                    .frame(width: 21, height: 21)
                            }

                            if isEnabled && snap?.isWorking == true {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 6, height: 6)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.85), lineWidth: 1.0))
                                    .offset(x: 1.5, y: 1.5)
                            }
                        }

                        Text(id.shortName)
                            .font(NousType.label(id.shortName, size: 12, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isEnabled ? .primary : .secondary)
                            .lineLimit(1)

                        Spacer(minLength: 2)

                        compactBadge(for: snap, isEnabled: isEnabled, isSelected: isSelected)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 8)
                    .frame(height: 33)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(Color.primary.opacity(0.09))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
                                )
                                .overlay(alignment: .leading) {
                                    Capsule()
                                        .fill(rowAccent)
                                        .frame(width: 3, height: 15)
                                        .padding(.leading, 3)
                                }
                                .matchedGeometryEffect(id: "selectedSidebarRow", in: sidebarNamespace)
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .onHover { hovering in
                        if hovering && selectedAgent != id {
                            withAnimation(GaugeMotion.selection(reduceMotion)) {
                                selectedAgent = id
                            }
                        }
                    }
                    .onTapGesture {
                        withAnimation(GaugeMotion.selection(reduceMotion)) {
                            selectedAgent = id
                        }
                    }
                }
            }
            .padding(8)
        }
    }

    @ViewBuilder
    private func compactBadge(for snap: QuotaSnapshot?, isEnabled: Bool, isSelected: Bool) -> some View {
        if !isEnabled {
            Text("暂停")
                .font(.system(size: 9.5, weight: .medium))
                .foregroundStyle(.tertiary)
        } else if let s = snap, let rem = s.remainingPercent {
            Text(s.formattedDockIconValue(showPercentageSign: store.showPercentageSign))
                .font(.system(size: 11, weight: isSelected ? .bold : .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(rem <= 15 ? Color.red : (rem <= 30 ? Color.orange : (isSelected ? .primary : .secondary)))
                .contentTransition(.numericText())
        } else if snap?.requiresWebLogin == true {
            Circle()
                .fill(Color.orange)
                .frame(width: 6, height: 6)
        } else {
            Text("—")
                .font(.system(size: 10.5))
                .foregroundStyle(.tertiary)
        }
    }

    // MARK: - Right Column (Selected App's Remaining Models & Quota Windows)

    private var rightModelDetail: some View {
        Group {
            if let agentID = activeAgent {
                let snap = store.snapshots[agentID]
                let waterNSColor = store.waterColor(for: agentID)
                let waterColor = Color(nsColor: waterNSColor)
                let planBadge = snap?.compactPlanBadge

                VStack(alignment: .leading, spacing: 10) {
                    // Keep the name and reading independent of the account and tier widths.
                    HStack(alignment: .center, spacing: 9) {
                        ZStack(alignment: .bottomTrailing) {
                            if let icon = AppIconCache.icon(for: agentID) {
                                Image(nsImage: icon)
                                    .resizable()
                                    .interpolation(.high)
                                    .frame(width: 28, height: 28)
                            } else {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(waterColor.opacity(0.22))
                                    .frame(width: 28, height: 28)
                            }

                            if snap?.isWorking == true {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 7.5, height: 7.5)
                                    .overlay(Circle().strokeBorder(Color.white.opacity(0.9), lineWidth: 1.2))
                                    .offset(x: 1.5, y: 1.5)
                            }
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(alignment: .firstTextBaseline, spacing: 5) {
                                Text(agentID.displayName)
                                    .font(NousType.label(agentID.displayName, size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.88)
                                    .help(agentID.displayName)
                                Spacer(minLength: 0)
                                if let s = snap, let hero = heroReadoutString(for: s) {
                                    Text(hero)
                                        .font(.system(size: s.isCreditsBased ? 12.5 : 15, weight: .bold, design: .rounded).monospacedDigit())
                                        .foregroundStyle(semanticColor(for: s.remainingPercent ?? 100, base: waterColor, textMode: true))
                                        .lineLimit(1)
                                        .fixedSize(horizontal: true, vertical: false)
                                        .contentTransition(.numericText())
                                }
                            }

                            Group {
                                let account = accountSubtitleLine(for: snap, badge: planBadge, fallback: agentID.themeColorName)
                                let attrs: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 10, weight: .medium)]
                                let limit: CGFloat = planBadge.map { max(80, 142 - ($0 as NSString).size(withAttributes: attrs).width) } ?? 165
                                let width = account.map { ($0 as NSString).size(withAttributes: attrs).width } ?? 0
                                let isLong = width > limit
                                let wraps = width > 165
                                let stackBadge = isLong && planBadge != nil
                                let layout = stackBadge
                                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
                                    : AnyLayout(HStackLayout(spacing: 5))
                                layout {
                                    if let account {
                                        PrivateAccountText(account)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .lineSpacing(0)
                                            .lineLimit(wraps ? 2 : 1)
                                            .minimumScaleFactor(0.92)
                                            .truncationMode(.middle)
                                            .frame(height: wraps ? CGFloat(26) : (stackBadge ? CGFloat(14) : nil), alignment: .topLeading)
                                    }
                                    if !stackBadge {
                                        Spacer(minLength: 0)
                                    }
                                    if let planBadge {
                                        planBadgeView(planBadge, agentID: agentID, email: snap?.accountEmail, accent: waterNSColor)
                                            .fixedSize(horizontal: true, vertical: false)
                                            .layoutPriority(1)
                                            .frame(height: stackBadge ? CGFloat(16) : nil)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .frame(height: stackBadge ? (wraps ? 44 : 32) : (wraps ? 26 : 16))
                            }
                        }

                        popoverGlassIconButton(helpText: "刷新 \(agentID.shortName)") {
                            Task { await store.refresh(agentID: agentID, forceWebProbe: true) }
                        } label: {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                    }

                    Divider().opacity(0.36)

                    // Models / Quota Windows Body
                    if let s = snap, s.remainingPercent != nil {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(alignment: .leading, spacing: 9) {
                                if agentID == .antigravity {
                                    antigravityPoolSelector(accent: waterColor)
                                }

                                let wins = s.windows.isEmpty
                                    ? [QuotaWindow(
                                        label: "\(agentID.shortName) 总额度",
                                        remainingPercent: s.remainingPercent ?? 0,
                                        resetsAt: s.resetsAt,
                                        resetText: s.resetText,
                                        isPrimary: true
                                    )]
                                    : s.windows

                                ForEach(Array(wins.enumerated()), id: \.offset) { idx, win in
                                    modelRow(win: win, snapshot: s, isFirst: idx == 0, accent: waterColor)
                                }

                                if store.burnRateForecastEnabled, let forecast = s.urgentBurnRateForecast() {
                                    HStack(spacing: 5) {
                                        Image(systemName: "flame.fill")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(forecast.isImminent ? Color.orange : Color.secondary)
                                        Text(forecast.formattedSummary)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(forecast.isImminent ? Color.orange : Color.secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background((forecast.isImminent ? Color.orange.opacity(0.10) : Color.primary.opacity(0.045)), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }

                                if let status = store.serviceStatuses[agentID], status.state.isIncident {
                                    HStack(spacing: 5) {
                                        Circle()
                                            .fill(status.state == .majorOutage ? Color.red : Color.orange)
                                            .frame(width: 6, height: 6)
                                        Text(status.summaryText)
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(status.state == .majorOutage ? Color.red : Color.orange)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                }

                                if let sub = s.subtitle, !sub.isEmpty {
                                    HStack(spacing: 5) {
                                        Image(systemName: "sparkles")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(waterColor.opacity(0.85))
                                        Text(AccountPrivacy.redacted(sub))
                                            .font(.system(size: 10, weight: .medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4.5)
                                    .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                    .padding(.top, 2)
                                }

                                multiAccountSpendShortcut(for: agentID, accent: waterColor)
                            }
                            .padding(.vertical, 2)
                            .animation(GaugeMotion.page(reduceMotion), value: agentID)
                        }
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 9) {
                                if !(agentID.authKind.acceptsAPIKey || agentID.authKind.requiresGatewayURL) {
                                    Spacer(minLength: 20)
                                }

                                Image(systemName: snap?.requiresWebLogin == true ? "person.crop.circle.badge.exclamationmark" : "waveform.path.ecg")
                                    .font(.system(size: 20, weight: .light))
                                    .foregroundStyle(.tertiary)

                                let probing = store.isFetchingFirstSnapshot(for: agentID) || store.refreshingAgents.contains(agentID)
                                Text(AccountPrivacy.redacted(QuotaSnapshot.unavailableCardText(for: snap, isProbing: probing)))
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 8)

                                if agentID.authKind.acceptsAPIKey || agentID.authKind.requiresGatewayURL {
                                    ProviderCredentialEditorView(agentID: agentID, store: store, compact: true)
                                        .padding(9)
                                        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                }

                                if let snap, agentID.supportsBrowserLoginSync, let url = agentID.webLoginURL {
                                    QuotaConnectionActions(
                                        url: url, needsLogin: snap.requiresWebLogin,
                                        onRefresh: { Task { await store.refresh(agentID: agentID, forceWebProbe: true, allowKeychainPrompt: true) } },
                                        onLogin: { onOpenLogin(agentID) },
                                        onEmbeddedLogin: agentID.usesWebKitSessionForQuota ? { store.openEmbeddedWebLogin(for: agentID) } : nil,
                                        onRestoreLocal: store.hasPreferredWebOverride(for: agentID) ? {
                                            store.restoreLocalAutoDetection(for: agentID)
                                        } : nil
                                    )
                                    .font(.system(size: 11, weight: .semibold))
                                } else if let appURL = agentID.installedAppURL, agentID == .grokbot || agentID == .antigravity {
                                    popoverGlassCapsuleButton(prominent: true) {
                                        NSWorkspace.shared.openApplication(at: appURL, configuration: NSWorkspace.OpenConfiguration())
                                    } label: {
                                        Text("打开 \(agentID.shortName) 登录")
                                            .font(.system(size: 11, weight: .semibold))
                                            .padding(.horizontal, 6)
                                    }
                                }

                                multiAccountSpendShortcut(for: agentID, accent: waterColor)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                        }
                    }
                }
                .padding(13)
            } else {
                Text("未选择监控应用")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func multiAccountSpendShortcut(for agentID: AgentID, accent: Color) -> some View {
        let _ = store.accountRegistryRevision
        let knownAccounts = TokenSpendAccountRegistry.shared.accounts(for: agentID)
        if knownAccounts.count > 1,
           let primaryClient = TokenSpendAccountRegistry.spendClients(for: agentID).first {
            Button {
                spendStore.focusClientAccounts(primaryClient)
                activeTab = .spend
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(accent.opacity(0.9))
                    Text("已识别 \(knownAccounts.count) 个账号 · 旧号保留累加")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("花费明细")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .fixedSize(horizontal: true, vertical: false)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 8, weight: .semibold))
                        .foregroundStyle(accent)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4.5)
                .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .padding(.top, 1)
        }
    }

    private func heroReadoutString(for snap: QuotaSnapshot) -> String? {
        if let bal = snap.balanceDisplay {
            return bal
        }
        if let c = snap.creditsRemaining {
            if let tot = snap.creditsTotal, tot > 0 {
                return "\(c)/\(tot)"
            }
            return "\(c)"
        }
        guard let rem = snap.remainingPercent else { return nil }
        let n = QuotaSnapshot.displayPercentInt(rem)
        return store.showPercentageSign ? "\(n)%" : "\(n)"
    }

    @ViewBuilder
    private func antigravityPoolSelector(accent: Color) -> some View {
        HStack(spacing: 0) {
            ForEach(AntigravityPoolFocus.allCases) { mode in
                let isSelected = (store.antigravityPoolFocus == mode)
                Button {
                    withAnimation(GaugeMotion.selection(reduceMotion)) {
                        store.antigravityPoolFocus = mode
                    }
                } label: {
                    Text(mode.shortTitle)
                        .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                        .frame(maxWidth: .infinity)
                        .frame(height: 20)
                        .background(
                            isSelected ? accent.opacity(0.18) : Color.clear,
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? accent.opacity(0.38) : Color.clear, lineWidth: 0.7)
                        )
                        .padding(.horizontal, 1.5)
                        .padding(.vertical, 2.5)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(mode.helpDescription)
            }
        }
        .background(Color.primary.opacity(0.055), in: Capsule())
    }

    @ViewBuilder
    private func planBadgeView(_ text: String, agentID: AgentID, email: String?, accent: NSColor) -> some View {
        if agentID.supportsPlanMultiplierBadge, let email, !email.isEmpty {
            InteractivePlanBadgeButton(
                text: text,
                accentColor: accent,
                choices: agentID.supportedMultiplierChoices,
                currentChoice: store.planMultiplier(for: agentID, email: email)
            ) { mult in
                store.setPlanMultiplier(mult, for: agentID, email: email)
            }
        } else {
            PlanTierBadgePill(text: text, accentColor: accent, size: .compact)
        }
    }

    private func accountSubtitleLine(for snap: QuotaSnapshot?, badge: String?, fallback: String) -> String? {
        guard let snap else { return fallback }
        // A compact plan like “AI Ultra · 20x” already represents “Google AI Ultra (20x)”.
        if let account = snap.accountEmail ?? snap.accountHandle, !account.isEmpty { return account }
        if badge == nil, let tier = snap.planTier, !tier.isEmpty { return tier }
        return snap.sourceDescription
    }

    private func semanticColor(for pct: Double, base: Color, textMode: Bool) -> Color {
        if pct <= 15 { return .red }
        if pct <= 30 { return .orange }
        return textMode ? .primary : base
    }

    private func modelRow(win: QuotaWindow, snapshot: QuotaSnapshot, isFirst: Bool, accent: Color) -> some View {
        let isFeatured = win.isPrimary || win.label.contains("周")
        let barTone = semanticColor(for: win.remainingPercent, base: accent, textMode: false)

        let valueStr: String
        if isFirst, let bal = snapshot.balanceDisplay {
            valueStr = bal
        } else if isFirst, snapshot.isCreditsBased, let c = snapshot.creditsRemaining {
            valueStr = "\(c) 积分"
        } else {
            let n = QuotaSnapshot.displayPercentInt(win.remainingPercent)
            valueStr = store.showPercentageSign ? "\(n)%" : "\(n)"
        }

        return VStack(alignment: .leading, spacing: 4.5) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(win.label)
                    .font(.system(size: 11.5, weight: isFeatured ? .semibold : .regular))
                    .foregroundStyle(isFeatured ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 6)

                Text(valueStr)
                    .font(.system(size: 11.5, weight: isFeatured ? .bold : .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(win.remainingPercent <= 15 ? Color.red : .primary)
                    .contentTransition(.numericText())

                let cd = win.formattedCountdown()
                if cd != "—" {
                    Text(cd)
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .frame(minWidth: 40, alignment: .trailing)
                }
            }

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.085))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [barTone.opacity(0.75), barTone],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(4.5, geo.size.width * CGFloat(max(0, min(100, win.remainingPercent)) / 100.0)))
                        .animation(GaugeMotion.value(reduceMotion), value: win.remainingPercent)
                }
            }
            .frame(height: isFeatured ? 5.5 : 4.5)
        }
    }

    // MARK: - Bottom Action Bar (Native macOS 26 Liquid Glass Buttons)

    private var bottomActionBar: some View {
        ZStack {
            HStack(spacing: 8) {
                popoverGlassCapsuleButton(prominent: false) {
                    store.isMasterEnabled.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(store.isMasterEnabled ? Color.green : Color.secondary.opacity(0.5))
                            .frame(width: 6.5, height: 6.5)
                        Text(L10n.tr(store.isMasterEnabled ? "运行中" : "已暂停", lang: langStore.language))
                            .font(.system(size: 11, weight: .medium))
                    }
                }

                if activeTab == .quota {
                    FooterAction(offscreenSafeGlass: offscreenSafeGlass, disabled: store.isRefreshing) {
                        Task { await store.refreshAll(forceWebProbe: true) }
                    } label: {
                        RefreshLabel(busy: store.isRefreshing)
                    }
                } else {
                    SpendRefreshPillButton(spendStore: spendStore, offscreenSafeGlass: offscreenSafeGlass)
                }

                Spacer(minLength: 4)

                FooterAction(offscreenSafeGlass: offscreenSafeGlass) {
                    onOpenSettings()
                } label: {
                    HStack(spacing: 3.5) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 10, weight: .medium))
                            if updater.state.hasUnreadUpdate {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 5, height: 5)
                                    .offset(x: 2.5, y: -2)
                            }
                        }
                        Text(L10n.tr("设置", lang: langStore.language))
                            .font(.system(size: 11, weight: .medium))
                    }
                }

                popoverGlassIconButton(helpText: L10n.tr("退出 Nous", lang: langStore.language)) {
                    onQuit()
                } label: {
                    Image(systemName: "power")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            tabSwitcher
        }
        .padding(.horizontal, 11)
    }

    private var tabSwitcher: some View {
        HStack(spacing: 0) {
            ForEach(PopoverTab.allCases, id: \.self) { tab in
                let selected = activeTab == tab
                Text(tab.localizedTitle)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .frame(width: 44, height: 25)
            }
        }
        .accessibilityHidden(true)
        .background {
            ZStack {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055))
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6))
                Capsule()
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.15 : 0.92))
                    .shadow(color: Color.black.opacity(0.09), radius: 1.5, y: 0.5)
                    .frame(width: 41, height: 21)
                    .offset(x: activeTab == .quota ? -21.5 : 21.5)
                    .animation(GaugeMotion.selection(reduceMotion), value: activeTab)
            }
            .frame(height: 25)
            .allowsHitTesting(false)
        }
        .frame(width: MenuBarPopoverView.tabSize.width, height: MenuBarPopoverView.tabSize.height)
        .overlay {
            if !offscreenSafeGlass {
                PressSegments(titles: PopoverTab.allCases.map(\.localizedTitle), selected: activeTab.localizedTitle) { index in
                    let tab = PopoverTab.allCases[index]
                    if activeTab != tab {
                        activeTab = tab
                    } else if tab == .spend {
                        spendStore.ensureLoaded()
                    }
                }
            }
        }
    }

    // MARK: - Native macOS 26 Liquid Glass Control Helpers

    @ViewBuilder
    private func popoverGlassCapsuleButton<Label: View>(
        prominent: Bool,
        disabled: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        if #available(macOS 26.0, *), !offscreenSafeGlass {
            if prominent {
                Button(action: action, label: label)
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(disabled)
            } else {
                Button(action: action, label: label)
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(disabled)
            }
        } else {
            Button(action: action) {
                label()
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(prominent ? Color.accentColor : Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.065), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(prominent ? 0.0 : 0.09), lineWidth: 0.5))
                    .foregroundStyle(prominent ? Color.white : Color.primary)
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .disabled(disabled)
        }
    }

    @ViewBuilder
    private func popoverGlassIconButton<Label: View>(
        helpText: String,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        if #available(macOS 26.0, *), !offscreenSafeGlass {
            Button(action: action, label: label)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .controlSize(.small)
                .help(helpText)
        } else {
            Button(action: action) {
                label()
                    .frame(width: 24, height: 24)
                    .background(Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.065), in: Circle())
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help(helpText)
        }
    }
}

/// Keep the small capsule and give refresh/settings the height of the bar.
/// Power and pause deliberately keep their original, smaller targets.
private struct FooterAction<Label: View>: View {
    let offscreenSafeGlass: Bool
    var disabled = false
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button(action: action) {
            Group {
                if #available(macOS 26.0, *), !offscreenSafeGlass {
                    label().padding(.horizontal, 9).frame(height: 22)
                        .glassEffect(.regular.interactive(), in: .capsule)
                } else {
                    label().padding(.horizontal, 9).frame(height: 24)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5))
                }
            }
            .frame(height: MenuBarPopoverView.tabSize.height)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .disabled(disabled)
    }
}

private struct RefreshLabel: View {
    let busy: Bool
    @ObservedObject private var langStore = AppLanguageStore.shared

    var body: some View {
        HStack(spacing: 3.5) {
            Group {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "arrow.clockwise").font(.system(size: 10, weight: .medium))
                }
            }
            .frame(width: 12, height: 12)
            Text(L10n.tr("刷新", lang: langStore.language)).font(.system(size: 11, weight: .medium))
        }
        .accessibilityLabel(L10n.tr(busy ? "正在刷新" : "刷新", lang: langStore.language))
    }
}

/// Isolate spend progress from the rest of the popover.
private struct SpendRefreshPillButton: View {
    @ObservedObject var spendStore: TokenSpendStore
    let offscreenSafeGlass: Bool

    var body: some View {
        FooterAction(offscreenSafeGlass: offscreenSafeGlass, disabled: spendStore.isScanning) {
            spendStore.rescan()
        } label: {
            RefreshLabel(busy: spendStore.isScanning)
        }
    }
}

/// Clickable anodized mineral badge that preserves 100% of `PlanTierBadgePill`'s dark gradient & metallic rim
/// (avoids macOS SwiftUI `Menu(.borderlessButton)` stripping custom backgrounds into invisible light text)
/// and pops a native AppKit `NSMenu` directly underneath without dismissing the Menu Bar popover.
private struct InteractivePlanBadgeButton: View {
    let text: String
    let accentColor: NSColor
    let choices: [PlanMultiplierChoice]
    let currentChoice: PlanMultiplierChoice
    let onSelect: (PlanMultiplierChoice) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false
    @State private var anchorView: NSView?

    var body: some View {
        let hovering = isHovering && isEnabled
        Button {
            popNativeMenu()
        } label: {
            PlanTierBadgePill(text: text, accentColor: accentColor, size: .compact)
                .contentShape(Rectangle().inset(by: -2))
                .brightness(hovering ? 0.05 : 0)
                .scaleEffect(hovering && !reduceMotion ? 1.02 : 1.0)
                .animation(GaugeMotion.hover(reduceMotion), value: hovering)
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { isHovering = $0 }
        .background(BadgeMenuAnchorView { view in
            if anchorView !== view {
                anchorView = view
            }
        })
        .help("点击切换当前账号套餐倍率（按应用 + 账号独立记忆）")
    }

    private func popNativeMenu() {
        guard let anchorView else { return }
        final class MenuActionProxy: NSObject {
            let choices: [PlanMultiplierChoice]
            let onSelect: (PlanMultiplierChoice) -> Void
            init(choices: [PlanMultiplierChoice], onSelect: @escaping (PlanMultiplierChoice) -> Void) {
                self.choices = choices
                self.onSelect = onSelect
            }
            @objc func pick(_ sender: NSMenuItem) {
                guard sender.tag >= 0, sender.tag < choices.count else { return }
                onSelect(choices[sender.tag])
            }
        }
        let proxy = MenuActionProxy(choices: choices, onSelect: onSelect)
        let menu = NSMenu(title: "套餐倍率")
        for (idx, choice) in choices.enumerated() {
            let title = (choice == .auto) ? "自动识别" : "\(choice.shortTitle) 倍档位"
            let item = NSMenuItem(title: title, action: #selector(MenuActionProxy.pick(_:)), keyEquivalent: "")
            item.target = proxy
            item.tag = idx
            item.state = (choice == currentChoice) ? .on : .off
            menu.addItem(item)
        }
        _ = withExtendedLifetime(proxy) {
            menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchorView.bounds.height + 4), in: anchorView)
        }
    }
}

private final class FlippedBadgeAnchorNSView: NSView {
    override var isFlipped: Bool { true }
}

private struct BadgeMenuAnchorView: NSViewRepresentable {
    let onResolve: (NSView) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = FlippedBadgeAnchorNSView(frame: .zero)
        DispatchQueue.main.async { onResolve(v) }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        DispatchQueue.main.async { onResolve(nsView) }
    }
}
