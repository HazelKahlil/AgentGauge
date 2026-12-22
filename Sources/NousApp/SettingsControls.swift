import NousCore
import AppKit
import ImageIO
import SwiftUI

// MARK: - Unified Motion Tokens

enum GaugeMotion {
    static func press(_ reduced: Bool = false) -> Animation? {
        reduced ? nil : .easeOut(duration: 0.10)
    }

    static func hover(_ reduced: Bool = false) -> Animation? {
        reduced ? nil : .easeOut(duration: 0.14)
    }

    static func page(_ reduced: Bool = false) -> Animation? {
        reduced ? nil : .easeOut(duration: 0.16)
    }

    static func selection(_ reduced: Bool = false) -> Animation? {
        reduced ? nil : .snappy(duration: 0.20, extraBounce: 0)
    }

    static func count(_ reduced: Bool = false) -> Animation? {
        reduced ? nil : .timingCurve(1.0 / 3, 1, 2.0 / 3, 1, duration: 0.285)
    }

    static func value(_ reduced: Bool = false) -> Animation? {
        reduced ? nil : .smooth(duration: 0.23, extraBounce: 0)
    }
}

// MARK: - WindowBackdrop & Pre-Warmed Icon Cache

struct VisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

@MainActor
enum AppIconCache {
    private static var installed: [AgentID: (url: URL, image: NSImage)] = [:]
    private static var bundled: [AgentID: NSImage] = [:]
    private static var missing: Set<AgentID> = []
    private static var alternatives: [AgentID: (url: URL, available: Bool)] = [:]
    private static var didPrewarm = false

    /// Pre-decodes all 90 bundled brand icons off-main-thread on launch so opening the catalog
    /// or scrolling lists has 0ms PNG decoding & 0ms disk I/O stalls.
    static func prewarmBundledIconsAsync() {
        guard !didPrewarm else { return }
        didPrewarm = true
        let bundle = Bundle.main
        Task.detached(priority: .utility) {
            var decoded: [(AgentID, NSImage)] = []
            decoded.reserveCapacity(AgentID.allCases.count)
            for id in AgentID.allCases {
                if let url = bundle.url(forResource: id.rawValue, withExtension: "png", subdirectory: "AgentIcons"),
                   let src = CGImageSourceCreateWithURL(url as CFURL, nil) {
                    let opts: [CFString: Any] = [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true,
                        kCGImageSourceShouldCacheImmediately: true,
                        kCGImageSourceThumbnailMaxPixelSize: 64
                    ]
                    if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
                        decoded.append((id, NSImage(cgImage: cg, size: NSSize(width: 32, height: 32))))
                    }
                }
            }
            await MainActor.run {
                for (id, img) in decoded where bundled[id] == nil {
                    bundled[id] = img
                }
            }
        }
    }

    static func bundledIcon(for id: AgentID) -> NSImage? {
        if let image = bundled[id] { return image }
        guard !missing.contains(id) else { return nil }
        guard let url = Bundle.main.url(forResource: id.rawValue, withExtension: "png", subdirectory: "AgentIcons"),
              let image = NSImage(contentsOf: url) else {
            missing.insert(id)
            return nil
        }
        bundled[id] = image
        return image
    }

    static func hasSidebarAlternative(for id: AgentID) -> Bool {
        guard let url = id.installedAppURL else { return false }
        if let hit = alternatives[id], hit.url == url { return hit.available }
        // Never offer a sibling's bundled mark for e.g. ChatGPT vs Codex or Zed Preview vs Zed.
        let available = matchesSidebarVariant(id, url: url, bundleID: Bundle(url: url)?.bundleIdentifier)
            && bundledIcon(for: id) != nil
        alternatives[id] = (url, available)
        return available
    }

    static func matchesSidebarVariant(_ id: AgentID, url: URL, bundleID: String?) -> Bool {
        !id.bundleIdentifier.isEmpty && bundleID == id.bundleIdentifier &&
            (id != .cursor || AgentID.cursorResolvedName(installedAppURL: url) == "Cursor")
    }

    static func icon(for agentID: AgentID) -> NSImage? {
        guard let url = agentID.installedAppURL else { return bundledIcon(for: agentID) }
        if agentID == .codex, let selected = CodexDockIcons.shared.image(for: url) { return selected }
        // Fall back to the same installed app while the Codex preference loads asynchronously.
        if let hit = installed[agentID], hit.url == url { return hit.image }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        installed[agentID] = (url, image)
        return image
    }
}

// MARK: - Window Metrics, Navigation & Testable State Contracts

enum SettingsWindowMetrics {
    static let width: CGFloat = 866
    static let height: CGFloat = 616
    static let sidebar: CGFloat = 213
    static let inset: CGFloat = 27
    static let contentMaxWidth: CGFloat = 640
    static let concentricCornerRadius: CGFloat = 18
}

enum AppearanceTab: String, CaseIterable, Hashable, Sendable {
    case dock
    case menuBar

    var title: String {
        switch self {
        case .dock: return "Dock 图标"
        case .menuBar: return "菜单栏"
        }
    }
}

enum SettingsPage: Hashable, Sendable {
    case overview, general, appearance, alerts, spend, agent(AgentID)

