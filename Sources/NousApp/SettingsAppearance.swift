import NousCore
import AppKit
import SwiftUI

// MARK: - Testable Preview Visibility Gate

enum DockPreviewBadgeVisibility {
    /// When `showDockBadge` is off, toggling it off shows the unbadged state immediately;
    /// clicking a style or fine-tuning control enters trial-preview mode without enabling `showDockBadge`.
    static func shouldShowBadgeInZoomPreview(storeShowBadge: Bool, isTrialingWhileOff: Bool) -> Bool {
        storeShowBadge || isTrialingWhileOff
    }
}

// MARK: - In-Page Appearance Studio (Dock Liquid Styles & Menu Bar Icons — Zero Modal Sheets)

struct SettingsAppearanceView: View {
    @ObservedObject var store: NousStore
    @ObservedObject var iconStore: MenuBarIconStore
    @ObservedObject private var langStore = AppLanguageStore.shared
    @Binding var tab: AppearanceTab

    @ObservedObject private var codexIcons = CodexDockIcons.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // Local draft states so 120Hz slider drags never broadcast global objectWillChange storms
    @State private var draftScale: Double
    @State private var draftOpacity: Double
    @State private var isDraggingScale = false
    @State private var isDraggingOpacity = false
    @State private var demoWaterOverride: Double? = nil
    @State private var demoSliderValue: Double = 64
    @State private var isTuningExpanded: Bool = false
    @State private var isTrialingWhileOff: Bool = false

    // Async off-main-thread app URL lookup & coalesced Metal renders
    @State private var resolvedAppURLs: [AgentID: URL] = [:]
    @State private var zoomPreviewImages: [AgentID: CGImage] = [:]
    @State private var realDockPreviewImages: [AgentID: CGImage] = [:]
    @State private var needsPreviewRender = false
    @State private var previewTask: Task<Void, Never>?

    init(store: NousStore, iconStore: MenuBarIconStore, tab: Binding<AppearanceTab>) {
        self.store = store
        self.iconStore = iconStore
        self._tab = tab
        self._draftScale = State(initialValue: store.badgeScale)
        self._draftOpacity = State(initialValue: store.badgeOpacity)
    }

    private var candidateAgents: [AgentID] {
        SettingsPreviewResolver.candidateAgents(
            pinned: store.pinnedAgents,
            enabled: store.enabledAgents,
            snapshots: store.snapshots,
            limit: 4
        )
    }

    private var resolvedPreviewItems: [SettingsPreviewResolver.ResolvedPreviewItem] {
        SettingsPreviewResolver.resolveItems(
            for: candidateAgents,
            enabled: store.enabledAgents,
            snapshots: store.snapshots,
            demoWaterOverride: demoWaterOverride
        )
    }

    private var zoomShowsBadge: Bool {
        DockPreviewBadgeVisibility.shouldShowBadgeInZoomPreview(
            storeShowBadge: store.showDockBadge,
            isTrialingWhileOff: isTrialingWhileOff
        )
    }

