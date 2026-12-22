import NousCore
import AppKit
import SwiftUI

// MARK: - Monitored Applications Table & Compact Overview List

private enum UsageColumns {
    static let rowHeight: CGFloat = 52
    static let headerHeight: CGFloat = 29
    static let leadingPad: CGFloat = 14
    static let trailingPad: CGFloat = 12
    static let iconSize: CGFloat = 28
    static let iconSpacing: CGFloat = 9
    static let dividerLeading: CGFloat = leadingPad + iconSize + iconSpacing
    static let zone1TrailingGap: CGFloat = 6
    static let quotaWidth: CGFloat = 138
    static let resetWidth: CGFloat = 82
    static let statusSpanWidth: CGFloat = quotaWidth + resetWidth
    static let colorWidth: CGFloat = 46
    static let switchWidth: CGFloat = 50

    // Only catalog names are cached. Measure before the first row is drawn so
    // scrolling a longer name into view never moves the other badges.
    @MainActor private static var nameWidths: [String: CGFloat] = [:]

    @MainActor static func nameFont(_ name: String) -> NSFont {
        NousType.labelFont(name, size: 13.5, weight: .semibold)
    }

    @MainActor static func nameWidth(_ name: String) -> CGFloat {
        if let width = nameWidths[name] { return width }
        let width = ceil((name as NSString).size(withAttributes: [.font: nameFont(name)]).width) + 1
        nameWidths[name] = width
        return width
    }
}

struct SettingsUsageList: View {
    @ObservedObject var store: NousStore
    let ids: [AgentID]
    let select: (AgentID) -> Void

    init(
        store: NousStore,
        ids: [AgentID],
        select: @escaping (AgentID) -> Void
    ) {
        self.store = store
        self.ids = ids
        self.select = select
    }

    var body: some View {
        let nameWidth = ids.lazy.map { UsageColumns.nameWidth($0.shortName) }.max() ?? 0
        LazyVStack(spacing: 0) {
            if !ids.isEmpty {
                headerRow
                Divider()
                    .opacity(0.38)
                    .padding(.leading, UsageColumns.leadingPad)
                    .padding(.trailing, UsageColumns.trailingPad)
            }

            ForEach(ids) { id in
                SettingsUsageRow(store: store, id: id, nameWidth: nameWidth) {
                    select(id)
                }
                .overlay(alignment: .top) {
                    if id != ids.first {
                        Divider()
                            .opacity(0.40)
                            .padding(.leading, UsageColumns.dividerLeading)
                            .padding(.trailing, UsageColumns.trailingPad)
                    }
                }
            }
        }
        .settingsPlate()
    }

    private var headerRow: some View {
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("监控应用")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("余量")
                    .frame(width: UsageColumns.quotaWidth, alignment: .leading)
                Text("重置")
                    .frame(width: UsageColumns.resetWidth, alignment: .center)
            }
            .padding(.leading, UsageColumns.leadingPad)
            .padding(.trailing, UsageColumns.zone1TrailingGap)

            Text("水色")
                .frame(width: UsageColumns.colorWidth, alignment: .center)

            Text("监控")
                .frame(width: UsageColumns.switchWidth, alignment: .center)
                .padding(.trailing, UsageColumns.trailingPad)
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(Color.secondary.opacity(0.86))
        .frame(height: UsageColumns.headerHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
    }
}

struct SettingsPlan: View {
    let id: AgentID
    let text: String
    var customAccent: NSColor? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(id: AgentID, text: String, customAccent: NSColor? = nil) {
        self.id = id
        self.text = text
        self.customAccent = customAccent
    }

    var body: some View {
        let resolvedAccent = customAccent ?? id.defaultAccentColor
        PlanTierBadgePill(
            text: text,
            accentColor: resolvedAccent,
            size: .compact
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
        .animation(reduceMotion ? nil : GaugeMotion.value(reduceMotion), value: resolvedAccent)
    }
}

struct SettingsSwatchPressStyle: ButtonStyle {
    let reduceMotion: Bool
    @Environment(\.isEnabled) private var isEnabled

