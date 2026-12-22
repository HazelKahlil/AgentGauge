import NousCore
import SwiftUI

struct SettingsSidebarView: View {
    @ObservedObject var store: NousStore
    @ObservedObject private var langStore = AppLanguageStore.shared
    let currentPage: SettingsPage
    let onSelectPage: (SettingsPage) -> Void
    let onManageApps: () -> Void

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.tr("全局", lang: langStore.language))
                .settingsSidebarHeading()

            ForEach(SettingsPage.globalPages, id: \.self) { page in
                navItem(page)
            }

            HStack(alignment: .center, spacing: 4) {
                Text(L10n.tr("监控应用", lang: langStore.language))
                    .settingsSidebarHeading()
                Spacer(minLength: 4)
                Button(action: onManageApps) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary.opacity(0.85))
                }
                .buttonStyle(SettingsIconButtonStyle(diameter: 26, subtle: true))
                .focusEffectDisabled()
                .accessibilityLabel(L10n.tr("管理监控应用", lang: langStore.language))
                .help(L10n.tr("添加或移除监控应用", lang: langStore.language))
            }
            .padding(.top, 14)
            .padding(.trailing, 4)

            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVStack(spacing: 1) {
                        ForEach(store.pinnedAgents) { id in
                            let snap = store.snapshots[id]
                            let isEnabled = store.enabledAgents.contains(id)
                            let reading = isEnabled
                                ? (snap?.formattedCardValue(showPercentageSign: store.showPercentageSign) ?? "—")
                                : L10n.tr("已暂停", lang: langStore.language)
                            navItem(.agent(id), value: reading)
                                .modifier(SidebarIconSourceMenu(id: id))
                                .id(id)
                        }
                    }
                    .padding(.vertical, 2)
                }
                .settingsScrollFeedback()
                .onChange(of: currentPage) { _, next in
                    if case .agent(let id) = next {
                        proxy.scrollTo(id)
                    }
                }
            }

            sidebarStatusFooter
        }
        .padding(.horizontal, 11)
        .padding(.top, 48)
        .frame(width: SettingsWindowMetrics.sidebar)
        .background(
            reduceTransparency
                ? (scheme == .dark ? Color(white: 0.16) : Color(white: 0.94))
                : (scheme == .dark ? Color.black.opacity(0.14) : Color.white.opacity(0.24))
        )
        .onMoveCommand { direction in
            switch direction {
            case .up:
                onSelectPage(currentPage.adjacent(step: -1, monitored: store.pinnedAgents))
            case .down:
                onSelectPage(currentPage.adjacent(step: 1, monitored: store.pinnedAgents))
            default:
                break
            }
        }
    }

    private func navItem(_ destination: SettingsPage, value: String = "") -> some View {
        let isSelected = (currentPage == destination)
        let isAgentPaused: Bool = {
            if case .agent(let id) = destination {
                return !store.enabledAgents.contains(id)
            }
            return false
        }()

        return SettingsNavButton(selected: isSelected, action: { onSelectPage(destination) }) { hovered in
            if case .agent(let id) = destination {
                let enabled = store.enabledAgents.contains(id)
                let working = store.isMasterEnabled && enabled && store.snapshots[id]?.isWorking == true
                SidebarAgentIcon(id: id, isEnabled: enabled, isWorking: working)
            } else {
                SidebarLyreIcon(page: destination, selected: isSelected, hovered: hovered)
            }

            Text(destination.sidebarTitle)
                .font(NousType.label(destination.sidebarTitle, size: 13, weight: isSelected ? .semibold : .regular))
                .foregroundStyle(
                    isSelected
                        ? Color.primary
                        : (isAgentPaused ? Color.secondary : Color.primary.opacity(0.88))
                )
                .lineLimit(1)

            Spacer(minLength: 4)

            if !value.isEmpty {
                SidebarValueText(value: value, isSelected: isSelected)
            }
        }
        .accessibilityValue(value)
    }

    private var sidebarStatusFooter: some View {
        HStack(spacing: 8) {
            SettingsMasterStatusPill(store: store)

            Spacer(minLength: 4)

            Button {
                Task { await store.refreshAll(forceWebProbe: true) }
            } label: {
                SettingsRefreshIcon(isRefreshing: store.isRefreshing)
            }
            .buttonStyle(SettingsIconButtonStyle(diameter: 28))
            .focusEffectDisabled()
            .disabled(store.isRefreshing)
            .accessibilityLabel("立即刷新全部额度")
            .help("立即刷新全部额度")
        }
        .frame(height: 52)
        .overlay(alignment: .top) {
            Divider().opacity(0.55)
        }
        .padding(.horizontal, 6)
    }
}

struct SettingsMasterStatusPill: View {
    @ObservedObject var store: NousStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(store: NousStore) {
        self.store = store
    }

    private var dotColor: Color {
        if !store.accessibilityTrusted { return .orange }
        return store.isMasterEnabled ? .green : .secondary.opacity(0.55)
    }

    private var labelText: String {
        if !store.accessibilityTrusted { return "待授权" }
        return store.isMasterEnabled ? "运行中" : "已暂停"
    }

    private var helpText: String {
        if !store.accessibilityTrusted {
            return "等待授予辅助功能权限（点击请求授权）"
        }
        return store.isMasterEnabled
            ? "实时感应就绪：鼠标悬停 Dock 图标即可显示液态水位，点击可暂停"
            : "已暂停：所有 Dock 图标保持原生，点击恢复运行"
    }