    var sidebarTitle: String {
        switch self {
        case .overview: L10n.tr("概览")
        case .general: L10n.tr("通用")
        case .appearance: L10n.tr("外观")
        case .alerts: L10n.tr("监控预警")
        case .spend: L10n.tr("Token 花费")
        case .agent(let id): id.shortName
        }
    }

    static let globalPages: [SettingsPage] = [.overview, .general, .appearance, .alerts, .spend]
    static let topNavigationPages: [SettingsPage] = [.overview, .appearance, .spend, .alerts, .general]

    func reconciled(with monitored: [AgentID]) -> Self {
        if case .agent(let id) = self, !monitored.contains(id) { return .overview }
        return self
    }

    static func sidebarOrder(monitored: [AgentID]) -> [SettingsPage] {
        globalPages + monitored.map(SettingsPage.agent)
    }

    func adjacent(step: Int, monitored: [AgentID]) -> SettingsPage {
        let order = Self.sidebarOrder(monitored: monitored)
        guard let idx = order.firstIndex(of: self) else { return self }
        let next = min(max(0, idx + step), order.count - 1)
        return order[next]
    }

    func escapeDestination(hasModal: Bool) -> SettingsPage? {
        guard !hasModal else { return nil }
        if case .agent = self { return .overview }
        return nil
    }
}

struct SettingsRouteState: Equatable, Sendable {
    var page: SettingsPage = .overview
    var appearanceTab: AppearanceTab = .dock

    mutating func openDockBadgeAppearance() {
        page = .appearance
        appearanceTab = .dock
    }

    mutating func openMenuBarIconAppearance() {
        page = .appearance
        appearanceTab = .menuBar
    }

    static func overviewSubtitle(
        pinned: [AgentID],
        enabled: some Collection<AgentID>,
        isMasterEnabled: Bool
    ) -> String {
        guard isMasterEnabled else { return L10n.tr("监控已暂停") }
        guard !pinned.isEmpty else { return L10n.tr("尚未选择监控应用") }
        let enabledSet = Set(enabled)
        let activeCount = pinned.filter { enabledSet.contains($0) }.count
        let pausedCount = pinned.count - activeCount
        if AppLanguageStore.currentLanguage != .zh {
            if pausedCount > 0 {
                return "\(activeCount) \(L10n.tr("运行中")) · \(pausedCount) \(L10n.tr("已暂停"))"
            }
            return "\(activeCount) \(L10n.tr("运行中"))"
        }
        if pausedCount > 0 {
            return "已启用 \(activeCount) 款应用 · 已暂停 \(pausedCount) 款"
        }
        return "已启用 \(activeCount) 款应用"
    }

    /// Selecting a badge style in Appearance trials/saves the style choice without secretly flipping
    /// a user's explicitly disabled `showDockBadge` switch back on.
    static func selectBadgeStyle(_ style: DockBadgeStyle, currentShowBadge: Bool) -> (style: DockBadgeStyle, showDockBadge: Bool) {
        (style, currentShowBadge)
    }
}

extension DockBadgeStyle {
    var supportsBackdropOpacity: Bool {
        self != .pureSplitText && self != .haloText
    }
}

enum MonitoringPreferencesGate {
    static func canEditConditions(notificationsEnabled: Bool) -> Bool {
        notificationsEnabled
    }
}

/// Resolves Dock preview items from real monitored snapshots first, falling back to isolated
/// preview-only demo values when an app has no percentage reading or when the user drags the demo slider.
/// Never writes back into `NousStore.snapshots`.
enum SettingsPreviewResolver {
    struct ResolvedPreviewItem: Equatable, Sendable {
        let agentID: AgentID
        let snapshot: QuotaSnapshot
        let isDemo: Bool
    }

    static let fallbackShowcaseAgents: [AgentID] = [.antigravity, .codex, .claude, .cursor]
    private static let defaultDemoLevels: [Double] = [72, 86, 61, 48]

    static func candidateAgents(
        pinned: [AgentID],
        enabled: Set<AgentID>,
        snapshots: [AgentID: QuotaSnapshot],
        limit: Int = 4
    ) -> [AgentID] {
        guard limit > 0 else { return [] }
        if pinned.isEmpty {
            return Array(fallbackShowcaseAgents.prefix(limit))
        }
        // Keep user's monitored catalog priority while preferring active percentage-bearing apps first when > limit.
        if pinned.count <= limit {
            return pinned
        }
        var chosen: [AgentID] = []
        chosen.reserveCapacity(limit)
        for id in pinned where enabled.contains(id) && snapshots[id]?.remainingPercent != nil {
            chosen.append(id)
            if chosen.count == limit { return chosen }
        }
        for id in pinned where !chosen.contains(id) {
            chosen.append(id)
            if chosen.count == limit { return chosen }
        }
        return chosen
    }

    static func resolveItems(
        for ids: [AgentID],
        enabled: Set<AgentID>,
        snapshots: [AgentID: QuotaSnapshot],
        demoWaterOverride: Double?
    ) -> [ResolvedPreviewItem] {
        ids.enumerated().map { index, id in
            if let overrideLevel = demoWaterOverride {
                let clamped = max(0, min(100, overrideLevel))
                return ResolvedPreviewItem(
                    agentID: id,
                    snapshot: makeDemoSnapshot(for: id, level: clamped),
                    isDemo: true
                )
            }
            if enabled.contains(id), let live = snapshots[id], live.remainingPercent != nil {
                return ResolvedPreviewItem(agentID: id, snapshot: live, isDemo: false)
            }
            let fallbackLevel = defaultDemoLevels[index % defaultDemoLevels.count]
            return ResolvedPreviewItem(
                agentID: id,
                snapshot: makeDemoSnapshot(for: id, level: fallbackLevel),
                isDemo: true
            )
        }
    }