    private var previewRenderKey: String {
        let itemSig = resolvedPreviewItems.map { item in
            let pct = QuotaSnapshot.displayPercentInt(item.snapshot.remainingPercent ?? 0)
            let color = store.customWaterColors[item.agentID] ?? ""
            let hasURL = resolvedAppURLs[item.agentID] != nil ? "1" : "0"
            return "\(item.agentID.rawValue):\(pct):\(color):\(hasURL)"
        }.joined(separator: "|")
        return [
            itemSig,
            "z:\(zoomShowsBadge)",
            "d:\(store.showDockBadge)",
            "p:\(store.showPercentageSign)",
            "m:\(store.numberColorMode.rawValue)",
            "s:\(store.badgeStyle.rawValue)",
            "sc:\(Int(round(draftScale * 100)))",
            "op:\(Int(round(draftOpacity * 100)))",
            "cx:\(codexIcons.revision)"
        ].joined(separator: ";")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            appearanceHeader

            ZStack(alignment: .topLeading) {
                if tab == .dock {
                    dockAppearanceBody
                        .transition(reduceMotion ? .identity : .opacity)
                } else {
                    InlineMenuBarIconSection(iconStore: iconStore)
                        .transition(reduceMotion ? .identity : .opacity)
                }
            }
            .animation(GaugeMotion.page(reduceMotion), value: tab)
        }
        .task(id: tab == .dock ? candidateAgents : nil) {
            guard tab == .dock else { return }
            await resolveMissingAppURLsOffMainThread(for: candidateAgents)
            guard !Task.isCancelled, tab == .dock else { return }
            triggerCoalescedPreviewRender()
        }
        .onAppear {
            draftScale = store.badgeScale
            draftOpacity = store.badgeOpacity
        }
        .onChange(of: previewRenderKey) { _, _ in
            if tab == .dock { triggerCoalescedPreviewRender() }
        }
        .onChange(of: tab) { _, nextTab in
            commitDraftSliders()
            if nextTab != .dock { stopPreview() }
        }
        .onChange(of: store.showDockBadge) { _, _ in
            isTrialingWhileOff = false
        }
        .onChange(of: store.badgeScale) { _, newValue in
            if !isDraggingScale && abs(draftScale - newValue) > 0.001 {
                draftScale = newValue
            }
        }
        .onChange(of: store.badgeOpacity) { _, newValue in
            if !isDraggingOpacity && abs(draftOpacity - newValue) > 0.001 {
                draftOpacity = newValue
            }
        }
        .onDisappear {
            stopPreview()
            commitDraftSliders()
        }
    }

    // MARK: - Header with Inline Dock / Menu Bar Switcher & Contextual Reset

    private var appearanceHeader: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(L10n.tr("外观", lang: langStore.language)).settingsTitle()

            Spacer(minLength: 8)

            if tab == .dock {
                Button(L10n.tr("恢复默认", lang: langStore.language)) {
                    store.resetBadgeCustomization()
                    draftScale = store.badgeScale
                    draftOpacity = store.badgeOpacity
                    demoWaterOverride = nil
                    demoSliderValue = 64
                    isTrialingWhileOff = false
                }
                .buttonStyle(SettingsCapsuleButtonStyle(compact: true))
                .help(L10n.tr("恢复默认", lang: langStore.language))
            }

            SmoothCapsuleSegment(
                options: AppearanceTab.allCases.map { .init(title: $0.title, value: $0) },
                selection: $tab,
                width: 196,
                height: 29,
                accessibilityTitle: "外观分区"
            )
            .focusEffectDisabled()
        }
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    // MARK: - Dock Appearance Body (First-Screen Stage + Style Gallery + Controls)

    private var dockAppearanceBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            dockPreviewStage

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L10n.tr("图标余量样式", lang: langStore.language))
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(Color.primary.opacity(0.88))
                Text(store.badgeStyle.shortTitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }
            .padding(.top, 14)
            .padding(.bottom, 8)
            .padding(.horizontal, 2)

            BadgeStyleGridSection(
                selectedStyle: store.badgeStyle,
                reduceMotion: reduceMotion
            ) { chosen in
                let outcome = SettingsRouteState.selectBadgeStyle(chosen, currentShowBadge: store.showDockBadge)
                store.badgeStyle = outcome.style
                if !outcome.showDockBadge {
                    isTrialingWhileOff = true
                }
            }
            .equatable()

            SettingsSectionHeader("显示与微调", topPadding: 10)

            VStack(spacing: 0) {
                tuningDisclosureRow

                if isTuningExpanded {
                    Divider().opacity(0.38).padding(.horizontal, 17)
                    inlineFineTuningPanel
                }

                Divider().opacity(0.45).padding(.leading, 17)

                SettingsRule("悬停详情") {
                    SmoothCapsuleSegment(
                        options: [
                            .init(title: "多模型", value: TooltipDetailMode.multiModel),
                            .init(title: "仅主额度", value: TooltipDetailMode.primaryOnly),
                            .init(title: "关闭", value: TooltipDetailMode.off)
                        ],
                        selection: $store.tooltipDetailMode,
                        width: 222,
                        height: 28,
                        accessibilityTitle: "悬停详情"
                    )
                }

                Divider().opacity(0.45).padding(.leading, 17)

                SettingsToggleRule("显示图标余量", isOn: $store.showDockBadge)

                Divider().opacity(0.45).padding(.leading, 17)

                SettingsToggleRule("显示百分号", isOn: $store.showPercentageSign)
            }
            .settingsPlate()
        }
    }

    // MARK: - Live Metal Preview Stage (Zoom + 1:1 Real Dock + Honest Demo/Off Feedback)

    private var dockPreviewStage: some View {
        let items = resolvedPreviewItems

        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 4) {
                    // Left: Zoomed Liquid Shelf (3-4 Monitored Apps at 54pt)
                    HStack(spacing: 12) {
                        ForEach(items, id: \.agentID) { item in
                            VStack(spacing: 4) {
                                previewIconView(
                                    for: item.agentID,
                                    cgImage: zoomPreviewImages[item.agentID],
                                    size: 54
                                )
                                HStack(spacing: 3) {
                                    Text(item.agentID.shortName)
                                        .font(NousType.label(item.agentID.shortName, size: 10.5, weight: .medium))
                                        .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.86) : Color.black.opacity(0.76))
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.8)
                                    if item.isDemo && demoWaterOverride == nil {
                                        Text("演示")
                                            .font(.system(size: 8.5, weight: .semibold))
                                            .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.72) : Color.black.opacity(0.56))
                                            .padding(.horizontal, 3.5)
                                            .padding(.vertical, 0.5)
                                            .background(
                                                Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.09),
                                                in: Capsule()
                                            )
                                    }
                                }
                            }
                            .frame(minWidth: 58)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        (colorScheme == .dark ? Color.black.opacity(0.26) : Color.white.opacity(0.46)),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.18 : 0.65), lineWidth: 0.75)
                    )

                    if let demoLevel = demoWaterOverride {
                        Button {
                            demoWaterOverride = nil
                        } label: {
                            VStack(spacing: 1) {
                                HStack(spacing: 2) {
                                    Image(systemName: "drop.fill")
                                        .font(.system(size: 7.5))
                                    Text("\(Int(round(demoLevel)))%")
                                        .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                }
                                Text("恢复")
                                    .font(.system(size: 8.5, weight: .medium))
                                    .opacity(0.78)
                            }
                            .fixedSize()
                            .foregroundStyle(colorScheme == .dark ? Color.white : Color.black.opacity(0.82))
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 3.5)
                            .background(
                                (colorScheme == .dark ? Color.black.opacity(0.42) : Color.white.opacity(0.78)),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.32), lineWidth: 0.6)
                            )
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity)
                        .layoutPriority(-1)
                        .help("当前为预览专用演示水位，不会修改真实读数；点击恢复真实监控水位")
                    } else {
                        Spacer(minLength: 24)
                    }

                    // Right: 1:1 Real Dock Scale Reference (Always reflects actual store.showDockBadge)
                    if !items.isEmpty {
                        VStack(spacing: 6) {
                            HStack(spacing: 7) {
                                ForEach(items.prefix(2), id: \.agentID) { item in
                                    previewIconView(
                                        for: item.agentID,
                                        cgImage: realDockPreviewImages[item.agentID],
                                        size: 42
                                    )
                                }
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(
                                (colorScheme == .dark ? Color.black.opacity(0.22) : Color.white.opacity(0.38)),
                                in: RoundedRectangle(cornerRadius: 15, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 15, style: .continuous)
                                    .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.55), lineWidth: 0.65)
                            )

                            Text(store.showDockBadge ? "小尺寸对照" : "当前 Dock（已关）")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(colorScheme == .dark ? Color.white.opacity(0.75) : Color.black.opacity(0.62))
                                .lineLimit(1)
                        }
                    }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background {
                LinearGradient(
                    colors: colorScheme == .dark
                        ? [
                            Color(red: 0.17, green: 0.22, blue: 0.29),
                            Color(red: 0.23, green: 0.28, blue: 0.34),
                            Color(red: 0.27, green: 0.25, blue: 0.26)
                        ]
                        : [
                            Color(red: 0.72, green: 0.81, blue: 0.88),
                            Color(red: 0.81, green: 0.86, blue: 0.90),
                            Color(red: 0.89, green: 0.85, blue: 0.80)
                        ],
                    startPoint: .bottomLeading,
                    endPoint: .topTrailing
                )
            }

            if !store.showDockBadge {
                HStack(spacing: 8) {
                    Image(systemName: isTrialingWhileOff ? "eye" : "eye.slash")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.orange)
                    Text(
                        isTrialingWhileOff
                            ? "正在试选「\(store.badgeStyle.shortTitle)」· Dock 图标余量尚未开启"
                            : "Dock 图标余量已关闭 · 点击下方样式可先试选预览"
                    )
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.88))
                    .lineLimit(1)

                    Spacer(minLength: 6)

                    Button("开启图标余量") {
                        store.showDockBadge = true
                    }
                    .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.10))
                .overlay(alignment: .top) {
                    Divider().opacity(0.35)
                }
            }
        }
        .settingsPlate(cornerRadius: 18)
    }

    @ViewBuilder
    private func previewIconView(for agentID: AgentID, cgImage: CGImage?, size: CGFloat) -> some View {
        if let cgImage {
            Image(decorative: cgImage, scale: 2)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            SettingsIcon(id: agentID, size: size)
        }
    }

    // MARK: - Expandable Fine-Tuning Disclosure & Sliders (Draft-Isolated)

    private var tuningSummaryText: String {
        var parts: [String] = [
            store.numberColorMode.title,
            "字号 \(Int(round(draftScale * 100)))%"
        ]
        if store.badgeStyle.supportsBackdropOpacity {
            parts.append("浓度 \(Int(round(draftOpacity * 100)))%")
        }
        if let demo = demoWaterOverride {
            parts.append("演示 \(Int(round(demo)))%")
        }
        return parts.joined(separator: " · ")
    }

    private var tuningDisclosureRow: some View {
        SettingsJumpRule("样式微调") {
            HStack(spacing: 6) {
                Text(tuningSummaryText)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                Image(systemName: isTuningExpanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        } action: {
            withAnimation(GaugeMotion.selection(reduceMotion)) {
                isTuningExpanded.toggle()
            }
        }
        .accessibilityValue(isTuningExpanded ? "已展开，\(tuningSummaryText)" : "已收起，\(tuningSummaryText)")
    }

    private var inlineFineTuningPanel: some View {
        let supportsOpacity = store.badgeStyle.supportsBackdropOpacity

        return VStack(alignment: .leading, spacing: 8) {
            BadgeToneSelectorSection(
                selectedMode: store.numberColorMode,
                reduceMotion: reduceMotion
            ) { chosen in
                store.numberColorMode = chosen
                if !store.showDockBadge {
                    isTrialingWhileOff = true
                }
            }
            .equatable()

            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Text("字号与组件大小")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 96, alignment: .leading)
                    Slider(value: $draftScale, in: 0.65...1.80) { editing in
                        isDraggingScale = editing
                        if !store.showDockBadge && editing {
                            isTrialingWhileOff = true
                        }
                        if !editing {
                            commitDraftSliders()
                        }
                    }
                    Text("\(Int(round(draftScale * 100)))%")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .frame(width: 44, alignment: .trailing)
                }

                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("底座与衬底浓度")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(supportsOpacity ? .primary : .tertiary)
                        if !supportsOpacity {
                            Text("纯数字样式无衬底")
                                .font(.system(size: 10))
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .frame(width: 96, alignment: .leading)

                    Slider(value: $draftOpacity, in: 0.40...0.98) { editing in
                        isDraggingOpacity = editing
                        if !store.showDockBadge && editing {
                            isTrialingWhileOff = true
                        }
                        if !editing {
                            commitDraftSliders()
                        }
                    }
                    .disabled(!supportsOpacity)

                    Text(supportsOpacity ? "\(Int(round(draftOpacity * 100)))%" : "—")
                        .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(supportsOpacity ? .primary : .tertiary)
                        .frame(width: 44, alignment: .trailing)
                }

                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Text("测试水位")
                            .font(.system(size: 12, weight: .medium))
                        Text("仅预览")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.065), in: Capsule())
                    }
                    .frame(width: 96, alignment: .leading)

                    Slider(
                        value: Binding(
                            get: { demoWaterOverride ?? demoSliderValue },
                            set: { newVal in
                                demoSliderValue = newVal
                                demoWaterOverride = newVal
                                if !store.showDockBadge {
                                    isTrialingWhileOff = true
                                }
                            }
                        ),
                        in: 8...94
                    )

                    if let activeDemo = demoWaterOverride {
                        Button("恢复") {
                            demoWaterOverride = nil
                        }
                        .font(.system(size: 11, weight: .medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(Color.accentColor)
                        .frame(width: 44, alignment: .trailing)
                        .help("恢复显示真实监控水位（当前演示 \(Int(round(activeDemo)))%）")
                    } else {
                        Text("真实")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
        }
        .padding(.horizontal, 17)
        .padding(.vertical, 12)
        .background(Color.primary.opacity(colorScheme == .dark ? 0.025 : 0.018))
    }

    // MARK: - Async Off-Main-Thread URL Lookup & Coalesced Metal Batch Loop

    private func commitDraftSliders() {
        if abs(store.badgeScale - draftScale) > 0.001 {
            store.badgeScale = draftScale
        }
        if abs(store.badgeOpacity - draftOpacity) > 0.001 {
            store.badgeOpacity = draftOpacity
        }
    }

    private func resolveMissingAppURLsOffMainThread(for ids: [AgentID]) async {
        let missing = ids.filter { resolvedAppURLs[$0] == nil }
        guard !missing.isEmpty else { return }
        let resolved = await Task.detached(priority: .userInitiated) {
            var map: [AgentID: URL] = [:]
            for id in missing {
                map[id] = id.installedAppURL
            }
            return map
        }.value
        guard !Task.isCancelled else { return }
        for (id, url) in resolved {
            resolvedAppURLs[id] = url
        }
    }

    private func stopPreview() {
        previewTask?.cancel()
        previewTask = nil
        needsPreviewRender = false
    }

    private func triggerCoalescedPreviewRender() {
        needsPreviewRender = true
        guard previewTask == nil else { return }

        previewTask = Task { @MainActor in
            while !Task.isCancelled && needsPreviewRender {
                needsPreviewRender = false
                let items = resolvedPreviewItems
                let showPct = store.showPercentageSign
                let colorMode = store.numberColorMode
                let style = store.badgeStyle
                let scale = CGFloat(draftScale)
                let opacity = CGFloat(draftOpacity)
                let zoomBadge = zoomShowsBadge
                let realBadge = store.showDockBadge

                let zoomBatch: [NativeIconRenderer.PreviewBatchItem] = items.compactMap { item in
                    guard let appURL = resolvedAppURLs[item.agentID] else { return nil }
                    let params = IconRenderParams(
                        waveTime: 1.55,
                        bubbleTime: 2.25,
                        hoverAlpha: 1.0,
                        tilt: 0.03,
                        ripple: 0.06,
                        animate: true,
                        showDockBadge: zoomBadge,
                        showPercentageSign: showPct,
                        waterTintHex: store.customWaterColors[item.agentID],
                        numberColorMode: colorMode,
                        badgeStyle: style,
                        badgeScale: scale,
                        badgeOpacity: opacity
                    )
                    return NativeIconRenderer.PreviewBatchItem(
                        agentID: item.agentID,
                        appURL: appURL,
                        snapshot: item.snapshot,
                        params: params
                    )
                }

                let zoomRendered = zoomBatch.isEmpty
                    ? [:]
                    : await NativeIconRenderer.shared.renderPreviewBatchAsync(zoomBatch)
                guard !Task.isCancelled else { break }
                zoomPreviewImages = zoomRendered

                if realBadge == zoomBadge {
                    realDockPreviewImages = zoomRendered
                } else {
                    let realBatch: [NativeIconRenderer.PreviewBatchItem] = items.prefix(2).compactMap { item in
                        guard let appURL = resolvedAppURLs[item.agentID] else { return nil }
                        let params = IconRenderParams(
                            waveTime: 1.55,
                            bubbleTime: 2.25,
                            hoverAlpha: 1.0,
                            tilt: 0.03,
                            ripple: 0.06,
                            animate: true,
                            showDockBadge: realBadge,
                            showPercentageSign: showPct,
                            waterTintHex: store.customWaterColors[item.agentID],
                            numberColorMode: colorMode,
                            badgeStyle: style,
                            badgeScale: scale,
                            badgeOpacity: opacity
                        )
                        return NativeIconRenderer.PreviewBatchItem(
                            agentID: item.agentID,
                            appURL: appURL,
                            snapshot: item.snapshot,
                            params: params
                        )
                    }
                    let realRendered = realBatch.isEmpty
                        ? [:]
                        : await NativeIconRenderer.shared.renderPreviewBatchAsync(realBatch)
                    guard !Task.isCancelled else { break }
                    realDockPreviewImages = realRendered
                }

                try? await Task.sleep(nanoseconds: 14_000_000)
            }
            if !Task.isCancelled { previewTask = nil }
        }
    }
}