    init(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        configuration.label
            .scaleEffect(pressed && !reduceMotion ? 0.94 : 1.0)
            .opacity(pressed ? 0.86 : 1.0)
            .animation(reduceMotion ? nil : GaugeMotion.press(reduceMotion), value: pressed)
    }
}

private struct SettingsUsageRow: View {
    @ObservedObject var store: NousStore
    let id: AgentID
    let nameWidth: CGFloat
    let open: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var detailHovered = false
    @State private var colorHovered = false
    @State private var showColor = false

    init(store: NousStore, id: AgentID, nameWidth: CGFloat, open: @escaping () -> Void) {
        self.store = store
        self.id = id
        self.nameWidth = nameWidth
        self.open = open
    }

    private var enabled: Bool { store.enabledAgents.contains(id) }
    private var snap: QuotaSnapshot? { store.snapshots[id] }
    private var water: NSColor { store.waterColor(for: id) }
    private var height: CGFloat { UsageColumns.rowHeight }
    private var isWorking: Bool { enabled && store.isMasterEnabled && snap?.isWorking == true }

    var body: some View {
        HStack(spacing: 0) {
            // Zone 1: Navigate to App Detail (Strictly isolated from Color Ring & Switch)
            Button(action: open) {
                HStack(spacing: 0) {
                    HStack(spacing: UsageColumns.iconSpacing) {
                        ZStack(alignment: .bottomTrailing) {
                            SettingsIcon(id: id, size: UsageColumns.iconSize)
                            if isWorking {
                                Circle()
                                    .fill(Color.green)
                                    .frame(width: 7, height: 7)
                                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.2))
                                    .offset(x: 1.5, y: 1.5)
                                    .transition(.scale.combined(with: .opacity))
                            }
                        }
                        .animation(GaugeMotion.value(reduceMotion), value: isWorking)

                        let name = id.shortName
                        let title = Text(name)
                            .font(Font(UsageColumns.nameFont(name) as CTFont))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if let tier = snap?.compactPlanBadge {
                            let badge = SettingsPlan(id: id, text: tier, customAccent: water)
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 9) {
                                    title.frame(width: nameWidth, alignment: .leading)
                                    badge
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    title
                                    badge
                                }
                            }
                        } else {
                            title
                        }
                    }
                    .padding(.trailing, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)