    static func makeDemoSnapshot(for agentID: AgentID, level: Double) -> QuotaSnapshot {
        let clamped = max(0, min(100, level))
        let demoReset: String = switch agentID {
        case .antigravity: "3h 15m"
        case .codex:       "4h 20m"
        case .cursor:      "5d 4h"
        case .workbuddy:   "9d 3h"
        default:           "4h 10m"
        }
        let demoWindows: [QuotaWindow] = [
            QuotaWindow(label: "5h 限额", remainingPercent: clamped, resetText: demoReset, isPrimary: true),
            QuotaWindow(label: "周限额", remainingPercent: min(96, max(22, clamped * 0.68 + 26)), resetText: "5d 4h", isPrimary: false)
        ]
        if agentID == .workbuddy {
            let credits = max(120, Int(round(clamped * 60.0)))
            return QuotaSnapshot(
                agentID: .workbuddy,
                remainingPercent: clamped,
                creditsRemaining: credits,
                creditsTotal: 6000,
                resetText: demoReset,
                windows: demoWindows,
                sourceDescription: "preview-demo"
            )
        }
        return QuotaSnapshot(
            agentID: agentID,
            remainingPercent: clamped,
            resetText: demoReset,
            windows: demoWindows,
            sourceDescription: "preview-demo"
        )
    }
}

// MARK: - Draggable & Keyboard-Accessible Segmented Control (Honors isEnabled & reduceMotion)

struct SegmentTrack {
    let width: CGFloat
    let count: Int
    let inset: CGFloat = 2.5
    var itemWidth: CGFloat { max(1, width - 2 * inset) / CGFloat(max(1, count)) }

    func index(at x: CGFloat) -> Int {
        guard count > 0 else { return 0 }
        return min(count - 1, max(0, Int(floor((x - inset) / itemWidth))))
    }

    func dragProgress(from start: CGFloat, to end: CGFloat, selected: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let position = index(at: start) == selected
            ? CGFloat(selected) + (end - start) / itemWidth
            : (end - inset) / itemWidth - 0.5
        return min(CGFloat(count - 1), max(0, position))
    }

    func destination(from start: CGFloat, to end: CGFloat, selected: Int, predictedExtra: CGFloat) -> Int {
        guard count > 0 else { return 0 }
        guard abs(end - start) > 3 else { return index(at: end) }
        return Int(dragProgress(from: start, to: end + predictedExtra * 0.16, selected: selected).rounded())
    }
}

struct SmoothCapsuleSegment<Value: Hashable>: View {
    struct Option {
        let title: String
        let value: Value
    }

    let options: [Option]
    @Binding var selection: Value
    let width: CGFloat
    var height: CGFloat = 28
    var accessibilityTitle: String = ""

    @ObservedObject private var langStore = AppLanguageStore.shared
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @GestureState private var dragProgress: CGFloat?
    @State private var hoveredIndex: Int? = nil

    var body: some View {
        if options.isEmpty {
            EmptyView()
        } else {
            segmentBody
        }
    }

    private var segmentBody: some View {
        let count = options.count
        let track = SegmentTrack(width: width, count: count)
        let inset = track.inset
        let itemW = track.itemWidth
        let selectedIdx = options.firstIndex(where: { $0.value == selection }) ?? 0
        let activeProgress = isEnabled ? (dragProgress ?? CGFloat(selectedIdx)) : CGFloat(selectedIdx)
        let highlightedIdx = Int(round(max(0, min(CGFloat(count - 1), activeProgress))))

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.085 : 0.058))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.11 : 0.08), lineWidth: 0.65)
                )

            if isEnabled, dragProgress == nil, let hoveredIndex, hoveredIndex != selectedIdx, options.indices.contains(hoveredIndex) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.038))
                    .frame(width: itemW, height: height - inset * 2)
                    .offset(x: inset + CGFloat(hoveredIndex) * itemW)
            }

            Capsule()
                .fill(colorScheme == .dark ? Color.white.opacity(0.16) : Color.white.opacity(0.95))
                .overlay(
                    Capsule().strokeBorder(
                        colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.08),
                        lineWidth: 0.6
                    )
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.22 : 0.06), radius: 1.8, y: 0.8)
                .frame(width: itemW, height: height - inset * 2)
                .offset(x: inset + activeProgress * itemW)
                .allowsHitTesting(false)
                .animation(dragProgress != nil ? nil : GaugeMotion.selection(reduceMotion),
                           value: activeProgress)

            HStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.offset) { idx, opt in
                    let isSelected = (idx == highlightedIdx)
                    let localizedOpt = L10n.tr(opt.title, lang: langStore.language)
                    ZStack {
                        Text(localizedOpt)
                            .font(.system(size: 11.5, weight: .semibold))
                            .opacity(isSelected ? 1 : 0)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                        Text(localizedOpt)
                            .font(.system(size: 11.5, weight: .medium))
                            .opacity(isSelected ? 0 : 1)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.84)
                    }
                    .padding(.horizontal, 4)
                    .frame(width: itemW, height: height)
                }
            }
            .padding(.horizontal, inset)
            .allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .contentShape(Capsule())
        .onContinuousHover { phase in
            guard isEnabled else {
                if hoveredIndex != nil { hoveredIndex = nil }
                return
            }
            switch phase {
            case .active(let pt):
                let idx = track.index(at: pt.x)
                if hoveredIndex != idx { hoveredIndex = idx }
            case .ended:
                hoveredIndex = nil
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($dragProgress) { value, progress, _ in
                    guard isEnabled,
                          abs(value.location.y - height * 0.5) <= 34,
                          abs(value.translation.width) > 3 else {
                        progress = nil
                        return
                    }
                    progress = track.dragProgress(from: value.startLocation.x, to: value.location.x,
                                                  selected: selectedIdx)
                }
                .onEnded { value in
                    guard isEnabled, abs(value.location.y - height * 0.5) <= 34 else { return }
                    let index = track.destination(from: value.startLocation.x, to: value.location.x,
                                                  selected: selectedIdx,
                                                  predictedExtra: value.predictedEndTranslation.width - value.translation.width)
                    if index != selectedIdx { selection = options[index].value }
                }
        )
        .focusable(isEnabled)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            guard isEnabled else { return }
            let nextIdx: Int
            switch direction {
            case .left: nextIdx = max(0, selectedIdx - 1)
            case .right: nextIdx = min(count - 1, selectedIdx + 1)
            default: return
            }
            if selection != options[nextIdx].value {
                selection = options[nextIdx].value
            }
        }
        .onChange(of: isEnabled) { _, enabled in
            if !enabled { hoveredIndex = nil }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(options[selectedIdx].title)
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            let nextIdx: Int
            switch direction {
            case .increment: nextIdx = min(count - 1, selectedIdx + 1)
            case .decrement: nextIdx = max(0, selectedIdx - 1)
            @unknown default: return
            }
            if selection != options[nextIdx].value {
                selection = options[nextIdx].value
            }
        }
    }
}