// MARK: - 16-Style Grid & Tone Selector (Equatable-Isolated from 120Hz Slider Drags)

private struct BadgeStyleGridSection: View, Equatable {
    let selectedStyle: DockBadgeStyle
    let reduceMotion: Bool
    let onSelect: (DockBadgeStyle) -> Void

    nonisolated static func == (lhs: BadgeStyleGridSection, rhs: BadgeStyleGridSection) -> Bool {
        lhs.selectedStyle == rhs.selectedStyle && lhs.reduceMotion == rhs.reduceMotion
    }

    private static let styleRows: [[DockBadgeStyle]] = {
        let all = DockBadgeStyle.allCases
        var rows: [[DockBadgeStyle]] = []
        var idx = 0
        while idx < all.count {
            let end = min(idx + 4, all.count)
            rows.append(Array(all[idx..<end]))
            idx += 4
        }
        return rows
    }()

    var body: some View {
        VStack(spacing: 6) {
            ForEach(Array(Self.styleRows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    ForEach(row) { style in
                        BadgeStyleTile(
                            style: style,
                            isSelected: selectedStyle == style,
                            reduceMotion: reduceMotion
                        ) {
                            onSelect(style)
                        }
                    }
                    if row.count < 4 {
                        ForEach(0..<(4 - row.count), id: \.self) { _ in
                            Color.clear
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                        }
                    }
                }
            }
        }
    }
}