                    readingColumns
                }
                .padding(.leading, UsageColumns.leadingPad)
                .padding(.trailing, UsageColumns.zone1TrailingGap)
                .frame(height: height)
                .contentShape(Rectangle())
                .opacity(enabled ? 1.0 : 0.54)
                .animation(GaugeMotion.selection(reduceMotion), value: enabled)
            }
            .buttonStyle(SettingsRowPressFeedbackStyle(reduceMotion: reduceMotion))
            .focusEffectDisabled()
            .onHover { detailHovered = $0 }
            .help("查看 \(id.shortName) 额度、水色、账户与连接")
            .accessibilityLabel("\(id.shortName) 详情")

            // Zone 2: Independent Water Color Trigger
            Button {
                showColor.toggle()
            } label: {
                ColorWheelSwatchDot(
                    accent: Color(nsColor: water),
                    isHovered: colorHovered,
                    isActive: showColor
                )
                .frame(width: UsageColumns.colorWidth, height: height, alignment: .center)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsSwatchPressStyle(reduceMotion: reduceMotion))
            .focusEffectDisabled()
            .onHover { colorHovered = $0 }
            .accessibilityLabel("调整 \(id.shortName) 水色")
            .accessibilityValue(store.customWaterColors[id].map { "自定义 \($0.uppercased())" } ?? "品牌默认 \(id.themeColorName)")
            .help("点击选择水色 · \(store.customWaterColors[id]?.uppercased() ?? id.themeColorName)")
            .popover(isPresented: $showColor, arrowEdge: .bottom) {
                AgentColorPopover(
                    agentID: id,
                    waterColor: water,
                    isCustomColor: store.customWaterColors[id] != nil,
                    numberColorMode: store.numberColorMode
                ) {
                    store.setCustomWaterColor($0, for: id)
                }
                .focusEffectDisabled()
            }

            // Zone 3: Independent Monitoring Switch
            monitorSwitch(store, id)
                .frame(width: UsageColumns.switchWidth, height: height, alignment: .center)
                .padding(.trailing, UsageColumns.trailingPad)
                .contentShape(Rectangle())
        }
        .settingsInteractiveRow()
    }

    @ViewBuilder
    private var readingColumns: some View {
        if enabled, let snap, snap.hasLiveReading {
            let cardValue = snap.formattedCardValue(showPercentageSign: store.showPercentageSign)
            let showMeter = snap.remainingPercent != nil && snap.balanceDisplay == nil
            HStack(spacing: 7) {
                Text(cardValue)
                    .font(.system(size: snap.creditsRemaining == nil ? 13 : 11.5, weight: .semibold))
                    .foregroundStyle((snap.remainingPercent ?? 100) <= 15 ? Color.red : .primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .contentTransition(reduceMotion ? .identity : .numericText())
                    .animation(GaugeMotion.value(reduceMotion), value: cardValue)
                    .frame(minWidth: showMeter ? 38 : 0, alignment: .leading)
                    .layoutPriority(2)

                if let pct = snap.remainingPercent, snap.balanceDisplay == nil {
                    BraunTickMeter(percent: pct, tint: meterColor(pct, water))
                }
            }
            .frame(width: UsageColumns.quotaWidth, alignment: .leading)

            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                Text(snap.formattedCountdown(now: ctx.date))
                    .font(.system(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.76)
            }
            .frame(width: UsageColumns.resetWidth, alignment: .center)
        } else {
            let probing = store.isFetchingFirstSnapshot(for: id) || store.refreshingAgents.contains(id)
            let message = QuotaSnapshot.unavailableCardText(for: snap, isProbing: probing)
            HStack(spacing: 6) {
                Text(enabled ? AccountPrivacy.redacted(message) : "已暂停")
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if enabled {
                    HStack(spacing: 2.5) {
                        Text(id.authKind.acceptsAPIKey || id.authKind.requiresGatewayURL ? "配置" : "详情")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .offset(x: detailHovered && !reduceMotion ? 1.0 : 0.0)
                            .animation(GaugeMotion.hover(reduceMotion), value: detailHovered)
                    }
                    .fixedSize()
                    .foregroundStyle(Color.accentColor)
                }
            }
            .foregroundStyle(.secondary)
            .font(.system(size: 11.5))
            .frame(width: UsageColumns.statusSpanWidth, alignment: .leading)
        }
    }
}

@MainActor
private func monitorSwitch(_ store: NousStore, _ id: AgentID) -> some View {
    SettingsSwitch("监控 \(id.shortName)", Binding(
        get: { store.enabledAgents.contains(id) },
        set: { store.toggleAgent(id, enabled: $0) }
    ))
}

private func meterColor(_ percent: Double, _ water: NSColor) -> Color {
    percent <= 15 ? .red : percent <= 30 ? .orange : Color(nsColor: water)
}

// MARK: - Single / Batch Async Metal Dock Icon Preview (Zero Sync Disk Scan in body)

struct SettingsDockPreview: View {
    @ObservedObject var store: NousStore
    let ids: [AgentID]
    let large: Bool
    @ObservedObject private var codexIcons = CodexDockIcons.shared
    @State private var rendered: [AgentID: CGImage] = [:]