// MARK: - Braun Tick Meter & Color Wheel Swatch Dot

struct BraunTickMeter: View {
    let percent: Double
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(percent: Double, tint: Color) {
        self.percent = percent
        self.tint = tint
    }

    var body: some View {
        let clamped = max(0, min(100, percent))
        let lit = clamped <= 0.05 ? 0 : max(1, Int(round(clamped / 10.0)))

        HStack(spacing: 2) {
            ForEach(0..<10, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(idx < lit ? tint : Color.primary.opacity(0.11))
                    .frame(maxWidth: .infinity)
                    .frame(height: 7.5)
            }
        }
        .frame(minWidth: 32, idealWidth: 54, maxWidth: 62)
        .animation(GaugeMotion.value(reduceMotion), value: lit)
        .animation(GaugeMotion.value(reduceMotion), value: tint)
        .accessibilityHidden(true)
    }
}

struct ColorWheelSwatchDot: View {
    let accent: Color
    var isHovered: Bool = false
    var isActive: Bool = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(accent: Color, isHovered: Bool = false, isActive: Bool = false) {
        self.accent = accent
        self.isHovered = isHovered
        self.isActive = isActive
    }

    private static let wheelGradient = AngularGradient(
        gradient: Gradient(colors: [
            Color(red: 0.35, green: 0.48, blue: 0.64),
            Color(red: 0.28, green: 0.52, blue: 0.47),
            Color(red: 0.69, green: 0.45, blue: 0.33),
            Color(red: 0.64, green: 0.42, blue: 0.48),
            Color(red: 0.45, green: 0.41, blue: 0.65),
            Color(red: 0.35, green: 0.48, blue: 0.64)
        ]),
        center: .center
    )

    private var highlighted: Bool {
        isHovered || isActive
    }

    private var wellFillOpacity: Double {
        if isActive { return scheme == .dark ? 0.14 : 0.09 }
        if isHovered { return scheme == .dark ? 0.10 : 0.065 }
        return scheme == .dark ? 0.05 : 0.032
    }

    private var wellStrokeOpacity: Double {
        if isActive { return scheme == .dark ? 0.30 : 0.22 }
        if isHovered { return scheme == .dark ? 0.22 : 0.16 }
        return scheme == .dark ? 0.12 : 0.085
    }

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.primary.opacity(wellFillOpacity))
                .overlay(
                    Circle()
                        .strokeBorder(Color.primary.opacity(wellStrokeOpacity), lineWidth: 0.5)
                )
                .frame(width: 26, height: 26)

            ZStack {
                Circle()
                    .fill(Self.wheelGradient)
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
                                Color.black.opacity(scheme == .dark ? 0.34 : 0.14),
                                lineWidth: 0.5
                            )
                    }
                    .frame(width: 18, height: 18)

                Circle()
                    .fill(accent)
                    .frame(width: 12, height: 12)
                    .overlay {
                        Circle()
                            .strokeBorder(
                                Color.white.opacity(scheme == .dark ? 0.90 : 0.96),
                                lineWidth: 1.0
                            )
                        Circle()
                            .strokeBorder(
                                Color.black.opacity(scheme == .dark ? 0.26 : 0.12),
                                lineWidth: 0.5
                            )
                            .padding(1.0)
                    }
            }
            .scaleEffect(highlighted && !reduceMotion ? 1.05 : 1.0)
        }
        .animation(reduceMotion ? nil : GaugeMotion.hover(reduceMotion), value: highlighted)
        .animation(reduceMotion ? nil : GaugeMotion.value(reduceMotion), value: accent)
        .frame(width: 26, height: 26, alignment: .center)
        .contentShape(Circle())
    }
}