private struct BadgeStyleTile: View {
    let style: DockBadgeStyle
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                BadgeStyleMiniDiagram(style: style, isSelected: isSelected)
                Text(style.shortTitle)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.84))
                    .lineLimit(1)
                    .minimumScaleFactor(0.80)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8.5)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
        }
        .buttonStyle(
            StyleOptionTileButtonStyle(
                isSelected: isSelected,
                isHovered: isHovered,
                colorScheme: colorScheme,
                reduceMotion: reduceMotion
            )
        )
        .onHover { isHovered = $0 }
        .help(style.title)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct BadgeToneSelectorSection: View, Equatable {
    let selectedMode: NumberColorMode
    let reduceMotion: Bool
    let onSelect: (NumberColorMode) -> Void

    nonisolated static func == (lhs: BadgeToneSelectorSection, rhs: BadgeToneSelectorSection) -> Bool {
        lhs.selectedMode == rhs.selectedMode && lhs.reduceMotion == rhs.reduceMotion
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("数字与水体色调")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                ForEach(NumberColorMode.studioCases) { mode in
                    ToneOptionTile(
                        mode: mode,
                        isSelected: selectedMode == mode,
                        reduceMotion: reduceMotion
                    ) {
                        onSelect(mode)
                    }
                }
            }
        }
    }
}

