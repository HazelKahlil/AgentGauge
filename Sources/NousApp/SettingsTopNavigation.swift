import NousCore
import AppKit
import SwiftUI

enum SettingsLayoutPreference {
    static let topNavigationKey = "AgentGauge.topNavigation.v1"
    // Only the fallback changes. A saved sidebar choice remains authoritative.
    static let defaultTopNavigation = true
}

struct SettingsTopNavigationBar: View {
    let currentPage: SettingsPage
    let onSelectPage: (SettingsPage) -> Void
    @ObservedObject private var langStore = AppLanguageStore.shared

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var hoveredPage: SettingsPage?
    @Environment(\.controlActiveState) private var windowState
    @Environment(\.colorSchemeContrast) private var contrast
    @GestureState private var dragProgress: CGFloat?
    @FocusState private var focusedPage: SettingsPage?

    private let pages = SettingsPage.topNavigationPages
    private let itemWidth: CGFloat = 126
    private let itemHeight: CGFloat = 32
    private let barHeight: CGFloat = 50
    private let verticalCancelMargin: CGFloat = 44

    private var isAgentDetail: Bool {
        if case .agent = currentPage { return true }
        return false
    }

    private var selectedIndex: Int {
        if isAgentDetail { return 0 }
        return pages.firstIndex(of: currentPage) ?? 0
    }

    private var hoveredIndex: Int? {
        guard windowState != .inactive, let hoveredPage, let index = pages.firstIndex(of: hoveredPage),
              index != selectedIndex else { return nil }
        return index
    }

    private var activeProgress: CGFloat? {
        dragProgress ?? hoveredIndex.map { CGFloat($0) }
    }

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .leading) {
                if let activeProgress {
                    selectionSlider
                        .offset(x: activeProgress * itemWidth)
                        .animation(dragProgress != nil ? nil : GaugeMotion.selection(reduceMotion), value: activeProgress)
                        .transition(.opacity)
                }

                HStack(spacing: 0) {
                    ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                        tabButton(for: page, index: index)
                    }
                }
                .contentShape(Rectangle())
                .highPriorityGesture(dragSelectGesture)
                .onKeyPress(.leftArrow) {
                    stepKeyboardFocus(by: -1)
                    return .handled
                }
                .onKeyPress(.rightArrow) {
                    stepKeyboardFocus(by: 1)
                    return .handled
                }
            }
            .animation(GaugeMotion.hover(reduceMotion), value: activeProgress != nil)
        }
        .padding(.horizontal, 96)
        .frame(maxWidth: .infinity, minHeight: barHeight, maxHeight: barHeight, alignment: .center)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("顶部导航", lang: langStore.language))
        .onChange(of: windowState) { _, state in
            if state == .inactive { hoveredPage = nil }
        }
    }

    private var selectionSlider: some View {
        Group {
            if reduceTransparency || contrast == .increased {
                Capsule().fill(colorScheme == .dark ? Color(white: 0.30) : Color.white)
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.24), lineWidth: 1))
            } else if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: .capsule)
                    .overlay {
                        Capsule()
                            .fill(Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.058))
                        Capsule().strokeBorder(
                            LinearGradient(colors: [
                                Color.white.opacity(colorScheme == .dark ? 0.34 : 0.86),
                                Color.primary.opacity(0.055),
                                Color.black.opacity(0.12)
                            ], startPoint: .top, endPoint: .bottom),
                            lineWidth: 0.65
                        )
                    }
            } else {
                Capsule().fill(.regularMaterial)
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5))
            }
        }
        .frame(width: itemWidth - 8, height: itemHeight)
        .opacity(dragProgress != nil || contrast == .increased ? 1 : 0.65)
        .frame(width: itemWidth, height: itemHeight)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func tabButton(for page: SettingsPage, index: Int) -> some View {
        let isHighlighted = dragProgress.map { Int($0.rounded()) == index } ?? (selectedIndex == index)
        let isSelected = selectedIndex == index
        let isHovered = hoveredIndex == index && dragProgress == nil

        return Button {
            commitSelection(page)
        } label: {
            HStack(spacing: 6) {
                SidebarLyreIcon(
                    page: page,
                    selected: isHighlighted,
                    hovered: isHovered
                )

                TurningWordText(
                    text: page.sidebarTitle,
                    lang: langStore.language,
                    lateMs: 110 + Double(index) * 18,
                    font: .system(size: 12.5, weight: .medium)
                )
                .foregroundStyle(labelForeground(isHighlighted: isHighlighted, isHovered: isHovered))
                .lineLimit(1)
            }
            .frame(width: itemWidth, height: itemHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focusedPage, equals: page)
        .focusEffectDisabled()
        .onHover { hovering in
            withAnimation(GaugeMotion.hover(reduceMotion)) {
                if hovering {
                    hoveredPage = page
                } else if hoveredPage == page {
                    hoveredPage = nil
                }
            }
        }
        .accessibilityLabel(page.sidebarTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityHint(isAgentDetail && page == .overview ? L10n.tr("返回概览", lang: langStore.language) : "")
    }

    private var dragSelectGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .updating($dragProgress) { value, progress, transaction in
                transaction.animation = nil
                guard !isOutOfVerticalBounds(value.location.y) else { progress = nil; return }
                if abs(value.translation.width) <= 3 || reduceMotion {
                    progress = CGFloat(clampedIndex(at: value.location.x))
                } else {
                    let position = value.location.x / itemWidth - 0.5
                    progress = min(CGFloat(pages.count - 1), max(0, position))
                }
            }
            .onEnded { value in
                guard !isOutOfVerticalBounds(value.location.y) else { return }
                commitSelection(pages[clampedIndex(at: value.location.x)])
            }
    }

    private func isOutOfVerticalBounds(_ y: CGFloat) -> Bool {
        y < -verticalCancelMargin || y > itemHeight + verticalCancelMargin
    }

    private func clampedIndex(at x: CGFloat) -> Int {
        let raw = Int(floor(x / itemWidth))
        return min(max(raw, 0), pages.count - 1)
    }

    private func commitSelection(_ target: SettingsPage) {
        if target == .overview && isAgentDetail {
            onSelectPage(.overview)
        } else if target != currentPage {
            onSelectPage(target)
        }
    }

    private func stepKeyboardFocus(by delta: Int) {
        let base: Int
        if let focusedPage, let idx = pages.firstIndex(of: focusedPage) {
            base = idx
        } else {
            base = selectedIndex
        }
        let nextIndex = (base + delta + pages.count) % pages.count
        let nextPage = pages[nextIndex]
        focusedPage = nextPage
        commitSelection(nextPage)
    }

    private func labelForeground(isHighlighted: Bool, isHovered: Bool) -> Color {
        if isHighlighted { return .primary }
        if isHovered { return .primary.opacity(0.88) }
        return .secondary
    }

}

struct SettingsOverviewTopStatusControls: View {
    @ObservedObject var store: NousStore

    var body: some View {
        HStack(spacing: 8) {
            SettingsMasterStatusPill(store: store)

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
    }
}