    private struct Input: Equatable {
        let ids: [AgentID]
        let readings: [QuotaSnapshot?]
        let enabledFlags: [Bool]
        let colors: [String?]
        let showBadge: Bool
        let percent: Bool
        let style: DockBadgeStyle
        let tone: NumberColorMode
        let scale: Double
        let opacity: Double
        let revision: UInt64
    }

    var body: some View {
        let input = Input(
            ids: ids,
            readings: ids.map { store.snapshots[$0] },
            enabledFlags: ids.map { store.enabledAgents.contains($0) },
            colors: ids.map { store.customWaterColors[$0] },
            showBadge: store.showDockBadge,
            percent: store.showPercentageSign,
            style: store.badgeStyle,
            tone: store.numberColorMode,
            scale: store.badgeScale,
            opacity: store.badgeOpacity,
            revision: codexIcons.revision
        )
        let side: CGFloat = large ? 62 : 54

        HStack(spacing: 12) {
            if ids.isEmpty {
                Text("尚未选择监控应用")
                    .foregroundStyle(.secondary)
                    .padding(10)
            }
            ForEach(ids) { id in
                if let cg = rendered[id] {
                    Image(decorative: cg, scale: 2)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: side, height: side)
                } else {
                    SettingsIcon(id: id, size: side)
                }
            }
        }
        .frame(width: large ? nil : side, height: large ? nil : side)
        .frame(maxWidth: large ? .infinity : nil, minHeight: large ? 124 : side)
        .task(id: input) {
            let candidateIndices = input.ids.indices.filter { i in
                input.enabledFlags[i] && input.readings[i]?.remainingPercent != nil
            }
            guard !candidateIndices.isEmpty else {
                if !rendered.isEmpty { rendered = [:] }
                return
            }
            let candidateIDs = candidateIndices.map { input.ids[$0] }
            let urlMap = await Task.detached(priority: .userInitiated) {
                var map: [AgentID: URL] = [:]
                for id in candidateIDs {
                    if let url = id.installedAppURL {
                        map[id] = url
                    }
                }
                return map
            }.value
            guard !Task.isCancelled else { return }

            let items: [NativeIconRenderer.PreviewBatchItem] = candidateIndices.compactMap { i -> NativeIconRenderer.PreviewBatchItem? in
                let id = input.ids[i]
                guard let appURL = urlMap[id],
                      let snap = input.readings[i],
                      snap.remainingPercent != nil else {
                    return nil
                }
                let params = IconRenderParams(
                    waveTime: 1.55,
                    bubbleTime: 2.25,
                    hoverAlpha: 1,
                    tilt: 0.03,
                    ripple: 0.06,
                    animate: true,
                    showDockBadge: input.showBadge,
                    showPercentageSign: input.percent,
                    waterTintHex: input.colors[i],
                    numberColorMode: input.tone,
                    badgeStyle: input.style,
                    badgeScale: input.scale,
                    badgeOpacity: input.opacity
                )
                return NativeIconRenderer.PreviewBatchItem(agentID: id, appURL: appURL, snapshot: snap, params: params)
            }
            guard !items.isEmpty else {
                if !rendered.isEmpty { rendered = [:] }
                return
            }

            let images = await NativeIconRenderer.shared.renderPreviewBatchAsync(items)
            guard !Task.isCancelled else { return }
            rendered = images
        }
    }
}

// MARK: - Per-Application Detail Inspector

struct SettingsApplicationDetail: View {
    @ObservedObject var store: NousStore
    let id: AgentID
    let onBack: () -> Void
    let openSpend: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showAccount = false
    @State private var showColor = false

    private var snap: QuotaSnapshot? { store.snapshots[id] }
    private var enabled: Bool { store.enabledAgents.contains(id) }
    private var water: NSColor { store.waterColor(for: id) }
    private var probing: Bool { store.isFetchingFirstSnapshot(for: id) || store.refreshingAgents.contains(id) }