private struct ToneOptionTile: View {
    let mode: NumberColorMode
    let isSelected: Bool
    let reduceMotion: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                toneSwatch(for: mode)
                Text(mode.title)
                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 31)
        }
        .buttonStyle(
            StyleOptionTileButtonStyle(
                isSelected: isSelected,
                isHovered: isHovered,
                colorScheme: colorScheme,
                reduceMotion: reduceMotion
            )
        )
        .onHover { isHovered = $0 }
        .accessibilityLabel("色调：\(mode.title)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder
    private func toneSwatch(for mode: NumberColorMode) -> some View {
        switch mode {
        case .smartInvert:
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(isSelected ? Color.accentColor : .primary)
        case .smokeGray:
            Circle()
                .fill(Color(white: 0.54))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.75), lineWidth: 1.0))
                .frame(width: 11.5, height: 11.5)
        case .obsidianBlack:
            Circle()
                .fill(Color(white: 0.15))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1.0))
                .frame(width: 11.5, height: 11.5)
        case .adaptiveInk, .white:
            Circle()
                .fill(Color.cyan)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.80), lineWidth: 1.0))
                .frame(width: 11.5, height: 11.5)
        }
    }
}

private struct StyleOptionTileButtonStyle: ButtonStyle {
    let isSelected: Bool
    let isHovered: Bool
    let colorScheme: ColorScheme
    let reduceMotion: Bool
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let pressed = isEnabled && configuration.isPressed
        let hovered = isEnabled && isHovered
        let bg: Color = {
            if isSelected {
                return Color.accentColor.opacity(colorScheme == .dark ? 0.21 : 0.125)
            }
            if pressed {
                return Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.09)
            }
            if hovered {
                return Color.primary.opacity(colorScheme == .dark ? 0.095 : 0.055)
            }
            return colorScheme == .dark ? Color.white.opacity(0.055) : Color.white.opacity(0.82)
        }()

        configuration.label
            .contentShape(shape)
            .background(bg, in: shape)
            .overlay(
                shape.strokeBorder(
                    isSelected
                        ? Color.accentColor.opacity(0.82)
                        : (hovered ? Color.primary.opacity(0.18) : Color.primary.opacity(0.085)),
                    lineWidth: isSelected ? 1.35 : 0.65
                )
            )
            .opacity(pressed ? 0.80 : 1)
            .animation(GaugeMotion.press(reduceMotion), value: pressed)
            .animation(GaugeMotion.hover(reduceMotion), value: hovered)
            .animation(GaugeMotion.selection(reduceMotion), value: isSelected)
    }
}