// MARK: - Restrained Frosted Surfaces, Typography & Tactile Button Styles

extension Text {
    func settingsTitle() -> some View {
        font(.system(size: 21, weight: .bold))
    }

    func settingsSection() -> some View {
        font(.system(size: 13.5, weight: .semibold))
            .foregroundStyle(Color.primary.opacity(0.88))
            .padding(.top, 18)
            .padding(.bottom, 8)
    }

    func settingsSidebarHeading() -> some View {
        font(.system(size: 11, weight: .semibold))
            .tracking(0.2)
            .foregroundStyle(Color.secondary.opacity(0.82))
            .frame(height: 25)
            .padding(.leading, 10)
    }
}

private struct SettingsPlateModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    init(cornerRadius: CGFloat) {
        self.cornerRadius = cornerRadius
    }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        let fill: Color = {
            if scheme == .dark {
                return reduceTransparency ? Color(white: 0.175) : Color.white.opacity(0.058)
            } else {
                return reduceTransparency ? Color(red: 0.992, green: 0.991, blue: 0.989) : Color.white.opacity(0.93)
            }
        }()
        let border: Color = {
            if scheme == .dark {
                return Color.white.opacity(reduceTransparency ? 0.115 : 0.085)
            } else {
                return Color.black.opacity(reduceTransparency ? 0.085 : 0.062)
            }
        }()

        content
            .background(fill, in: shape)
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(border, lineWidth: 0.6)
                    .allowsHitTesting(false)
            )
    }
}

extension View {
    func settingsPlate(cornerRadius: CGFloat = 14) -> some View {
        modifier(SettingsPlateModifier(cornerRadius: cornerRadius))
    }
}

// Suppress transient hover as rows move under a stationary pointer.
private struct SettingsScrollingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var settingsScrolling: Bool {
        get { self[SettingsScrollingKey.self] }
        set { self[SettingsScrollingKey.self] = newValue }
    }
}

private struct SettingsScrollFeedback: ViewModifier {
    @State private var scrolling = false

    func body(content: Content) -> some View {
        if #available(macOS 15, *) {
            content
                .environment(\.settingsScrolling, scrolling)
                .onScrollPhaseChange { _, phase in
                    scrolling = phase.isScrolling
                }
        } else {
            content
        }
    }
}

extension View {
    func settingsScrollFeedback() -> some View {
        modifier(SettingsScrollFeedback())
    }
}

struct SettingsInteractiveRowModifier: ViewModifier {
    @Environment(\.settingsScrolling) private var scrolling
    var isActive: Bool = true
    var isPressed: Bool = false
    var horizontalInset: CGFloat = 5
    var verticalInset: CGFloat = 3
    var cornerRadius: CGFloat = 10

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    init(
        isActive: Bool = true,
        isPressed: Bool = false,
        horizontalInset: CGFloat = 5,
        verticalInset: CGFloat = 3,
        cornerRadius: CGFloat = 10
    ) {
        self.isActive = isActive
        self.isPressed = isPressed
        self.horizontalInset = horizontalInset
        self.verticalInset = verticalInset
        self.cornerRadius = cornerRadius
    }

    private var effectiveEnabled: Bool { isEnabled && isActive }
    private var showHover: Bool { effectiveEnabled && isHovered && !scrolling }
    private var showPress: Bool { effectiveEnabled && isPressed }

    private var fillColor: Color {
        if showPress {
            return scheme == .dark ? Color.white.opacity(0.082) : Color.black.opacity(0.056)
        }
        if showHover {
            return scheme == .dark ? Color.white.opacity(0.055) : Color.black.opacity(0.040)
        }
        return .clear
    }

    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(fillColor)
                    .overlay {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(Color.primary.opacity(showHover ? 0.035 : 0), lineWidth: 0.5)
                    }
                    .padding(.horizontal, horizontalInset)
                    .padding(.vertical, verticalInset)
                    .allowsHitTesting(false)
                    .animation(GaugeMotion.press(reduceMotion), value: showPress)
                    .animation(GaugeMotion.hover(reduceMotion), value: showHover)
            }
            .onHover { isHovered = $0 }
    }
}

extension View {
    func settingsInteractiveRow(
        isActive: Bool = true,
        isPressed: Bool = false,
        horizontalInset: CGFloat = 5,
        verticalInset: CGFloat = 3,
        cornerRadius: CGFloat = 10
    ) -> some View {
        modifier(
            SettingsInteractiveRowModifier(
                isActive: isActive,
                isPressed: isPressed,
                horizontalInset: horizontalInset,
                verticalInset: verticalInset,
                cornerRadius: cornerRadius
            )
        )
    }
}