    private func refresh() {
        Task { await store.refresh(agentID: id, forceWebProbe: true, allowKeychainPrompt: true) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Button(action: onBack) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 11, weight: .semibold))
                        Text("概览")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(SettingsSubtlePillButtonStyle())
                .accessibilityLabel("返回概览")
                Spacer()
            }
            .padding(.top, 14)

            header

            if id == .antigravity {
                GeometryReader { geo in
                    SmoothCapsuleSegment(
                        options: AntigravityPoolFocus.allCases.map {
                            .init(title: $0 == .anthropicOnly ? "Claude / GPT" : $0.shortTitle, value: $0)
                        },
                        selection: $store.antigravityPoolFocus,
                        width: geo.size.width,
                        height: 32,
                        accessibilityTitle: "主额度来源"
                    )
                    .help(store.antigravityPoolFocus.helpDescription)
                }
                .frame(height: 32)
                .padding(.bottom, 12)
            }

            if !enabled {
                HStack(spacing: 12) {
                    Text("此应用已暂停监控")
                        .font(.system(size: 13.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("恢复监控") {
                        store.toggleAgent(id, enabled: true)
                    }
                    .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 16)
                .settingsPlate()
            } else if let snap, snap.hasLiveReading {
                quota(snap)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 14) {
                        Text(AccountPrivacy.redacted(QuotaSnapshot.unavailableCardText(for: snap, isProbing: probing)))
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button("配置连接") {
                            showAccount = true
                        }
                        .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))
                    }

                    if id.supportsBrowserLoginSync, let url = id.webLoginURL {
                        Divider().opacity(0.42)
                        HStack {
                            Text("支持同步默认浏览器登录态或内置窗口登录")
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            QuotaConnectionActions(
                                url: url,
                                needsLogin: snap?.requiresWebLogin ?? true,
                                onRefresh: refresh,
                                onLogin: { store.openWebLogin(for: id) },
                                onEmbeddedLogin: id.usesWebKitSessionForQuota ? { store.openEmbeddedWebLogin(for: id) } : nil,
                                onRestoreLocal: store.hasPreferredWebOverride(for: id) ? {
                                    store.restoreLocalAutoDetection(for: id)
                                } : nil
                            )
                            .font(.system(size: 11.5, weight: .medium))
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 15)
                .settingsPlate()
            }

            waterSection

            accountsSection
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            SettingsIcon(id: id, size: 54)
                .overlay(alignment: .bottomTrailing) {
                    if enabled && store.isMasterEnabled && snap?.isWorking == true {
                        Circle()
                            .fill(.green)
                            .frame(width: 11, height: 11)
                            .overlay(Circle().strokeBorder(.background, lineWidth: 2))
                    }
                }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(id.shortName)
                        .font(NousType.label(id.shortName, size: 20, weight: .semibold))
                        .lineLimit(1)
                    if let badge = snap?.compactPlanBadge {
                        SettingsPlan(id: id, text: badge, customAccent: water)
                    }
                }
                PrivateAccountText(snap?.formattedIdentityLine ?? snap?.sourceDescription ?? id.displayName)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            if enabled, let snap, snap.hasLiveReading {
                Text(snap.formattedCardValue(showPercentageSign: store.showPercentageSign))
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle((snap.remainingPercent ?? 100) <= 15 ? Color.red : .primary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
            }

            Button(action: refresh) {
                SettingsRefreshIcon(isRefreshing: probing, size: 12.5)
            }
            .buttonStyle(SettingsIconButtonStyle(diameter: 30))
            .disabled(probing)
            .accessibilityLabel("刷新 \(id.shortName) 额度")
            .help("刷新 \(id.shortName) 额度")

            monitorSwitch(store, id)
        }
        .padding(.vertical, 12)
    }

    private func quota(_ value: QuotaSnapshot) -> some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            VStack(alignment: .leading, spacing: 11) {
                if value.windows.isEmpty {
                    let label = value.balanceDisplay != nil ? "可用余额" : (value.creditsRemaining != nil ? "剩余积分" : "剩余额度")
                    quotaRow(
                        value.primaryLabel ?? label,
                        percent: value.remainingPercent,
                        reading: value.formattedCardValue(showPercentageSign: store.showPercentageSign),
                        reset: value.formattedCountdown(now: context.date)
                    )
                }
                ForEach(Array(value.windows.enumerated()), id: \.offset) { index, win in
                    let amount = index == 0 && value.isCreditsBased
                        ? value.formattedCardValue(showPercentageSign: store.showPercentageSign)
                        : "\(QuotaSnapshot.displayPercentInt(win.remainingPercent))\(store.showPercentageSign ? "%" : "")"
                    quotaRow(
                        win.label,
                        percent: win.remainingPercent,
                        reading: amount,
                        reset: win.formattedCountdown(now: context.date)
                    )
                }
                if let subtitle = value.subtitle, !subtitle.isEmpty {
                    VStack(spacing: 8) {
                        Divider().opacity(0.45)
                        Label(AccountPrivacy.redacted(subtitle), systemImage: "sparkles")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
                if store.burnRateForecastEnabled, let forecast = value.urgentBurnRateForecast() {
                    Label(forecast.formattedSummary, systemImage: "flame")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(forecast.isImminent ? Color.orange : .secondary)
                }
                if let status = store.serviceStatuses[id], status.state.isIncident {
                    ServiceStatusBadgeRow(report: status)
                }
                if let error = value.errorMessage, !error.isEmpty {
                    Text(AccountPrivacy.redacted(error))
                        .font(.system(size: 12))
                        .foregroundStyle(.orange)
                }
            }
            .padding(.horizontal, 19)
            .padding(.vertical, 14)
            .settingsPlate()
        }
    }

    private func quotaRow(_ label: String, percent: Double?, reading: String, reset: String) -> some View {
        VStack(spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(label)
                    .lineLimit(1)
                    .help(label)
                Spacer()
                Text(reading)
                    .fontWeight(.semibold)
                    .foregroundStyle((percent ?? 100) <= 15 ? Color.red : .primary)
                    .monospacedDigit()
                Text(reset)
                    .foregroundStyle(.secondary)
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .frame(minWidth: 60, alignment: .trailing)
            }
            .font(.system(size: 13, weight: .medium))

            if let percent {
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.primary.opacity(0.085))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(meterColor(percent, water))
                                .frame(width: max(4, geo.size.width * CGFloat(max(0, min(100, percent))) / 100.0))
                        }
                }
                .frame(height: 6)
            }
        }
    }

    private var waterSection: some View {
        let customHex = store.customWaterColors[id]
        let isDefaultSelected = customHex == nil
            || customHex?.caseInsensitiveCompare(id.defaultAccentHex) == .orderedSame

        return VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader("Dock 水色", topPadding: 16) {
                Button("恢复默认") {
                    store.setCustomWaterColor(nil, for: id)
                }
                .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
                .disabled(customHex == nil)
            }

            HStack(spacing: 20) {
                SettingsDockPreview(store: store, ids: [id], large: false)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(alignment: .center, spacing: 10) {
                        WaterSwatchButton(
                            hex: id.defaultAccentHex,
                            fallbackColor: id.defaultAccentColor,
                            label: "品牌默认 · \(id.themeColorName)",
                            isSelected: isDefaultSelected,
                            reduceMotion: reduceMotion
                        ) {
                            store.setCustomWaterColor(nil, for: id)
                        }

                        ForEach(MineralColorPreset.curated.filter { $0.hex.caseInsensitiveCompare(id.defaultAccentHex) != .orderedSame }) { option in
                            WaterSwatchButton(
                                hex: option.hex,
                                fallbackColor: option.nsColor,
                                label: option.name,
                                isSelected: !isDefaultSelected
                                    && customHex?.caseInsensitiveCompare(option.hex) == .orderedSame,
                                reduceMotion: reduceMotion
                            ) {
                                store.setCustomWaterColor(option.hex, for: id)
                            }
                        }

                        Button {
                            showColor.toggle()
                        } label: {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .buttonStyle(SettingsIconButtonStyle(diameter: 26))
                        .frame(width: 28, height: 28, alignment: .center)
                        .accessibilityLabel("自定义水色")
                        .help("打开调色板自定义水色")
                        .popover(isPresented: $showColor, arrowEdge: .top) {
                            AgentColorPopover(
                                agentID: id,
                                waterColor: water,
                                isCustomColor: customHex != nil,
                                numberColorMode: store.numberColorMode
                            ) {
                                store.setCustomWaterColor($0, for: id)
                            }
                            .focusEffectDisabled()
                        }
                    }

                    Text(customHex.map { "自定义 · \($0.uppercased())" } ?? "品牌默认 · \(id.themeColorName)")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.leading, 2)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 19)
            .padding(.vertical, 13)
            .settingsPlate()
        }
    }

    private var accountsSection: some View {
        let _ = store.accountRegistryRevision
        let count = TokenSpendAccountRegistry.shared.accounts(for: id).count
        let spendClient = TokenSpendAccountRegistry.spendClients(for: id).first
        let accountText: String = {
            let trimmed = (snap?.displayAccountStatus ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? "未连接" : trimmed
        }()

        return VStack(alignment: .leading, spacing: 0) {
            SettingsSectionHeader("账户与数据", topPadding: 16)

            VStack(spacing: 0) {
                SettingsAccountDiagnosticsRow(
                    accountText: accountText,
                    accountCount: count,
                    action: { showAccount.toggle() }
                )
                .popover(isPresented: $showAccount, arrowEdge: .top) {
                    ScrollView {
                        AgentDetailPopover(
                            store: store,
                            agentID: id,
                            snapshot: snap,
                            accent: Color(nsColor: water),
                            waterColor: water,
                            onRefresh: refresh,
                            onLogin: { store.openWebLogin(for: id) }
                        )
                    }
                    .frame(width: 348)
                    .frame(maxHeight: 430)
                    .fixedSize(horizontal: false, vertical: true)
                    .focusEffectDisabled()
                }

                if let client = spendClient {
                    Divider().opacity(0.45).padding(.leading, 17)
                    SettingsJumpRule("本地 Token 花费明细", action: {
                        TokenSpendStore.shared.focusClientAccounts(client)
                        openSpend()
                    }) {
                        HStack(spacing: 4) {
                            Text("打开报表")
                                .font(.system(size: 12.5, weight: .medium))
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                        .foregroundStyle(Color.accentColor)
                    }
                }
            }
            .settingsPlate()
        }
    }
}

private struct SettingsAccountDiagnosticsRow: View {
    let accountText: String
    let accountCount: Int
    let action: () -> Void

    @Environment(\.settingsScrolling) private var scrolling
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var showUnderline: Bool {
        isEnabled && isHovered && !scrolling
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text("账户、凭据与连接诊断")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.primary)

                Spacer(minLength: 8)

                HStack(spacing: 6) {
                    HStack(spacing: 0) {
                        PrivateAccountText(accountText)
                            .font(.system(size: 12))
                            .foregroundStyle(showUnderline ? Color.primary.opacity(0.86) : Color.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .overlay(alignment: .bottom) {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.48))
                                    .frame(height: 0.85)
                                    .offset(y: 1.5)
                                    .opacity(showUnderline ? 1.0 : 0.0)
                            }

                        if accountCount > 1 {
                            Text(" · 已识别 \(accountCount) 个账户")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .layoutPriority(1)
                        }
                    }
                    .frame(maxWidth: 250, alignment: .trailing)

                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
            .contentShape(Rectangle())
            .animation(GaugeMotion.hover(reduceMotion), value: showUnderline)
        }
        .buttonStyle(SettingsRowPressFeedbackStyle(reduceMotion: reduceMotion))
        .opacity(isEnabled ? 1.0 : 0.48)
        .onHover { isHovered = $0 }
    }
}