// MARK: - High-Precision 24x24 Squircle Geometry Diagrams for All 11 DockBadgeStyles

private struct InstrumentBadgeMiniOverlay: View {
    let style: DockBadgeStyle
    let w: CGFloat
    let h: CGFloat
    let fg: Color
    let isSelected: Bool

    var body: some View {
        switch style {
        case .solidBottomPill:
            solidBottomPillView
        case .slimBarCorner:
            slimBarCornerView
        case .sideRuleGauge:
            sideRuleGaugeView
        case .compactRingTag:
            compactRingTagView
        case .dualLineReset:
            dualLineResetView
        default:
            EmptyView()
        }
    }

    private var activeAccent: Color {
        isSelected ? Color.accentColor : fg
    }

    private var activeSubAccent: Color {
        isSelected ? Color.accentColor : Color.cyan
    }

    private var solidBottomPillView: some View {
        RoundedRectangle(cornerRadius: 3.2, style: .continuous)
            .fill(Color.black.opacity(0.84))
            .frame(width: w * 0.78, height: h * 0.34)
            .overlay {
                RoundedRectangle(cornerRadius: 3.2, style: .continuous)
                    .strokeBorder(fg.opacity(0.45), lineWidth: 0.6)
            }
            .overlay {
                Text("84")
                    .font(.system(size: 7.6, weight: .black, design: .rounded))
                    .foregroundStyle(Color.white)
            }
            .position(x: w * 0.50, y: h * 0.74)
    }

    private var slimBarCornerView: some View {
        ZStack {
            Text("84")
                .font(.system(size: 7.0, weight: .black, design: .rounded))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 2.0)
                .padding(.vertical, 0.5)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.black.opacity(0.62))
                )
                .position(x: w * 0.36, y: h * 0.63)

            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.76))
                .frame(width: w * 0.76, height: 2.3)
                .overlay(alignment: .leading) {
                    Capsule(style: .continuous)
                        .fill(activeAccent)
                        .frame(width: w * 0.52, height: 2.3)
                }
                .position(x: w * 0.50, y: h * 0.85)
        }
        .frame(width: w, height: h)
    }

    private var sideRuleGaugeView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 2.6, style: .continuous)
                .fill(Color.black.opacity(0.80))
                .frame(width: w * 0.52, height: h * 0.29)
                .overlay {
                    Text("84")
                        .font(.system(size: 6.8, weight: .black, design: .rounded))
                        .foregroundStyle(Color.white)
                }
                .position(x: w * 0.36, y: h * 0.75)

            Capsule(style: .continuous)
                .fill(Color.black.opacity(0.78))
                .frame(width: 3.2, height: h * 0.68)
                .overlay(alignment: .bottom) {
                    Capsule(style: .continuous)
                        .fill(activeAccent)
                        .frame(width: 3.2, height: h * 0.46)
                }
                .overlay {
                    Rectangle()
                        .fill(Color.white.opacity(0.55))
                        .frame(width: 2.0, height: 0.7)
                }
                .position(x: w * 0.82, y: h * 0.54)
        }
        .frame(width: w, height: h)
    }

    private var compactRingTagView: some View {
        Capsule(style: .continuous)
            .fill(Color.black.opacity(0.84))
            .frame(width: w * 0.78, height: h * 0.31)
            .overlay {
                HStack(spacing: 2.0) {
                    ZStack {
                        Circle()
                            .stroke(Color.white.opacity(0.24), lineWidth: 1.2)
                        Circle()
                            .trim(from: 0.0, to: 0.74)
                            .stroke(
                                activeSubAccent,
                                style: StrokeStyle(lineWidth: 1.25, lineCap: .round)
                            )
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 4.8, height: 4.8)

                    Text("84")
                        .font(.system(size: 6.4, weight: .black, design: .rounded))
                        .foregroundStyle(Color.white)
                }
            }
            .position(x: w * 0.50, y: h * 0.75)
    }

    private var dualLineResetView: some View {
        RoundedRectangle(cornerRadius: 3.2, style: .continuous)
            .fill(Color.black.opacity(0.84))
            .frame(width: w * 0.78, height: h * 0.42)
            .overlay {
                VStack(spacing: 0.4) {
                    Text("84")
                        .font(.system(size: 6.0, weight: .black, design: .rounded))
                        .foregroundStyle(Color.white)
                    Text("3h")
                        .font(.system(size: 4.6, weight: .bold, design: .rounded))
                        .foregroundStyle(activeSubAccent.opacity(0.92))
                }
            }
            .position(x: w * 0.50, y: h * 0.70)
    }
}