struct SettingsCapsuleButtonStyle: ButtonStyle {
    var prominent: Bool = false
    var compact: Bool = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    init(prominent: Bool = false, compact: Bool = false) {
        self.prominent = prominent
        self.compact = compact
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let hovered = isHovered && isEnabled
        let bg: Color = {
            if prominent {
                return Color.accentColor.opacity(pressed ? 0.84 : (hovered ? 0.93 : 1.0))
            }
            if scheme == .dark {
                return Color.white.opacity(pressed ? 0.15 : (hovered ? 0.112 : 0.072))
            } else {
                return pressed
                    ? Color.black.opacity(0.082)
                    : (hovered ? Color.black.opacity(0.05) : Color.white.opacity(0.86))
            }
        }()

        configuration.label
            .font(.system(size: compact ? 11.5 : 12.5, weight: prominent ? .semibold : .medium))
            .foregroundStyle(prominent ? Color.white : Color.primary)
            .padding(.horizontal, compact ? 10 : 13)
            .frame(height: compact ? 25 : 29)
            .background(bg, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(
                        prominent
                            ? Color.white.opacity(0.18)
                            : Color.primary.opacity(hovered ? 0.15 : 0.095),
                        lineWidth: 0.6
                    )
            )
            .contentShape(Capsule())
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(GaugeMotion.press(reduceMotion), value: pressed)
            .animation(GaugeMotion.hover(reduceMotion), value: hovered)
            .onHover { isHovered = $0 }
            .focusEffectDisabled()
    }
}

private struct SettingsSyncGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        guard side > 0 else { return Path() }
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = side * 0.335
        let wingLength = radius * 0.52

        var path = Path()
        Self.addSyncBranch(
            to: &path,
            center: center,
            radius: radius,
            startDegrees: -150,
            endDegrees: -18,
            wingLength: wingLength
        )
        Self.addSyncBranch(
            to: &path,
            center: center,
            radius: radius,
            startDegrees: 30,
            endDegrees: 162,
            wingLength: wingLength
        )
        return path
    }

    private static func addSyncBranch(
        to path: inout Path,
        center: CGPoint,
        radius: CGFloat,
        startDegrees: CGFloat,
        endDegrees: CGFloat,
        wingLength: CGFloat
    ) {
        let startRad = startDegrees * .pi / 180
        let endRad = endDegrees * .pi / 180
        let midRad = (startRad + endRad) * 0.5

        addCubicArc(to: &path, center: center, radius: radius, from: startRad, to: midRad, moveToStart: true)
        addCubicArc(to: &path, center: center, radius: radius, from: midRad, to: endRad, moveToStart: false)

        let tip = CGPoint(
            x: center.x + radius * cos(endRad),
            y: center.y + radius * sin(endRad)
        )
        let axisRad = endRad - (104 * .pi / 180)
        let spreadRad: CGFloat = 37 * .pi / 180
        let outerAngle = axisRad + spreadRad
        let innerAngle = axisRad - spreadRad

        let outerWing = CGPoint(
            x: tip.x + wingLength * cos(outerAngle),
            y: tip.y + wingLength * sin(outerAngle)
        )
        let innerWing = CGPoint(
            x: tip.x + wingLength * cos(innerAngle),
            y: tip.y + wingLength * sin(innerAngle)
        )

        path.move(to: outerWing)
        path.addLine(to: tip)
        path.addLine(to: innerWing)
    }

    private static func addCubicArc(
        to path: inout Path,
        center: CGPoint,
        radius: CGFloat,
        from a0: CGFloat,
        to a1: CGFloat,
        moveToStart: Bool
    ) {
        let delta = a1 - a0
        let k = (4.0 / 3.0) * tan(delta * 0.25) * radius

        let cos0 = cos(a0), sin0 = sin(a0)
        let cos1 = cos(a1), sin1 = sin(a1)

        let p0 = CGPoint(x: center.x + radius * cos0, y: center.y + radius * sin0)
        let p3 = CGPoint(x: center.x + radius * cos1, y: center.y + radius * sin1)
        let p1 = CGPoint(x: p0.x - k * sin0, y: p0.y + k * cos0)
        let p2 = CGPoint(x: p3.x + k * sin1, y: p3.y - k * cos1)

        if moveToStart {
            path.move(to: p0)
        }
        path.addCurve(to: p3, control1: p1, control2: p2)
    }
}

struct SettingsRefreshIcon: View {
    let isRefreshing: Bool
    var size: CGFloat = 12.5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(isRefreshing: Bool, size: CGFloat = 12.5) {
        self.isRefreshing = isRefreshing
        self.size = size
    }

    private var boxSize: CGFloat {
        size <= 11 ? 13 : 16
    }

    private var strokeStyle: StrokeStyle {
        StrokeStyle(
            lineWidth: max(1.15, min(1.55, size * 0.11)),
            lineCap: .round,
            lineJoin: .round
        )
    }

    var body: some View {
        Group {
            if isRefreshing {
                if reduceMotion {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(min(1.0, size / 12.5))
                } else {
                    TimelineView(.animation) { context in
                        let period = 0.92
                        let degrees = (context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: period) / period) * 360.0
                        SettingsSyncGlyph()
                            .stroke(style: strokeStyle)
                            .foregroundStyle(Color.primary.opacity(0.68))
                            .frame(width: size, height: size)
                            .rotationEffect(.degrees(degrees))
                    }
                }
            } else {
                SettingsSyncGlyph()
                    .stroke(style: strokeStyle)
                    .frame(width: size, height: size)
            }
        }
        .frame(width: boxSize, height: boxSize, alignment: .center)
        .accessibilityHidden(true)
    }
}