private struct SwatchCheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let w = rect.width
        let h = rect.height
        path.move(to: CGPoint(x: rect.minX + 0.12 * w, y: rect.minY + 0.46 * h))
        path.addLine(to: CGPoint(x: rect.minX + 0.39 * w, y: rect.minY + 0.73 * h))
        path.addLine(to: CGPoint(x: rect.minX + 0.88 * w, y: rect.minY + 0.24 * h))
        return path
    }
}

struct WaterSwatchButton: View {
    let hex: String
    let fallbackColor: NSColor
    let label: String
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var scheme
    @State private var isHovered = false

    private var resolvedNSColor: NSColor {
        NSColor.fromHex(hex) ?? fallbackColor
    }

    private var luminance: CGFloat {
        Self.relativeLuminance(of: resolvedNSColor)
    }

    private var useDarkInk: Bool {
        luminance > 0.52
    }

    private var ringColor: Color {
        if scheme == .light && luminance > 0.78 {
            return Color.primary.opacity(0.42)
        }
        if scheme == .dark && luminance < 0.04 {
            return Color.white.opacity(0.52)
        }
        return Color(nsColor: resolvedNSColor).opacity(scheme == .dark ? 0.95 : 0.88)
    }

    var body: some View {
        let color = Color(nsColor: resolvedNSColor)
        Button(action: action) {
            ZStack {
                if isSelected {
                    Circle()
                        .strokeBorder(ringColor, lineWidth: 1.5)
                        .frame(width: 28, height: 28)
                        .transition(.opacity)
                } else if isHovered {
                    Circle()
                        .strokeBorder(
                            Color.primary.opacity(scheme == .dark ? 0.22 : 0.14),
                            lineWidth: 1.0
                        )
                        .frame(width: 28, height: 28)
                        .transition(.opacity)
                }

                Circle()
                    .fill(color)
                    .frame(width: 22, height: 22)
                    .overlay {
                        Circle()
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.16),
                                        Color.clear,
                                        Color.black.opacity(0.12)
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                            )
                        Circle()
                            .strokeBorder(
                                Color.primary.opacity(scheme == .dark ? 0.24 : 0.14),
                                lineWidth: 0.5
                            )
                        Circle()
                            .strokeBorder(
                                Color.white.opacity(scheme == .dark ? 0.22 : 0.34),
                                lineWidth: 0.5
                            )
                            .padding(0.5)
                    }

                if isSelected {
                    ZStack {
                        SwatchCheckmarkShape()
                            .stroke(
                                useDarkInk ? Color.white.opacity(0.34) : Color.black.opacity(0.26),
                                style: StrokeStyle(lineWidth: 2.75, lineCap: .round, lineJoin: .round)
                            )
                        SwatchCheckmarkShape()
                            .stroke(
                                useDarkInk ? Color.black.opacity(0.84) : Color.white,
                                style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                            )
                    }
                    .frame(width: 9, height: 9)
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.78).combined(with: .opacity))
                }
            }
            .scaleEffect(isHovered && !reduceMotion ? 1.05 : 1.0)
            .animation(reduceMotion ? nil : GaugeMotion.hover(reduceMotion), value: isHovered)
            .animation(reduceMotion ? nil : GaugeMotion.selection(reduceMotion), value: isSelected)
            .frame(width: 28, height: 28, alignment: .center)
            .contentShape(Circle())
        }
        .buttonStyle(SettingsSwatchPressStyle(reduceMotion: reduceMotion))
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private static func relativeLuminance(of color: NSColor) -> CGFloat {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0.2 }
        func linearize(_ component: CGFloat) -> CGFloat {
            component <= 0.04045
                ? component / 12.92
                : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(rgb.redComponent)
            + 0.7152 * linearize(rgb.greenComponent)
            + 0.0722 * linearize(rgb.blueComponent)
    }
}