    var body: some View {
        Button {
            if !store.accessibilityTrusted {
                store.requestAccessibility()
            } else {
                store.isMasterEnabled.toggle()
            }
        } label: {
            HStack(spacing: 7) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7.5, height: 7.5)
                Text(labelText)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(store.isMasterEnabled && store.accessibilityTrusted ? .primary : .secondary)
            }
            .animation(GaugeMotion.value(reduceMotion), value: store.isMasterEnabled)
            .animation(GaugeMotion.value(reduceMotion), value: store.accessibilityTrusted)
        }
        .buttonStyle(SettingsSubtlePillButtonStyle())
        .focusEffectDisabled()
        .help(helpText)
        .accessibilityLabel("监控状态：\(labelText)")
    }
}

struct SettingsNavButton<Content: View>: View {
    let selected: Bool
    let action: () -> Void
    let content: (Bool) -> Content
    @Environment(\.settingsScrolling) private var scrolling

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    init(selected: Bool, action: @escaping () -> Void, @ViewBuilder content: @escaping (Bool) -> Content) {
        self.selected = selected
        self.action = action
        self.content = content
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) { content(hovering && !scrolling) }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .padding(.horizontal, 9.5)
                .contentShape(RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        }
        .buttonStyle(
            SettingsNavPressStyle(
                selected: selected,
                hovering: hovering && !scrolling,
                scheme: scheme,
                reduceMotion: reduceMotion
            )
        )
        .focusEffectDisabled()
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
        .padding(.vertical, 0.5)
    }
}

private struct SettingsNavPressStyle: ButtonStyle {
    let selected: Bool
    let hovering: Bool
    let scheme: ColorScheme
    let reduceMotion: Bool
    @Environment(\.isEnabled) private var isEnabled

    init(selected: Bool, hovering: Bool, scheme: ColorScheme, reduceMotion: Bool) {
        self.selected = selected
        self.hovering = hovering
        self.scheme = scheme
        self.reduceMotion = reduceMotion
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let hovered = hovering && isEnabled
        let shape = RoundedRectangle(cornerRadius: 8.5, style: .continuous)

        configuration.label
            .background {
                shape
                    .fill(backgroundFill(pressed: pressed, hovered: hovered))
                    .overlay {
                        shape.strokeBorder(borderColor(pressed: pressed), lineWidth: 0.55)
                    }
                    .padding(.horizontal, selected ? 0 : 1)
                    .padding(.vertical, selected ? 0 : 1)
                    .animation(GaugeMotion.press(reduceMotion), value: pressed)
                    .animation(GaugeMotion.hover(reduceMotion), value: hovered)
                    .animation(GaugeMotion.selection(reduceMotion), value: selected)
            }
            .opacity(isEnabled ? (pressed && !selected ? 0.88 : 1.0) : 0.45)
            .animation(GaugeMotion.press(reduceMotion), value: pressed)
    }

    private func backgroundFill(pressed: Bool, hovered: Bool) -> Color {
        if selected {
            if scheme == .dark {
                return Color.white.opacity(pressed ? 0.155 : (hovered ? 0.138 : 0.122))
            } else {
                return Color.black.opacity(pressed ? 0.092 : (hovered ? 0.076 : 0.066))
            }
        }
        if pressed {
            return scheme == .dark ? Color.white.opacity(0.085) : Color.black.opacity(0.056)
        }
        if hovered {
            return scheme == .dark ? Color.white.opacity(0.05) : Color.black.opacity(0.034)
        }
        return .clear
    }

    private func borderColor(pressed: Bool) -> Color {
        guard selected else { return .clear }
        if scheme == .dark {
            return Color.white.opacity(pressed ? 0.125 : 0.095)
        } else {
            return Color.black.opacity(pressed ? 0.07 : 0.048)
        }
    }
}

private struct SidebarAgentIcon: View {
    let id: AgentID
    let isEnabled: Bool
    let isWorking: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(id: AgentID, isEnabled: Bool, isWorking: Bool) {
        self.id = id
        self.isEnabled = isEnabled
        self.isWorking = isWorking
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            SidebarBrandIcon(id: id)
                .opacity(isEnabled ? 1.0 : 0.50)
            if isWorking {
                Circle()
                    .fill(Color.green)
                    .frame(width: 6.5, height: 6.5)
                    .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 1.1))
                    .offset(x: 1.5, y: 1.5)
                    .transition(.scale.combined(with: .opacity))
            }
        }
        .frame(width: 22, alignment: .center)
        .animation(GaugeMotion.value(reduceMotion), value: isEnabled)
        .animation(GaugeMotion.value(reduceMotion), value: isWorking)
    }
}

private struct SidebarValueText: View {
    let value: String
    let isSelected: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(value: String, isSelected: Bool) {
        self.value = value
        self.isSelected = isSelected
    }

    var body: some View {
        Text(value)
            .foregroundStyle(isSelected ? Color.primary.opacity(0.78) : Color.secondary.opacity(0.86))
            .font(.system(size: 11, weight: isSelected ? .medium : .regular))
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(GaugeMotion.value(reduceMotion), value: value)
            .layoutPriority(1)
    }
}