struct BadgeStyleMiniDiagram: View {
    let style: DockBadgeStyle
    let isSelected: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let fg = isSelected ? Color.accentColor : Color.primary.opacity(0.76)
        let waterTint = isSelected
            ? Color.accentColor
            : (colorScheme == .dark ? Color(red: 0.42, green: 0.62, blue: 0.85) : Color(red: 0.25, green: 0.50, blue: 0.78))
        let squircle = RoundedRectangle(cornerRadius: 5.6, style: .continuous)

        ZStack {
            squircle
                .fill(colorScheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045))

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height

                // Signature liquid water layer
                let waterRatio: CGFloat = (style == .concentricAutoDodge) ? 0.26 : 0.48
                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [waterTint.opacity(0.32), waterTint.opacity(0.56)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: w, height: h * waterRatio)
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(waterTint.opacity(0.65))
                            .frame(height: 0.9)
                    }
                    .position(x: w * 0.50, y: h * (1.0 - waterRatio * 0.5))

                switch style {
                case .solidBottomPill, .slimBarCorner, .sideRuleGauge, .compactRingTag, .dualLineReset:
                    InstrumentBadgeMiniOverlay(
                        style: style,
                        w: w,
                        h: h,
                        fg: fg,
                        isSelected: isSelected
                    )

                case .refTopTimerScrim:
                    Rectangle()
                        .fill(fg.opacity(0.78))
                        .frame(width: w, height: h * 0.26)
                        .overlay {
                            HStack(spacing: 1.5) {
                                Circle().fill(Color.white.opacity(0.9)).frame(width: 2.2, height: 2.2)
                                Capsule().fill(Color.white.opacity(0.85)).frame(width: w * 0.34, height: 1.6)
                            }
                        }
                        .position(x: w * 0.50, y: h * 0.13)
                    Text("72")
                        .font(.system(size: 8.2, weight: .black, design: .rounded))
                        .foregroundStyle(isSelected ? Color.white : .primary)
                        .shadow(color: .black.opacity(0.35), radius: 0.8, y: 0.4)
                        .position(x: w * 0.38, y: h * 0.74)

                case .pureSplitText:
                    // True split-water dynamic phase inversion: dark ink above water line, bright white below
                    ZStack {
                        Text("84")
                            .font(.system(size: 10.2, weight: .black, design: .rounded))
                            .foregroundStyle(fg)
                            .frame(width: w, height: h)
                            .mask(alignment: .top) {
                                Rectangle().frame(width: w, height: h * 0.52)
                            }
                        Text("84")
                            .font(.system(size: 10.2, weight: .black, design: .rounded))
                            .foregroundStyle(Color.white)
                            .shadow(color: .black.opacity(0.35), radius: 0.6)
                            .frame(width: w, height: h)
                            .mask(alignment: .bottom) {
                                Rectangle().frame(width: w, height: h * 0.48)
                            }
                    }

                case .haloText:
                    // Crystalline protective halo rim around numerals
                    ZStack {
                        RoundedRectangle(cornerRadius: 3.6, style: .continuous)
                            .strokeBorder(Color.white.opacity(colorScheme == .dark ? 0.55 : 0.92), lineWidth: 1.2)
                            .background(
                                RoundedRectangle(cornerRadius: 3.6, style: .continuous)
                                    .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.52))
                            )
                            .frame(width: w * 0.72, height: h * 0.46)
                        Text("84")
                            .font(.system(size: 8.6, weight: .black, design: .rounded))
                            .foregroundStyle(fg)
                    }
                    .position(x: w * 0.50, y: h * 0.54)

                case .concentricAutoDodge:
                    RoundedRectangle(cornerRadius: 3.2, style: .continuous)
                        .fill(fg)
                        .frame(width: w * 0.58, height: h * 0.30)
                        .position(x: w * 0.40, y: h * 0.56)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 6.5, weight: .bold))
                        .foregroundStyle(fg)
                        .position(x: w * 0.40, y: h * 0.24)

                case .apertureSweep:
                    ZStack {
                        Circle()
                            .stroke(fg.opacity(0.28), lineWidth: 1.4)
                            .frame(width: w * 0.68, height: h * 0.68)
                        Circle()
                            .trim(from: 0.0, to: 0.68)
                            .stroke(fg, style: StrokeStyle(lineWidth: 2.0, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: w * 0.68, height: h * 0.68)
                        Image(systemName: "camera.aperture")
                            .font(.system(size: 9.0, weight: .semibold))
                            .foregroundStyle(fg.opacity(0.88))
                    }
                    .position(x: w * 0.50, y: h * 0.50)

                case .retroLEDMatrix:
                    RoundedRectangle(cornerRadius: 3.0, style: .continuous)
                        .fill(Color.black.opacity(colorScheme == .dark ? 0.55 : 0.72))
                        .frame(width: w * 0.84, height: h * 0.40)
                        .overlay {
                            VStack(spacing: 1.6) {
                                ForEach(0..<2, id: \.self) { row in
                                    HStack(spacing: 1.6) {
                                        ForEach(0..<5, id: \.self) { col in
                                            let lit = col < (row == 0 ? 4 : 3)
                                            Circle()
                                                .fill(lit ? (isSelected ? Color.cyan : Color.green) : Color.white.opacity(0.20))
                                                .frame(width: 2.2, height: 2.2)
                                        }
                                    }
                                }
                            }
                        }
                        .position(x: w * 0.50, y: h * 0.70)

                case .dualTrackHUD:
                    VStack(alignment: .leading, spacing: 2.2) {
                        Capsule()
                            .fill(Color.primary.opacity(0.16))
                            .frame(width: w * 0.74, height: 2.6)
                            .overlay(alignment: .leading) {
                                Capsule().fill(fg).frame(width: w * 0.58, height: 2.6)
                            }
                        Capsule()
                            .fill(Color.primary.opacity(0.16))
                            .frame(width: w * 0.74, height: 2.6)
                            .overlay(alignment: .leading) {
                                Capsule().fill(fg.opacity(0.68)).frame(width: w * 0.40, height: 2.6)
                            }
                    }
                    .position(x: w * 0.50, y: h * 0.70)

                case .braunAnalogNeedle:
                    // Calibrated Braun instrument arc + signature Dieter Rams orange-red needle
                    Circle()
                        .trim(from: 0.55, to: 0.95)
                        .stroke(
                            fg.opacity(0.82),
                            style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [1.8, 1.5])
                        )
                        .frame(width: w * 0.80, height: h * 0.80)
                        .position(x: w * 0.50, y: h * 0.76)
                    Capsule()
                        .fill(Color(red: 0.95, green: 0.35, blue: 0.16))
                        .frame(width: 1.9, height: h * 0.44)
                        .rotationEffect(.degrees(26), anchor: .bottom)
                        .position(x: w * 0.50, y: h * 0.52)
                    Circle()
                        .fill(fg)
                        .frame(width: 3.2, height: 3.2)
                        .position(x: w * 0.50, y: h * 0.74)

                case .bottomPrismCells:
                    HStack(spacing: 1.4) {
                        ForEach(0..<5, id: \.self) { idx in
                            RoundedRectangle(cornerRadius: 1.0, style: .continuous)
                                .fill(idx < 4 ? fg : fg.opacity(0.24))
                                .frame(width: 2.9, height: 4.6)
                        }
                    }
                    .position(x: w * 0.50, y: h * 0.74)

                case .topDynamicIsland:
                    Capsule()
                        .fill(Color.black.opacity(0.82))
                        .frame(width: w * 0.70, height: h * 0.27)
                        .overlay {
                            HStack(spacing: 2) {
                                Circle().fill(isSelected ? Color.accentColor : Color.green).frame(width: 2.4, height: 2.4)
                                Capsule().fill(Color.white.opacity(0.88)).frame(width: w * 0.28, height: 1.8)
                            }
                        }
                        .position(x: w * 0.50, y: h * 0.23)

                case .topEnergyBrow:
                    Circle()
                        .trim(from: 0.59, to: 0.91)
                        .stroke(fg, style: StrokeStyle(lineWidth: 2.3, lineCap: .round))
                        .shadow(color: fg.opacity(0.55), radius: 1.2)
                        .frame(width: w * 0.88, height: h * 0.88)
                        .position(x: w * 0.50, y: h * 0.57)
                }
            }
            .clipShape(squircle)

            squircle
                .strokeBorder(
                    isSelected ? Color.accentColor.opacity(0.55) : Color.primary.opacity(0.18),
                    lineWidth: 0.8
                )
        }
        .frame(width: 24, height: 24)
        .accessibilityHidden(true)
    }
}