struct SettingsIconButtonStyle: ButtonStyle {
    var diameter: CGFloat = 28
    var subtle: Bool = true
    @Environment(\.settingsScrolling) private var scrolling
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    init(diameter: CGFloat = 28, subtle: Bool = true) {
        self.diameter = diameter
        self.subtle = subtle
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let hovered = isHovered && isEnabled && !scrolling
        let fillOpacity: Double = {
            if pressed { return scheme == .dark ? 0.115 : 0.075 }
            if hovered { return scheme == .dark ? 0.068 : 0.042 }
            return subtle ? 0.0 : (scheme == .dark ? 0.038 : 0.024)
        }()
        let fgOpacity: Double = {
            if !isEnabled { return 0.35 }
            if pressed { return 0.96 }
            if hovered { return 0.92 }
            return 0.68
        }()

        configuration.label
            .foregroundStyle(Color.primary.opacity(fgOpacity))
            .frame(width: diameter, height: diameter)
            .background(Color.primary.opacity(fillOpacity), in: Circle())
            .contentShape(Circle())
            .animation(GaugeMotion.press(reduceMotion), value: pressed)
            .animation(GaugeMotion.hover(reduceMotion), value: hovered)
            .onHover { isHovered = $0 }
            .focusEffectDisabled()
    }
}

struct SettingsSubtlePillButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    init() {}

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        let hovered = isHovered && isEnabled
        configuration.label
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(
                Color.primary.opacity(pressed ? 0.095 : (hovered ? 0.052 : 0.0)),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .opacity(isEnabled ? 1.0 : 0.45)
            .animation(GaugeMotion.press(reduceMotion), value: pressed)
            .animation(GaugeMotion.hover(reduceMotion), value: hovered)
            .onHover { isHovered = $0 }
            .focusEffectDisabled()
    }
}

// MARK: - Page & Section Headers

struct SettingsPageHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ObservedObject private var langStore = AppLanguageStore.shared

    init(_ title: String, subtitle: String? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(L10n.tr(title, lang: langStore.language)).settingsTitle()
                if let subtitle, !subtitle.isEmpty {
                    Text(L10n.tr(subtitle, lang: langStore.language))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.top, 22)
        .padding(.bottom, 14)
    }
}

extension SettingsPageHeader where Trailing == EmptyView {
    init(_ title: String, subtitle: String? = nil) {
        self.init(title, subtitle: subtitle) { EmptyView() }
    }
}

struct SettingsSectionHeader<Trailing: View>: View {
    let title: String
    var topPadding: CGFloat = 18
    @ViewBuilder var trailing: () -> Trailing
    @ObservedObject private var langStore = AppLanguageStore.shared

    init(_ title: String, topPadding: CGFloat = 18, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.topPadding = topPadding
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(L10n.tr(title, lang: langStore.language))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Color.primary.opacity(0.88))
            Spacer(minLength: 8)
            trailing()
        }
        .padding(.top, topPadding)
        .padding(.bottom, 8)
        .padding(.horizontal, 2)
    }
}

extension SettingsSectionHeader where Trailing == EmptyView {
    init(_ title: String, topPadding: CGFloat = 18) {
        self.init(title, topPadding: topPadding) { EmptyView() }
    }
}

// MARK: - Deterministic Hit-Tested Plate Rows (Zero Dead Space, Zero Double-Trigger)

struct SettingsRule<Actions: View>: View {
    let title: String
    let hint: String?
    var horizontalPadding: CGFloat = 17
    let actions: Actions
    @ObservedObject private var langStore = AppLanguageStore.shared

    init(_ title: String, hint: String? = nil, horizontalPadding: CGFloat = 17, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.hint = hint
        self.horizontalPadding = horizontalPadding
        self.actions = actions()
    }

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2.5) {
                Text(L10n.tr(title, lang: langStore.language)).font(.system(size: 13.5))
                if let hint {
                    Text(L10n.tr(hint, lang: langStore.language)).font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, horizontalPadding)
        .frame(minHeight: hint == nil ? 46 : 58)
        .contentShape(Rectangle())
    }
}

/// Single-action switch row: clicking the title or middle whitespace toggles `value` once via an
/// adjacent sibling `Button`, while clicking/dragging the right `NSSwitch` operates natively once.
struct SettingsToggleRule: View {
    let title: String
    let hint: String?
    @Binding var value: Bool
    @ObservedObject private var langStore = AppLanguageStore.shared
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ title: String, hint: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.hint = hint
        self._value = isOn
    }

    var body: some View {
        let minH: CGFloat = hint == nil ? 46 : 58
        let locTitle = L10n.tr(title, lang: langStore.language)
        HStack(spacing: 0) {
            Button {
                guard isEnabled else { return }
                value.toggle()
            } label: {
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(locTitle)
                            .font(.system(size: 13.5))
                            .foregroundStyle(.primary)
                        if let hint {
                            Text(L10n.tr(hint, lang: langStore.language))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                }
                .padding(.leading, 17)
                .padding(.trailing, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, minHeight: minH, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsRowPressFeedbackStyle(reduceMotion: reduceMotion))
            .focusEffectDisabled()
            .accessibilityHidden(true)

            SettingsSwitch(locTitle, $value)
                .padding(.trailing, 17)
                .frame(minHeight: minH)
                .contentShape(Rectangle())
        }
        .opacity(isEnabled ? 1.0 : 0.48)
        .settingsInteractiveRow()
    }
}

/// Single-action navigation or command row: the entire row (title + middle blank + trailing affordance)
/// is one clear hit region with hover & press feedback.
struct SettingsJumpRule<Trailing: View>: View {
    let title: String
    let hint: String?
    let action: () -> Void
    @ViewBuilder let trailing: () -> Trailing

    @ObservedObject private var langStore = AppLanguageStore.shared
    @Environment(\.isEnabled) private var isEnabled

    init(
        _ title: String,
        hint: String? = nil,
        action: @escaping () -> Void,
        @ViewBuilder trailing: @escaping () -> Trailing
    ) {
        self.title = title
        self.hint = hint
        self.action = action
        self.trailing = trailing
    }

    init(
        _ title: String,
        hint: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        action: @escaping () -> Void
    ) {
        self.init(title, hint: hint, action: action, trailing: trailing)
    }

    var body: some View {
        let minH: CGFloat = hint == nil ? 46 : 58
        Button(action: action) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(L10n.tr(title, lang: langStore.language))
                        .font(.system(size: 13.5))
                        .foregroundStyle(.primary)
                    if let hint {
                        Text(L10n.tr(hint, lang: langStore.language))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 17)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: minH, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(SettingsJumpRowButtonStyle())
        .focusEffectDisabled()
        .opacity(isEnabled ? 1.0 : 0.48)
    }
}

private struct SettingsJumpRowButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init() {}

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        configuration.label
            .opacity(pressed ? 0.84 : 1.0)
            .animation(GaugeMotion.press(reduceMotion), value: pressed)
            .settingsInteractiveRow(isPressed: pressed)
    }
}

/// Two-zone row: left + middle blank + status jumps to a detail editor (e.g. Appearance -> Dock),
/// while the right switch toggles independently with a visible vertical separator between zones.
struct SettingsSplitToggleRule: View {
    let title: String
    let valueLabel: String
    var symbolName: String? = nil
    @Binding var isOn: Bool
    let onOpen: () -> Void

    @ObservedObject private var langStore = AppLanguageStore.shared
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isJumpHovered = false

    init(
        title: String,
        valueLabel: String,
        symbolName: String? = nil,
        isOn: Binding<Bool>,
        onOpen: @escaping () -> Void
    ) {
        self.title = title
        self.valueLabel = valueLabel
        self.symbolName = symbolName
        self._isOn = isOn
        self.onOpen = onOpen
    }

    var body: some View {
        let jumpHovered = isEnabled && isJumpHovered
        let locTitle = L10n.tr(title, lang: langStore.language)
        HStack(spacing: 0) {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Text(locTitle)
                        .font(.system(size: 13.5))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 8)
                    HStack(spacing: 5) {
                        if let symbolName {
                            if symbolName == "弧" {
                                Image(systemName: "circle.tophalf.filled")
                                    .font(.system(size: 11.5, weight: .medium))
                            } else {
                                Image(systemName: symbolName)
                                    .font(.system(size: 11.5, weight: .medium))
                            }
                        }
                        Text(valueLabel)
                            .font(.system(size: 12.5))
                            .lineLimit(1)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                            .animation(GaugeMotion.value(reduceMotion), value: valueLabel)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(jumpHovered ? .secondary : .tertiary)
                            .offset(x: jumpHovered && !reduceMotion ? 1.0 : 0.0)
                    }
                    .foregroundStyle(jumpHovered ? .primary : .secondary)
                    .animation(GaugeMotion.hover(reduceMotion), value: jumpHovered)
                }
                .padding(.leading, 17)
                .padding(.trailing, 12)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsRowPressFeedbackStyle(reduceMotion: reduceMotion))
            .focusEffectDisabled()
            .onHover { isJumpHovered = $0 }
            .accessibilityLabel("\(title)，当前样式 \(valueLabel)，点击调整样式")

            Divider()
                .frame(height: 18)
                .opacity(0.42)

            SettingsSwitch("显示\(title)", $isOn)
                .padding(.leading, 12)
                .padding(.trailing, 17)
                .frame(minHeight: 46)
                .contentShape(Rectangle())
        }
        .opacity(isEnabled ? 1.0 : 0.48)
        .settingsInteractiveRow()
    }
}

struct SettingsRowPressFeedbackStyle: ButtonStyle {
    let reduceMotion: Bool
    @Environment(\.isEnabled) private var isEnabled

    init(reduceMotion: Bool) {
        self.reduceMotion = reduceMotion
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed && isEnabled
        configuration.label
            .opacity(pressed ? 0.78 : 1.0)
            .animation(GaugeMotion.press(reduceMotion), value: pressed)
    }
}

struct SettingsSwitch: View {
    let title: String
    @Binding var value: Bool

    init(_ title: String, _ binding: Binding<Bool>) {
        self.title = title
        _value = binding
    }

    var body: some View {
        Toggle(title, isOn: $value)
            .toggleStyle(.switch)
            .labelsHidden()
            .fixedSize()
            .focusEffectDisabled()
            .accessibilityLabel(title)
    }
}

struct SettingsIcon: View {
    let id: AgentID
    let size: CGFloat
    @ObservedObject private var codexIcons = CodexDockIcons.shared

    var body: some View {
        Group {
            if let image = AppIconCache.icon(for: id) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous)
                    .fill(Color(nsColor: id.defaultAccentColor).opacity(0.30))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
