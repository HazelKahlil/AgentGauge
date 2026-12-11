import AgentGaugeCore
import AppKit
import ImageIO
import SwiftUI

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

// MARK: - Static App Icon Cache (Never queries NSWorkspace during body renders)

@MainActor
enum AppIconCache {
    private static var cache: [AgentID: NSImage] = [:]
    private static var checked: Set<AgentID> = []
    private static var didPrewarm = false

    /// Pre-decodes all 90 bundled brand icons off-main-thread on launch so opening the 90-service
    /// catalog or scrolling the menu bar list has 0ms PNG decoding & 0ms disk I/O stalls.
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
                for (id, img) in decoded where !checked.contains(id) {
                    // Only pre-seed cache for agents without a real installed macOS app icon override
                    if id.bundleIdentifiers.isEmpty && id != .cursor && id != .grokbot {
                        checked.insert(id)
                        cache[id] = img
                    } else if cache[id] == nil {
                        cache[id] = img
                    }
                }
            }
        }
    }

    static func icon(for agentID: AgentID) -> NSImage? {
        if agentID == .codex, let app = agentID.installedAppURL {
            return CodexDockIcons.shared.image(for: app)
        }
        if checked.contains(agentID) {
            return cache[agentID]
        }
        checked.insert(agentID)

        // 1. Prefer real installed macOS app icon when present
        if let appURL = agentID.installedAppURL {
            let img = NSWorkspace.shared.icon(forFile: appURL.path)
            cache[agentID] = img
            return img
        }

        // 2. Return pre-warmed bundled icon if already decoded in background
        if let prewarmed = cache[agentID] {
            return prewarmed
        }

        // 3. Fall back to bundled high-res squircle brand icon for uninstalled agents
        if let bundledURL = Bundle.main.url(forResource: agentID.rawValue, withExtension: "png", subdirectory: "AgentIcons"),
           let img = NSImage(contentsOf: bundledURL) {
            cache[agentID] = img
            return img
        }

        return nil
    }
}

// MARK: - Soft-Rounded Apple Native Glass Surfaces (18pt Continuous Pill-Round Cards + macOS 26 Liquid Glass)

private struct SoftRoundedGlassSurfaceModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                colorScheme == .dark ? Color.white.opacity(0.08) : Color.white.opacity(0.46),
                in: shape
            )
            .overlay(
                shape.strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.14) : Color.white.opacity(0.68),
                    lineWidth: 0.75
                )
            )
            .overlay(
                shape.strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06), lineWidth: 0.5)
            )
            .clipShape(shape)
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.055),
                radius: 5,
                x: 0,
                y: 1.5
            )
    }
}

private extension View {
    /// Soft-rounded 18pt continuous frosted surface sitting over the window's behind-window VisualEffectBackdrop.
    @ViewBuilder
    func nativeGlassSurface(cornerRadius: CGFloat = 18) -> some View {
        self.modifier(SoftRoundedGlassSurfaceModifier(cornerRadius: cornerRadius))
    }

    /// Crisp zero-blur-pass capsule pill fallback for macOS 14–15 micro-buttons.
    @ViewBuilder
    func nativeGlassCapsuleButton(tint: Color? = nil) -> some View {
        self
            .contentShape(Capsule())
            .background(tint ?? Color.primary.opacity(0.065), in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.65)
            )
            .clipShape(Capsule())
    }

    /// Crisp zero-blur-pass rounded-rect for inline card & grid buttons.
    @ViewBuilder
    func nativeGlassSquareButton(cornerRadius: CGFloat = 8, tint: Color? = nil) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        self
            .contentShape(shape)
            .background(tint ?? Color.primary.opacity(0.06), in: shape)
            .overlay(
                shape.strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.65)
            )
            .clipShape(shape)
    }

    /// True macOS 26 Apple native hardware-accelerated Liquid Glass button style (`NSButton` C++/CoreAnimation layer).
    @ViewBuilder
    func appleNativeGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self
                    .buttonBorderShape(.capsule)
                    .buttonStyle(.glassProminent)
            } else {
                self
                    .buttonBorderShape(.capsule)
                    .buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
    /// Interactive macOS 26 Liquid Glass capsule surface (falls back cleanly on macOS 14–15).
    @ViewBuilder
    func interactiveLiquidGlassCapsule() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            self.nativeGlassCapsuleButton()
        }
    }

    /// Interactive macOS 26 Liquid Glass circular surface for icon buttons (0.0pt asymmetric bezel drift).
    @ViewBuilder
    func interactiveLiquidGlassCircle() -> some View {
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.interactive(), in: .circle)
        } else {
            self
                .contentShape(Circle())
                .background(Color.primary.opacity(0.065), in: Circle())
                .overlay(Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.65))
                .clipShape(Circle())
        }
    }
}

// MARK: - 120Hz Liquid Glass Drag + Calm Hover-Pill Segment (Liquid Glass While Moving, Hover Pill At Rest)

private struct SmoothCapsuleSegment<Value: Hashable>: View {
    struct Option {
        let title: String
        let value: Value
    }

    private struct SegmentDragState: Equatable {
        var progress: CGFloat? = nil
        var originProgress: CGFloat? = nil
        var cancelledVertically = false
    }

    let options: [Option]
    @Binding var selection: Value
    let width: CGFloat
    var height: CGFloat = 25
    var accessibilityTitle: String = ""

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @GestureState private var dragState = SegmentDragState()
    @State private var hoveredIndex: Int? = nil
    @State private var isClickGliding = false
    @State private var glideToken: UInt64 = 0

    var body: some View {
        if options.isEmpty {
            EmptyView()
        } else {
            segmentBody
        }
    }

    private var segmentBody: some View {
        let count = options.count
        let inset: CGFloat = 2.5
        let innerW = max(1, width - inset * 2)
        let itemW = innerW / CGFloat(count)
        let selectedIdx = options.firstIndex(where: { $0.value == selection }) ?? 0
        let isTrackingDrag = (dragState.progress != nil && !dragState.cancelledVertically)
        let isMovingGlass = isTrackingDrag || isClickGliding
        let activeProgress = isTrackingDrag ? (dragState.progress ?? CGFloat(selectedIdx)) : CGFloat(selectedIdx)
        let highlightedIdx = Int(round(max(0, min(CGFloat(count - 1), activeProgress))))

        return ZStack(alignment: .leading) {
            Capsule()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.055))
                .overlay(
                    Capsule()
                        .strokeBorder(Color.primary.opacity(0.085), lineWidth: 0.6)
                )

            if !isMovingGlass, let hoveredIndex, hoveredIndex != selectedIdx, options.indices.contains(hoveredIndex) {
                Capsule()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.055 : 0.04))
                    .frame(width: itemW, height: height - inset * 2)
                    .offset(x: inset + CGFloat(hoveredIndex) * itemW)
            }

            segmentThumb(isMoving: isMovingGlass)
                .frame(width: itemW, height: height - inset * 2)
                .scaleEffect(
                    x: (isMovingGlass && !reduceMotion) ? 1.025 : 1.0,
                    y: (isMovingGlass && !reduceMotion) ? 1.07 : 1.0
                )
                .offset(x: inset + activeProgress * itemW)
                .animation(
                    (isTrackingDrag || reduceMotion) ? nil : .snappy(duration: 0.20, extraBounce: 0),
                    value: activeProgress
                )
                .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: isMovingGlass)

            HStack(spacing: 0) {
                ForEach(Array(options.enumerated()), id: \.offset) { idx, opt in
                    let isSelected = (idx == highlightedIdx)
                    ZStack {
                        Text(opt.title)
                            .font(.system(size: 11, weight: .semibold))
                            .opacity(isSelected ? 1 : 0)
                            .foregroundStyle(Color.primary)
                            .lineLimit(1)
                        Text(opt.title)
                            .font(.system(size: 11, weight: .medium))
                            .opacity(isSelected ? 0 : 1)
                            .foregroundStyle(Color.secondary)
                            .lineLimit(1)
                    }
                    .frame(width: itemW, height: height)
                }
            }
            .padding(.horizontal, inset)
            .allowsHitTesting(false)
        }
        .frame(width: width, height: height)
        .contentShape(Capsule())
        .onContinuousHover { phase in
            switch phase {
            case .active(let pt):
                let idx = Int(floor((pt.x - inset) / itemW))
                hoveredIndex = options.indices.contains(idx) ? idx : nil
            case .ended:
                hoveredIndex = nil
            }
        }
        .gesture(
            DragGesture(minimumDistance: 0)
                .updating($dragState) { value, state, _ in
                    if abs(value.location.y - height * 0.5) > 34 {
                        state.cancelledVertically = true
                        state.progress = nil
                        return
                    }
                    state.cancelledVertically = false
                    let dx = value.translation.width
                    guard abs(dx) > 1.5 || state.progress != nil else { return }
                    if state.originProgress == nil {
                        let startIdx = Int(floor((value.startLocation.x - inset) / itemW))
                        if startIdx == selectedIdx {
                            state.originProgress = CGFloat(selectedIdx)
                        } else {
                            let direct = (value.location.x - inset) / itemW - 0.5
                            state.originProgress = max(0, min(CGFloat(count - 1), direct)) - (dx / itemW)
                        }
                    }
                    let origin = state.originProgress ?? CGFloat(selectedIdx)
                    state.progress = max(0, min(CGFloat(count - 1), origin + dx / itemW))
                }
                .onEnded { value in
                    guard abs(value.location.y - height * 0.5) <= 34 else { return }
                    let wasDragging = abs(value.translation.width) > 3
                    let targetIdx: Int
                    if !wasDragging {
                        let tapped = Int(floor((value.location.x - inset) / itemW))
                        targetIdx = max(0, min(count - 1, tapped))
                    } else {
                        let startIdx = Int(floor((value.startLocation.x - inset) / itemW))
                        let origin: CGFloat
                        if startIdx == selectedIdx {
                            origin = CGFloat(selectedIdx)
                        } else {
                            let direct = (value.location.x - inset) / itemW - 0.5
                            origin = max(0, min(CGFloat(count - 1), direct))
                        }
                        let velocityAssist = (value.predictedEndTranslation.width - value.translation.width) * 0.16
                        let projected = (startIdx == selectedIdx)
                            ? (origin + (value.translation.width + velocityAssist) / itemW)
                            : (origin + velocityAssist / itemW)
                        targetIdx = Int(round(max(0, min(CGFloat(count - 1), projected))))
                    }
                    guard options.indices.contains(targetIdx), selection != options[targetIdx].value else { return }
                    commitSelectionWithGlassGlide(to: options[targetIdx].value)
                }
        )
        .focusable()
        .focusEffectDisabled()
        .onMoveCommand { direction in
            let nextIdx: Int
            switch direction {
            case .left: nextIdx = max(0, selectedIdx - 1)
            case .right: nextIdx = min(count - 1, selectedIdx + 1)
            default: return
            }
            if selection != options[nextIdx].value {
                commitSelectionWithGlassGlide(to: options[nextIdx].value)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue(options[selectedIdx].title)
        .accessibilityAdjustableAction { direction in
            let nextIdx: Int
            switch direction {
            case .increment: nextIdx = min(count - 1, selectedIdx + 1)
            case .decrement: nextIdx = max(0, selectedIdx - 1)
            @unknown default: return
            }
            if selection != options[nextIdx].value {
                commitSelectionWithGlassGlide(to: options[nextIdx].value)
            }
        }
    }

    private func commitSelectionWithGlassGlide(to newValue: Value) {
        if reduceMotion {
            selection = newValue
            return
        }
        glideToken &+= 1
        let tok = glideToken
        isClickGliding = true
        withAnimation(.snappy(duration: 0.20, extraBounce: 0)) {
            selection = newValue
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.21) {
            if glideToken == tok {
                isClickGliding = false
            }
        }
    }

    @ViewBuilder
    private func segmentThumb(isMoving: Bool) -> some View {
        if isMoving {
            if #available(macOS 26.0, *) {
                Capsule()
                    .fill(Color.white.opacity(colorScheme == .dark ? 0.14 : 0.30))
                    .glassEffect(.regular.interactive(), in: .capsule)
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.12), radius: 3.5, x: 0, y: 1.2)
            } else {
                Capsule()
                    .fill(colorScheme == .dark ? Color.white.opacity(0.24) : Color.white.opacity(0.95))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.55), lineWidth: 0.8))
                    .shadow(color: Color.black.opacity(0.14), radius: 3, x: 0, y: 1)
            }
        } else {
            Capsule()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.145 : 0.088))
                .overlay(
                    Capsule()
                        .strokeBorder(
                            colorScheme == .dark ? Color.white.opacity(0.14) : Color.primary.opacity(0.095),
                            lineWidth: 0.6
                        )
                )
        }
    }
}

// MARK: - Deterministic Window Metrics (436pt Compact Target + 18pt Soft-Rounded Geometry)

enum SettingsWindowMetrics {
    static let width: CGFloat = 436
    static let outerMargin: CGFloat = 14
    static let concentricCornerRadius: CGFloat = 18
    static let headerActionsWidth: CGFloat = 108
    static let preferenceControlWidth: CGFloat = 186
    static let baseHeight: CGFloat = 590
    static let permissionExtraHeight: CGFloat = 45
    static let updateBannerExtraHeight: CGFloat = 44

    static func height(accessibilityTrusted: Bool, hasUpdateBanner: Bool = false) -> CGFloat {
        var h = baseHeight
        if !accessibilityTrusted { h += permissionExtraHeight }
        if hasUpdateBanner { h += updateBannerExtraHeight }
        return h
    }
}

// MARK: - Main Settings View

struct SettingsWindowView: View {
    @ObservedObject var store = AgentGaugeStore.shared
    @ObservedObject var updater = UpdateManager.shared
    @ObservedObject var iconStore = MenuBarIconStore.shared
    @State private var isLogsExpanded = false
    @AppStorage("AgentGauge.didUseColorWheel.v2") private var didUseColorWheel = false
    @State private var showCatalog = false
    @State private var showBadgeStudio = false
    @State private var showMenuBarIconPicker = false
    @State private var showMonitoringSheet = false
    @State private var showUpdatePopover = false
    @State private var isSelectBarHovered = false
    @State private var isBadgeTriggerHovered = false
    @State private var isMenuBarIconTriggerHovered = false
    @State private var isVersionPillHovered = false
    var onHeightChange: ((CGFloat) -> Void)?
    var onOpenTokenSpend: (() -> Void)? = nil

    private var currentHeight: CGFloat {
        SettingsWindowMetrics.height(
            accessibilityTrusted: store.accessibilityTrusted,
            hasUpdateBanner: updater.state.hasUnreadUpdate
        )
    }

    var body: some View {
        let margin = SettingsWindowMetrics.outerMargin

        ZStack(alignment: .top) {
            // Full-window backdrop extends all the way behind traffic lights (zero top clipping!)
            VisualEffectBackdrop(material: .underWindowBackground, blendingMode: .behindWindow)
                .frame(width: SettingsWindowMetrics.width, height: currentHeight)

            VStack(spacing: 8) {
                titlebarHeader

                if updater.state.hasUnreadUpdate {
                    updateAvailableCallout
                }

                if !store.accessibilityTrusted {
                    permissionCallout
                }

                // Quiet section bar with reliable first-use color wheel hint
                HStack(spacing: 6) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 20)
                        .accessibilityHidden(true)
                    Text("监控应用")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)

                    Text("\(store.enabledAgents.count) / \(AgentID.allCases.count)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.065), in: Capsule())

                    if !didUseColorWheel && store.customWaterColors.isEmpty && !store.pinnedAgents.isEmpty {
                        Text("点右侧色环可换水色")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 2)
                }
                .frame(height: 19)

                // Single-column inset-grouped list (通栏清册 · 35pt 紧凑高密) + 居中底置选择栏
                VStack(spacing: 6) {
                    if store.pinnedAgents.isEmpty {
                        VStack(spacing: 6) {
                            Text("尚未选择监控应用")
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                            Button("从 \(AgentID.allCases.count) 款应用中选择") {
                                showCatalog = true
                            }
                            .controlSize(.small)
                            .appleNativeGlassButton()
                        }
                        .frame(width: 408, height: 175)
                        .nativeGlassSurface(cornerRadius: SettingsWindowMetrics.concentricCornerRadius)
                    } else {
                        ScrollView(.vertical, showsIndicators: false) {
                            VStack(spacing: 0) {
                                ForEach(Array(store.pinnedAgents.enumerated()), id: \.element) { idx, id in
                                    agentRow(id)
                                    if idx < store.pinnedAgents.count - 1 {
                                        Divider()
                                            .padding(.leading, 34)
                                            .padding(.trailing, 10)
                                            .opacity(0.45)
                                    }
                                }
                            }
                            .frame(width: 408)
                        }
                        .frame(width: 408)
                        .frame(maxHeight: 196)
                        .fixedSize(horizontal: false, vertical: store.pinnedAgents.count <= 5)
                        .nativeGlassSurface(cornerRadius: SettingsWindowMetrics.concentricCornerRadius)
                    }

                    // Centered Bottom Manage / Select Apps Bar (底置选择栏 · 水平垂直双居中)
                    Button {
                        showCatalog = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus.circle.fill")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(isSelectBarHovered ? Color.accentColor : Color.secondary)
                            Text("选择与管理监控应用（已启用 \(store.enabledAgents.count) / \(AgentID.allCases.count)）")
                                .font(.system(size: 11, weight: .medium).monospacedDigit())
                                .lineLimit(1)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .foregroundStyle(isSelectBarHovered ? Color.primary : Color.secondary)
                        .frame(width: 408, height: 28, alignment: .center)
                        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .background(
                            Color.primary.opacity(isSelectBarHovered ? 0.065 : 0.035),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    Color.primary.opacity(isSelectBarHovered ? 0.22 : 0.14),
                                    style: StrokeStyle(lineWidth: 0.75, dash: [4, 3])
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .onHover { isSelectBarHovered = $0 }
                    .help("从 \(AgentID.allCases.count) 款主流 AI / Coding Agent 中自由勾选需要 Dock 液态玻璃效果的应用")
                }
                .frame(width: 408)
                .frame(maxHeight: .infinity, alignment: .top)

                preferencesPanelWithFusedLogs
            }
            .padding(.horizontal, margin)
            .padding(.top, 31)
            .padding(.bottom, margin)
            .frame(width: SettingsWindowMetrics.width, height: currentHeight, alignment: .top)
            .disabled(isLogsExpanded)
            .accessibilityHidden(isLogsExpanded)

            // Permanent Scrim + 120Hz Pure GPU Slide-Up Console Drawer (Complete shadow & focus isolation when collapsed!)
            Color.black.opacity(isLogsExpanded ? 0.14 : 0.0)
                .padding(.top, 68)
                .frame(width: SettingsWindowMetrics.width, height: currentHeight)
                .allowsHitTesting(isLogsExpanded)
                .accessibilityHidden(true)
                .onTapGesture {
                    withAnimation(.snappy(duration: 0.25, extraBounce: 0)) {
                        isLogsExpanded = false
                    }
                }
                .animation(.easeOut(duration: 0.22), value: isLogsExpanded)

            ZStack(alignment: .bottom) {
                Color.clear
                LogsSlideUpDrawer(isExpanded: $isLogsExpanded)
                    .padding(.horizontal, margin)
                    .padding(.bottom, margin)
                    .offset(y: isLogsExpanded ? 0 : 380)
                    .opacity(isLogsExpanded ? 1.0 : 0.0)
                    .allowsHitTesting(isLogsExpanded)
                    .disabled(!isLogsExpanded)
                    .accessibilityHidden(!isLogsExpanded)
            }
            .frame(width: SettingsWindowMetrics.width, height: currentHeight, alignment: .bottom)
            .clipped()
            .allowsHitTesting(isLogsExpanded)
        }
        .frame(width: SettingsWindowMetrics.width, height: currentHeight, alignment: .top)
        .ignoresSafeArea()
        .sheet(isPresented: $showCatalog) {
            AgentCatalogSheet(store: store, isPresented: $showCatalog)
        }
        .sheet(isPresented: $showBadgeStudio) {
            BadgeCustomizationSheet(store: store, isPresented: $showBadgeStudio)
        }
        .sheet(isPresented: $showMonitoringSheet) {
            MonitoringPreferencesSheet(store: store, isPresented: $showMonitoringSheet)
        }
        .onReceive(NotificationCenter.default.publisher(for: .agentGaugeOpenMenuBarIconPicker)) { _ in
            showMenuBarIconPicker = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .agentGaugeOpenUpdateInspector)) { _ in
            showUpdatePopover = true
        }
        .onAppear {
            onHeightChange?(currentHeight)
            if CommandLine.arguments.contains("--promo-badge-studio") {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                    showBadgeStudio = true
                }
            }
        }
        .onChange(of: currentHeight) { _, newHeight in
            onHeightChange?(newHeight)
        }
    }

    private func agentRow(_ agentID: AgentID) -> some View {
        let wc = store.waterColor(for: agentID)
        return AgentListRow(
            agentID: agentID,
            isEnabled: store.enabledAgents.contains(agentID),
            snapshot: store.snapshots[agentID],
            isProbing: store.isFetchingFirstSnapshot(for: agentID) || store.refreshingAgents.contains(agentID),
            showPercentageSign: store.showPercentageSign,
            waterColor: wc,
            waterColorHex: wc.srgbHexString,
            isCustomColor: store.customWaterColors[agentID] != nil,
            hasPreferredWeb: store.hasPreferredWebOverride(for: agentID),
            numberColorMode: store.numberColorMode,
            onToggle: { enabled in
                store.toggleAgent(agentID, enabled: enabled)
            },
            onRefresh: {
                Task { await store.refresh(agentID: agentID, forceWebProbe: true, allowKeychainPrompt: true) }
            },
            onLogin: {
                store.openWebLogin(for: agentID)
            },
            onRestoreLocal: store.hasPreferredWebOverride(for: agentID) ? {
                store.restoreLocalAutoDetection(for: agentID)
            } : nil,
            onOpenColor: {
                if !didUseColorWheel {
                    DispatchQueue.main.async {
                        didUseColorWheel = true
                    }
                }
            },
            onColorChange: { hex in
                didUseColorWheel = true
                store.setCustomWaterColor(hex, for: agentID)
            }
        )
        .equatable()
    }

    // MARK: - Header ('AgentGauge · v1.4.0' Static Centered After Title + Right '运行中' & Centered Refresh)

    private var titlebarHeader: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(alignment: .center, spacing: 5.5) {
                Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage ?? NSImage())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 26, height: 26)

                Text("AgentGauge")
                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))

                Text("·")
                    .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)

                Button {
                    showUpdatePopover.toggle()
                    if case .idle = updater.state {
                        Task { await updater.checkForUpdates(userInitiated: true) }
                    }
                } label: {
                    versionUpdatePillContent
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { isVersionPillHovered = $0 }
                .help(versionUpdateHelpText)
                .popover(isPresented: $showUpdatePopover, arrowEdge: .bottom) {
                    UpdateInspectorPopover(updater: updater)
                }
            }

            Spacer()

            HStack(alignment: .center, spacing: 6) {
                Button {
                    store.isMasterEnabled.toggle()
                } label: {
                    HStack(alignment: .center, spacing: 5) {
                        Circle()
                            .fill(statusDotColor)
                            .frame(width: 6.5, height: 6.5)

                        Text(statusLabelText)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(store.isMasterEnabled ? Color.primary : Color.secondary)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .interactiveLiquidGlassCapsule()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .help(statusHelpText)

                // 24x24 circular Liquid Glass refresh button aligned dead-center with '运行中'
                Button {
                    Task { await store.refreshAll(forceWebProbe: true) }
                } label: {
                    ZStack {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.primary)
                            .opacity(store.isRefreshing ? 0 : 1)
                        if store.isRefreshing {
                            ProgressView()
                                .controlSize(.mini)
                                .scaleEffect(0.72)
                        }
                    }
                    .frame(width: 24, height: 24, alignment: .center)
                    .interactiveLiquidGlassCircle()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .disabled(store.isRefreshing)
                .accessibilityLabel("立即刷新全部额度")
                .help("立即刷新全部额度")
            }
        }
        .frame(height: 28)
    }

    private var statusDotColor: Color {
        if !store.accessibilityTrusted {
            return .orange
        }
        return store.isMasterEnabled ? .green : .secondary.opacity(0.55)
    }

    private var statusLabelText: String {
        if !store.accessibilityTrusted {
            return "待授权"
        }
        return store.isMasterEnabled ? "运行中" : "已暂停"
    }

    private var statusHelpText: String {
        if !store.accessibilityTrusted {
            return "等待授予辅助功能权限"
        }
        return store.isMasterEnabled
            ? "实时感应就绪：鼠标悬停 Dock 图标即可显示液态水位，移开恢复原生"
            : "已暂停：所有 Dock 图标保持原生"
    }

    // MARK: - Prominent Version & Check-Update Pill + Update Banner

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
                Text("可更新")
                    .font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 7.5)
            .frame(height: 21)
            .background(Color.accentColor.opacity(isVersionPillHovered ? 0.22 : 0.14), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.accentColor.opacity(0.45), lineWidth: 0.75))
            .fixedSize()

        case .checking:
            HStack(spacing: 4.5) {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.66)
                Text("检查中")
                    .font(.system(size: 10.5, weight: .medium))
            }
            .foregroundStyle(.secondary)
            .padding(.horizontal, 7.5)
            .frame(height: 21)
            .background(Color.primary.opacity(0.065), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.11), lineWidth: 0.65))
            .fixedSize()

        case .downloading(_, let progress):
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 10, weight: .semibold))
                Text("\(Int(round(progress * 100)))%")
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
            }
            .foregroundStyle(Color.accentColor)
            .padding(.horizontal, 7.5)
            .frame(height: 21)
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
            .padding(.horizontal, 7.5)
            .frame(height: 21)
            .background(Color.accentColor.opacity(0.14), in: Capsule())
            .fixedSize()

        default:
            HStack(spacing: 4) {
                Text("v\(updater.currentVersion)")
                    .font(.system(size: 11, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(isVersionPillHovered ? Color.primary : Color.secondary)
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isVersionPillHovered ? Color.accentColor : Color.secondary.opacity(0.8))
            }
            .padding(.horizontal, 7.5)
            .frame(height: 21)
            .background(Color.primary.opacity(isVersionPillHovered ? 0.10 : 0.055), in: Capsule())
            .overlay(
                Capsule().strokeBorder(
                    isVersionPillHovered ? Color.accentColor.opacity(0.35) : Color.primary.opacity(0.10),
                    lineWidth: 0.65
                )
            )
            .fixedSize()
        }
    }

    private var versionUpdateHelpText: String {
        switch updater.state {
        case .available(let m):
            return "发现新版本 v\(m.version)，点击查看更新详情并一键覆盖升级"
        case .checking:
            return "正在检查远程版本更新…"
        default:
            return "当前版本 v\(updater.currentVersion) · 点击检查更新（也可在左上角 AgentGauge 菜单中检查）"
        }
    }

    @ViewBuilder
    private var updateAvailableCallout: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.accentColor)

            switch updater.state {
            case .available(let m):
                VStack(alignment: .leading, spacing: 1) {
                    Text("发现新版本 v\(m.version)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                    if let title = m.title, !title.isEmpty {
                        Text(title)
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                Button {
                    showUpdatePopover = true
                } label: {
                    Text("详情")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .nativeGlassSquareButton(cornerRadius: 7)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Button {
                    Task { await updater.installUpdate(m) }
                } label: {
                    Text("一键更新")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

            case .downloading(let m, let progress):
                Text("正在下载 v\(m.version)… \(Int(round(progress * 100)))%")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .lineLimit(1)
                Spacer(minLength: 6)
                ProgressView(value: progress)
                    .progressViewStyle(.linear)
                    .frame(width: 110)

            case .installing(let m):
                Text("正在验签并原子升级至 v\(m.version)…")
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 6)
                ProgressView()
                    .controlSize(.mini)

            case .failed(let msg, let retryable):
                Text(msg)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let m = retryable {
                    Button {
                        Task { await updater.installUpdate(m) }
                    } label: {
                        Text("重试")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .nativeGlassSquareButton(cornerRadius: 7, tint: Color.orange.opacity(0.18))
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }

            default:
                EmptyView()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 0.8)
        )
    }

    // MARK: - Permission Callout

    private var permissionCallout: some View {
        HStack(spacing: 8) {
            Image(systemName: "hand.raised.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)

            Text("需要「辅助功能」权限以感应 Dock 悬停")
                .font(.system(size: 11.5, weight: .medium))
                .lineLimit(1)

            Spacer()

            Button {
                store.requestAccessibility()
            } label: {
                Text("去授权")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
                    .frame(width: 52, height: 22)
                    .nativeGlassSquareButton(cornerRadius: 7, tint: Color.orange.opacity(0.18))
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .help("在 系统设置 → 隐私与安全性 → 辅助功能 中勾选 AgentGauge")
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .nativeGlassSurface(cornerRadius: 12)
    }

    // MARK: - Native Preferences Panel + Fused Logs Footer (悬停详情 -> 图标余量 -> 开机自启 -> 百分号 % -> 监控预警 -> 运行日志)

    private var preferencesPanelWithFusedLogs: some View {
        let launchBinding = Binding<Bool>(
            get: { store.launchAtLogin },
            set: { store.toggleLaunchAtLogin($0) }
        )

        return VStack(spacing: 0) {
            // 1. 悬停详情
            HStack(alignment: .center) {
                Text("悬停详情")
                    .font(.system(size: 12))
                    .help("控制鼠标移到 Dock 图标上时，图标上方是否显示详细额度小框（支持点击与丝滑拖拽切换）")
                Spacer()
                SmoothCapsuleSegment(
                    options: [
                        .init(title: "多模型", value: TooltipDetailMode.multiModel),
                        .init(title: "仅主额度", value: TooltipDetailMode.primaryOnly),
                        .init(title: "关闭", value: TooltipDetailMode.off)
                    ],
                    selection: $store.tooltipDetailMode,
                    width: SettingsWindowMetrics.preferenceControlWidth,
                    height: 24,
                    accessibilityTitle: "悬停详情"
                )
            }
            .padding(.horizontal, 12)
            .frame(height: 33)

            Divider().padding(.leading, 12).opacity(0.42)

            // 2. 图标余量 (Left-aligned to '多模型' at 186pt width, compact '样式 | ⚙ 设置' + Apple Native Switch)
            HStack(alignment: .center, spacing: 8) {
                Text("图标余量")
                    .font(.system(size: 12))
                    .fixedSize()
                    .help("开关 Dock 图标内部的余量展示，点击右侧胶囊可调整 11 种样式、色调反转与缩放大小")

                Spacer(minLength: 6)

                HStack(alignment: .center, spacing: 6) {
                    let style = store.badgeStyle
                    Button {
                        showBadgeStudio = true
                    } label: {
                        HStack(alignment: .center, spacing: 5) {
                            HStack(alignment: .center, spacing: 3.5) {
                                Image(systemName: style.symbolName)
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(store.showDockBadge ? Color.accentColor : Color.secondary)
                                Text(style.shortTitle)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(store.showDockBadge ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                            }
                            .frame(maxWidth: .infinity, alignment: .center)

                            Rectangle()
                                .fill(Color.primary.opacity(0.18))
                                .frame(width: 1, height: 9.5)

                            HStack(alignment: .center, spacing: 2.5) {
                                Image(systemName: "gearshape.fill")
                                    .font(.system(size: 9, weight: .medium))
                                Text("设置")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isBadgeTriggerHovered ? Color.primary : Color.secondary)
                            .fixedSize()
                        }
                        .padding(.horizontal, 8)
                        .frame(maxWidth: .infinity)
                        .frame(height: 23)
                        .contentShape(Capsule())
                        .interactiveLiquidGlassCapsule()
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .onHover { isBadgeTriggerHovered = $0 }
                    .accessibilityLabel("图标余量样式：\(style.shortTitle)，点击打开设置")
                    .help("点击打开图标余量工作台（11 种样式 · 智能反转 · 缩放比例）")

                    Toggle("显示图标余量", isOn: $store.showDockBadge)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .fixedSize()
                        .focusEffectDisabled()
                        .help("开启或关闭 Dock 图标内的余量展示")
                }
                .frame(width: SettingsWindowMetrics.preferenceControlWidth, alignment: .trailing)
            }
            .padding(.horizontal, 12)
            .frame(height: 33)

            Divider().padding(.leading, 12).opacity(0.42)

            // 2.5. 菜单栏图标（60 款精选矢量微标 + 默认液位 + 自定义导入，右键顶部图标也可秒切）
            HStack(alignment: .center, spacing: 8) {
                Text("菜单栏图标")
                    .font(.system(size: 12))
                    .fixedSize()
                    .help("自定义顶部菜单栏图标（内置 60 款精选矢量微标与默认液位，支持自定义导入，也可直接右键顶部菜单栏图标快捷切换）")

                Spacer(minLength: 6)

                Button {
                    showMenuBarIconPicker = true
                } label: {
                    HStack(alignment: .center, spacing: 5) {
                        HStack(alignment: .center, spacing: 5) {
                            let previewImg = iconStore.image(pointSize: 14)
                            Image(nsImage: previewImg)
                                .renderingMode(previewImg.isTemplate ? .template : .original)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .foregroundStyle(Color.primary)
                                .frame(width: 14, height: 14)
                            Text(iconStore.currentSelectionTitle)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(Color.primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity, alignment: .center)

                        Rectangle()
                            .fill(Color.primary.opacity(0.18))
                            .frame(width: 1, height: 9.5)

                        HStack(alignment: .center, spacing: 2.5) {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 9, weight: .medium))
                            Text("更换")
                                .font(.system(size: 10.5, weight: .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isMenuBarIconTriggerHovered ? Color.primary : Color.secondary)
                        .fixedSize()
                    }
                    .padding(.horizontal, 9)
                    .frame(width: SettingsWindowMetrics.preferenceControlWidth, height: 23)
                    .contentShape(Capsule())
                    .interactiveLiquidGlassCapsule()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { isMenuBarIconTriggerHovered = $0 }
                .accessibilityLabel("菜单栏图标：\(iconStore.currentSelectionTitle)，点击更换")
                .help("点击在侧边展开 60 款精选矢量菜单栏图标库或导入自定义图标（右键顶部菜单栏图标亦可直接选择）")
                .popover(isPresented: $showMenuBarIconPicker, arrowEdge: .trailing) {
                    MenuBarIconPickerSheet(iconStore: iconStore, isPresented: $showMenuBarIconPicker)
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 33)

            Divider().padding(.leading, 12).opacity(0.42)

            // 3. 开机自启 (Moved up above 百分号 %)
            HStack(alignment: .center) {
                Text("开机自启")
                    .font(.system(size: 12))
                    .help("登录 macOS 时自动在菜单栏静默启动 AgentGauge")
                Spacer()
                Toggle("开机自启", isOn: launchBinding)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                    .focusEffectDisabled()
            }
            .padding(.horizontal, 12)
            .frame(height: 33)

            Divider().padding(.leading, 12).opacity(0.42)

            // 4. 百分号 %
            HStack(alignment: .center) {
                Text("百分号 %")
                    .font(.system(size: 12))
                    .help("开启后数字右侧附带紧凑百分号 %，也可随时关闭只显示纯数字")
                Spacer()
                Toggle("百分号", isOn: $store.showPercentageSign)
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                    .focusEffectDisabled()
            }
            .padding(.horizontal, 12)
            .frame(height: 33)

            Divider().padding(.leading, 12).opacity(0.42)

            // 5. 监控预警与自动化（速率预测 · 可选通知 · --json CLI）
            HStack(alignment: .center) {
                Text("监控预警")
                    .font(.system(size: 12))
                    .help("配置消耗速率预测、可选本地预警通知、官方状态监测与 --json CLI")
                Spacer()
                Button {
                    onOpenTokenSpend?()
                } label: {
                    HStack(spacing: 3) {
                        Text("Token 花费")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chart.bar.xaxis")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Button {
                    showMonitoringSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Text(store.alertSettings.enabled ? "已开启 (\(store.alertSettings.lowRemainingThresholdPercent)%)" : (store.burnRateForecastEnabled ? "速率预测" : "已关闭"))
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .nativeGlassCapsuleButton()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
            .padding(.horizontal, 12)
            .frame(height: 33)

            Divider().opacity(0.48)

            // 6. Fused Running Logs Footer (融合底座 · 收起态无 hover 杂色)
            FusedLogsFooterRow(isExpanded: $isLogsExpanded)
        }
        .nativeGlassSurface(cornerRadius: SettingsWindowMetrics.concentricCornerRadius)
    }
}

// MARK: - Fused Logs Footer Row (No Collapsed Hover) & 120Hz Silky Slide-Up Logs Drawer

private struct FusedLogsFooterRow: View {
    @ObservedObject var logger = AppLogger.shared
    @Binding var isExpanded: Bool

    var body: some View {
        Button {
            withAnimation(.snappy(duration: 0.26, extraBounce: 0)) {
                isExpanded = true
            }
        } label: {
            HStack(alignment: .center, spacing: 6.5) {
                Image(systemName: "terminal.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.secondary)

                Text("运行日志")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)

                Text("\(logger.entries.count)")
                    .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.07), in: Capsule())

                if let latest = logger.entries.last {
                    Text("\(latest.category) · \(latest.message)")
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 4)

                HStack(spacing: 3) {
                    Text("展开")
                        .font(.system(size: 10.5, weight: .medium))
                    Image(systemName: "chevron.up")
                        .font(.system(size: 9, weight: .bold))
                }
                .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(width: 408, height: 32, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help("点击从底部丝滑展开实时运行日志抽屉")
    }
}

private struct LogsSlideUpDrawer: View {
    @ObservedObject var logger = AppLogger.shared
    @Binding var isExpanded: Bool
    @State private var copied = false
    @State private var hoveredHeaderBtn: String? = nil
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let recent = logger.entries.suffix(60).reversed()
        let drawerShape = RoundedRectangle(cornerRadius: SettingsWindowMetrics.concentricCornerRadius, style: .continuous)
        let surfaceFill = colorScheme == .dark
            ? Color(red: 0.14, green: 0.15, blue: 0.17).opacity(0.97)
            : Color(red: 0.968, green: 0.974, blue: 0.985).opacity(0.98)

        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 7) {
                Button {
                    withAnimation(.snappy(duration: 0.25, extraBounce: 0)) {
                        isExpanded = false
                    }
                } label: {
                    HStack(alignment: .center, spacing: 6) {
                        Image(systemName: "terminal.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)

                        Text("运行日志")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)

                        Text("\(logger.entries.count)")
                            .font(.system(size: 9.5, weight: .bold, design: .rounded).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Color.primary.opacity(0.08), in: Capsule())

                        Spacer(minLength: 4)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 26)
                    .background(
                        (isExpanded && hoveredHeaderBtn == "title") ? Color.primary.opacity(0.055) : Color.clear,
                        in: Capsule()
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { h in if isExpanded { hoveredHeaderBtn = h ? "title" : (hoveredHeaderBtn == "title" ? nil : hoveredHeaderBtn) } }

                HStack(alignment: .center, spacing: 6) {
                    Button {
                        let text = logger.entries.map {
                            "\($0.timeString) [\($0.category)] \($0.message)"
                        }.joined(separator: "\n")
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(copied ? "已复制" : "复制")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .padding(.horizontal, 8.5)
                        .frame(height: 22)
                        .nativeGlassCapsuleButton(
                            tint: (isExpanded && hoveredHeaderBtn == "copy") ? Color.primary.opacity(0.12) : nil
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(logger.entries.isEmpty)
                    .onHover { h in if isExpanded { hoveredHeaderBtn = h ? "copy" : (hoveredHeaderBtn == "copy" ? nil : hoveredHeaderBtn) } }

                    Button {
                        logger.clear()
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "trash")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("清空")
                                .font(.system(size: 10.5, weight: .medium))
                        }
                        .padding(.horizontal, 8.5)
                        .frame(height: 22)
                        .nativeGlassCapsuleButton(
                            tint: (isExpanded && hoveredHeaderBtn == "clear") ? Color.primary.opacity(0.12) : nil
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .disabled(logger.entries.isEmpty)
                    .onHover { h in if isExpanded { hoveredHeaderBtn = h ? "clear" : (hoveredHeaderBtn == "clear" ? nil : hoveredHeaderBtn) } }

                    Button {
                        withAnimation(.snappy(duration: 0.25, extraBounce: 0)) {
                            isExpanded = false
                        }
                    } label: {
                        HStack(spacing: 3) {
                            Text("收起")
                                .font(.system(size: 10.5, weight: .semibold))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9.5, weight: .bold))
                        }
                        .foregroundStyle(hoveredHeaderBtn == "close" ? .primary : .secondary)
                        .padding(.horizontal, 8.5)
                        .frame(height: 22)
                        .nativeGlassCapsuleButton(
                            tint: (isExpanded && hoveredHeaderBtn == "close") ? Color.primary.opacity(0.12) : nil
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .onHover { h in if isExpanded { hoveredHeaderBtn = h ? "close" : (hoveredHeaderBtn == "close" ? nil : hoveredHeaderBtn) } }
                }
            }
            .padding(.horizontal, 10)
            .frame(width: 408, height: 38)

            Divider().opacity(0.42)

            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(alignment: .leading, spacing: 3) {
                    if recent.isEmpty {
                        Text("暂无运行日志")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 240)
                    } else {
                        ForEach(recent) { entry in
                            LogEntryItemRow(
                                entry: entry,
                                categoryTint: Self.categoryColor(entry.category),
                                isDrawerExpanded: isExpanded
                            )
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
            }
            .frame(width: 408, height: 294)
        }
        .frame(width: 408, height: 333)
        .background(surfaceFill, in: drawerShape)
        .overlay(
            drawerShape
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.10),
                    lineWidth: 0.85
                )
        )
        .clipShape(drawerShape)
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.36 : 0.14), radius: 10, x: 0, y: -2)
        .onChange(of: isExpanded) { _, expanded in
            if !expanded {
                hoveredHeaderBtn = nil
            }
        }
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
    let isDrawerExpanded: Bool

    @State private var isHovered = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(entry.timeString)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 50, alignment: .leading)

            Text(entry.category)
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(categoryTint)
                .padding(.horizontal, 5.5)
                .padding(.vertical, 1)
                .background(categoryTint.opacity(0.14), in: Capsule())
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Text(entry.message)
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.primary.opacity(0.88))
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(
            (isDrawerExpanded && isHovered) ? Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05) : Color.clear,
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .onHover { h in
            isHovered = isDrawerExpanded && h
        }
        .onChange(of: isDrawerExpanded) { _, expanded in
            if !expanded && isHovered { isHovered = false }
        }
    }
}

// MARK: - Single-Column Compact Inset-Grouped Row (通栏清册 · 35pt · 博朗刻度 · 居中色环微标 · 苹果液态玻璃开关)

private struct BraunTickMeter: View {
    let percent: Double
    let tint: Color

    var body: some View {
        let clamped = max(0, min(100, percent))
        let lit = clamped <= 0.05 ? 0 : max(1, Int(round(clamped / 10.0)))

        HStack(spacing: 2) {
            ForEach(0..<10, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.4, style: .continuous)
                    .fill(idx < lit ? tint : Color.primary.opacity(0.11))
                    .frame(maxWidth: .infinity)
                    .frame(height: 6.5)
            }
        }
        .frame(minWidth: 34, idealWidth: 54, maxWidth: 64)
    }
}

private struct ColorWheelSwatchDot: View {
    let accent: Color
    var isHovered: Bool = false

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

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.primary.opacity(isHovered ? 0.09 : 0.0))
                .frame(width: 21, height: 21)

            Circle()
                .fill(Self.wheelGradient)
                .frame(width: 13, height: 13)

            Circle()
                .fill(accent)
                .frame(width: 8.6, height: 8.6)
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.90), lineWidth: 0.9)
                )
        }
        .scaleEffect(isHovered ? 1.12 : 1.0)
        .animation(.easeOut(duration: 0.13), value: isHovered)
        .frame(width: 22, height: 22, alignment: .center)
        .contentShape(Circle())
    }
}

private struct AgentListRow: View, Equatable {
    @ObservedObject private var codexIcons = CodexDockIcons.shared
    let agentID: AgentID
    let isEnabled: Bool
    let snapshot: QuotaSnapshot?
    let isProbing: Bool
    let showPercentageSign: Bool
    let waterColor: NSColor
    let waterColorHex: String
    let isCustomColor: Bool
    let hasPreferredWeb: Bool
    let numberColorMode: NumberColorMode
    let onToggle: (Bool) -> Void
    let onRefresh: () -> Void
    let onLogin: () -> Void
    let onRestoreLocal: (() -> Void)?
    let onOpenColor: () -> Void
    let onColorChange: (String?) -> Void

    nonisolated static func == (lhs: AgentListRow, rhs: AgentListRow) -> Bool {
        lhs.agentID == rhs.agentID
            && lhs.isEnabled == rhs.isEnabled
            && lhs.snapshot == rhs.snapshot
            && lhs.isProbing == rhs.isProbing
            && lhs.showPercentageSign == rhs.showPercentageSign
            && lhs.waterColorHex == rhs.waterColorHex
            && lhs.isCustomColor == rhs.isCustomColor
            && lhs.hasPreferredWeb == rhs.hasPreferredWeb
            && lhs.numberColorMode == rhs.numberColorMode
    }

    @State private var showColorPopover = false
    @State private var showDetailPopover = false
    @State private var isRowHovered = false
    @State private var isColorHovered = false

    var body: some View {
        let accent = Color(nsColor: waterColor)

        HStack(alignment: .center, spacing: 6) {
            // Left Column: 18pt Icon + Untruncated Name + Original Solid Plan Pill + Working Dot
            Button {
                showDetailPopover.toggle()
            } label: {
                HStack(alignment: .center, spacing: 5) {
                    if let icon = AppIconCache.icon(for: agentID) {
                        Image(nsImage: icon)
                            .resizable()
                            .interpolation(.high)
                            .frame(width: 18, height: 18)
                    } else {
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous)
                            .fill(accent.opacity(0.25))
                            .frame(width: 18, height: 18)
                    }

                    Text(shortTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .lineLimit(1)
                        .layoutPriority(1)

                    if let planBadge = snapshot?.compactPlanBadge {
                        PlanTierBadgePill(text: planBadge, accentColor: waterColor, size: .compact)
                    }

                    if snapshot?.isWorking == true {
                        Circle()
                            .fill(.green)
                            .frame(width: 5, height: 5)
                            .help("正在工作中")
                    }

                    Spacer(minLength: 0)
                }
                .frame(width: 148, height: 35, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
            .opacity(isEnabled ? 1.0 : 0.5)
            .help(cardTooltip)
            .popover(isPresented: $showDetailPopover, arrowEdge: .bottom) {
                AgentDetailPopover(
                    agentID: agentID,
                    snapshot: snapshot,
                    showPercentageSign: showPercentageSign,
                    accent: accent,
                    waterColor: waterColor,
                    onRefresh: onRefresh,
                    onLogin: onLogin
                )
            }

            // Middle Column: Braun 10-Cell Precision Ticks + Boxed Countdown OR Error + Capsule Retry
            ZStack(alignment: .leading) {
                if !isEnabled {
                    Button {
                        showDetailPopover.toggle()
                    } label: {
                        Text("已暂停")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.tertiary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                } else if let snap = snapshot, let rem = snap.remainingPercent {
                    Button {
                        showDetailPopover.toggle()
                    } label: {
                        HStack(alignment: .center, spacing: 5) {
                            Text(snap.formattedCardValue(showPercentageSign: showPercentageSign))
                                .font(.system(size: snap.isCreditsBased ? 10.5 : 12.5, weight: .bold, design: .rounded).monospacedDigit())
                                .foregroundStyle(rem <= 15 ? Color.red : .primary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.82)
                                .layoutPriority(1)

                            BraunTickMeter(
                                percent: rem,
                                tint: rem <= 15 ? Color.red : (rem <= 30 ? Color.orange : accent)
                            )

                            Spacer(minLength: 2)

                            TimelineView(.periodic(from: .now, by: 30)) { context in
                                Text(snap.formattedCountdown(now: context.date))
                                    .font(.system(size: 9, weight: .medium, design: .monospaced).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .padding(.horizontal, 4.5)
                                    .padding(.vertical, 1.5)
                                    .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                                    )
                                    .frame(maxWidth: 64, alignment: .trailing)
                                    .fixedSize(horizontal: snap.resetsAt != nil, vertical: false)
                            }
                        }
                        .frame(maxHeight: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                } else {
                    HStack(alignment: .center, spacing: 5) {
                        let message = QuotaSnapshot.unavailableCardText(for: snapshot, isProbing: isProbing)
                        Button {
                            showDetailPopover.toggle()
                        } label: {
                            Text(message)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(snapshot?.requiresWebLogin == true ? Color.orange : Color.secondary)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .focusEffectDisabled()
                        .help(message)

                        if agentID.authKind.acceptsAPIKey || agentID.authKind.requiresGatewayURL {
                            Button {
                                showDetailPopover = true
                            } label: {
                                HStack(alignment: .center, spacing: 3) {
                                    Image(systemName: "key.fill")
                                        .font(.system(size: 8.5, weight: .semibold))
                                    Text("配置")
                                        .font(.system(size: 9.5, weight: .medium))
                                }
                                .padding(.horizontal, 7.5)
                                .frame(height: 20)
                                .interactiveLiquidGlassCapsule()
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .help("打开详情配置 API Key 或服务器地址")
                        } else if snapshot != nil, agentID.supportsBrowserLoginSync, let url = agentID.webLoginURL {
                            QuotaConnectionActions(
                                url: url,
                                needsLogin: snapshot?.requiresWebLogin == true,
                                compact: true,
                                onRefresh: onRefresh,
                                onLogin: onLogin,
                                onEmbeddedLogin: agentID.usesWebKitSessionForQuota ? { AgentGaugeStore.shared.openEmbeddedWebLogin(for: agentID) } : nil,
                                onRestoreLocal: onRestoreLocal
                            )
                            .font(.system(size: 10, weight: .medium))
                        } else {
                            Button {
                                onRefresh()
                            } label: {
                                HStack(alignment: .center, spacing: 3) {
                                    Image(systemName: "arrow.clockwise")
                                        .font(.system(size: 8.5, weight: .semibold))
                                    Text("重试")
                                        .font(.system(size: 9.5, weight: .medium))
                                }
                                .padding(.horizontal, 7)
                                .frame(height: 20)
                                .interactiveLiquidGlassCapsule()
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .help("重新探测本地服务")
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

            // Right Column: Centered Color-Wheel Swatch + Genuine Apple Native Switch
            HStack(alignment: .center, spacing: 5) {
                Button {
                    onOpenColor()
                    showColorPopover.toggle()
                } label: {
                    ColorWheelSwatchDot(accent: accent, isHovered: isColorHovered)
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { isColorHovered = $0 }
                .accessibilityLabel("调整" + agentID.shortName + "的水波颜色")
                .help("水波颜色：\(isCustomColor ? "自定义" : agentID.themeColorName)（点击自定义）")
                .popover(isPresented: $showColorPopover, arrowEdge: .bottom) {
                    AgentColorPopover(
                        agentID: agentID,
                        waterColor: waterColor,
                        isCustomColor: isCustomColor,
                        numberColorMode: numberColorMode,
                        onColorChange: onColorChange
                    )
                }

                Toggle("启用 \(agentID.shortName) 监控", isOn: Binding(get: { isEnabled }, set: { onToggle($0) }))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                    .focusEffectDisabled()
            }
            .frame(height: 35, alignment: .center)
        }
        .padding(.horizontal, 10)
        .frame(width: 408, height: 35, alignment: .leading)
        .background(isRowHovered ? Color.primary.opacity(0.035) : Color.clear)
        .onHover { isRowHovered = $0 }
    }

    private var shortTitle: String {
        agentID.shortName
    }

    private var cardTooltip: String {
        guard let snap = snapshot else { return agentID.displayName }
        var lines: [String] = []
        if let acct = snap.accountEmail ?? snap.accountHandle {
            lines.append("登录账号：\(acct)")
        }
        if let tier = snap.planTier {
            lines.append("订阅等级：\(tier)")
        }
        if snap.windows.count > 1 {
            let parts = snap.windows.prefix(5).map {
                "\($0.label.replacingOccurrences(of: " (当前)", with: "")): \(QuotaSnapshot.displayPercentInt($0.remainingPercent))\(showPercentageSign ? "%" : "") (\($0.formattedCountdown()))"
            }
            lines.append(parts.joined(separator: "\n"))
        }
        if let sub = snap.subtitle, !sub.isEmpty {
            lines.append(sub)
        }
        if let err = snap.errorMessage, !err.isEmpty {
            lines.append("提示：\(err)")
        }
        lines.append("来源：\(snap.sourceDescription)（点击查看详情）")
        return lines.joined(separator: "\n")
    }
}

// MARK: - Per-Agent Account, Subscription Tier & Quota Inspector Popover

private struct AgentDetailPopover: View {
    @ObservedObject private var codexIcons = CodexDockIcons.shared
    @ObservedObject var store = AgentGaugeStore.shared
    let agentID: AgentID
    let snapshot: QuotaSnapshot?
    let showPercentageSign: Bool
    let accent: Color
    let waterColor: NSColor
    let onRefresh: () -> Void
    let onLogin: () -> Void

    private var liveSnap: QuotaSnapshot? {
        store.snapshots[agentID] ?? snapshot
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                if let icon = AppIconCache.icon(for: agentID) {
                    Image(nsImage: icon)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 24, height: 24)
                }

                VStack(alignment: .leading, spacing: 1.5) {
                    HStack(spacing: 5.5) {
                        Text(agentID.displayName)
                            .font(.system(size: 12.5, weight: .semibold))
                        if let badge = liveSnap?.compactPlanBadge {
                            PlanTierBadgePill(text: badge, accentColor: waterColor, size: .regular)
                        }
                    }
                    Text(liveSnap?.sourceDescription ?? agentID.themeColorName)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            Divider().opacity(0.45)

            // Account & Subscription Tier Rows
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("登录账号")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(liveSnap?.displayAccountStatus ?? "未识别 / 未登录")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle((liveSnap?.accountEmail != nil || liveSnap?.accountHandle != nil || liveSnap?.hasLiveReading == true) ? .primary : .secondary)
                        .textSelection(.enabled)
                }

                HStack {
                    Text("订阅套餐")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(liveSnap?.planTier ?? "—")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(liveSnap?.planTier != nil ? .primary : .secondary)
                }
            }

            if agentID.supportsPlanMultiplierBadge, liveSnap?.planTier != nil {
                let email = liveSnap?.accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                let currentMult = store.planMultiplier(for: agentID, email: email)
                let canEditMult = (email != nil)
                HStack(spacing: 6) {
                    Text("套餐倍率")
                        .font(.system(size: 11))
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
                                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                    .padding(.horizontal, 7)
                                    .frame(height: 19)
                                    .background(isSelected ? accent.opacity(0.18) : Color.clear, in: Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(isSelected ? accent.opacity(0.40) : Color.clear, lineWidth: 0.7)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .disabled(!canEditMult)
                        }
                    }
                    .padding(2)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                    .opacity(canEditMult ? 1.0 : 0.45)
                }
                .help(canEditMult ? "按当前应用与登录账号独立记忆套餐倍率（自动 / 3x / 5x / 20x），切换账号自动联动" : "识别到具体登录邮箱后方可独立保存该账号的套餐倍率")
            }

            if agentID == .antigravity {

                Divider().opacity(0.45)
                VStack(alignment: .leading, spacing: 5) {
                    Text("图标主读数池（Gemini 与 Claude / GPT 独立计费）")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 3) {
                        ForEach(AntigravityPoolFocus.allCases) { mode in
                            let isSelected = (store.antigravityPoolFocus == mode)
                            Button {
                                store.antigravityPoolFocus = mode
                            } label: {
                                Text(mode.shortTitle)
                                    .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.78)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 20)
                                    .background(isSelected ? accent.opacity(0.18) : Color.clear, in: Capsule())
                                    .overlay(
                                        Capsule()
                                            .strokeBorder(isSelected ? accent.opacity(0.40) : Color.clear, lineWidth: 0.7)
                                    )
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .help(mode.helpDescription)
                        }
                    }
                    .padding(2.5)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                }
            }

            if let wins = liveSnap?.windows, !wins.isEmpty {
                Divider().opacity(0.45)
                VStack(alignment: .leading, spacing: 4.5) {
                    ForEach(Array(wins.prefix(6).enumerated()), id: \.offset) { _, win in
                        HStack(spacing: 8) {
                            Text(win.label)
                                .font(.system(size: 11, weight: win.isPrimary ? .semibold : .regular))
                                .foregroundStyle(win.isPrimary ? .primary : .secondary)
                                .lineLimit(1)
                            Spacer()
                            Text("\(QuotaSnapshot.displayPercentInt(win.remainingPercent))\(showPercentageSign ? "%" : "")")
                                .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(win.remainingPercent <= 15 ? Color.red : .primary)
                            Text(win.formattedCountdown())
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(minWidth: 42, alignment: .trailing)
                        }
                    }
                }
            }

            if let sub = liveSnap?.subtitle, !sub.isEmpty {
                Text(sub)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }

            if store.burnRateForecastEnabled, let forecast = liveSnap?.urgentBurnRateForecast() {
                HStack(spacing: 5) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(forecast.isImminent ? Color.orange : Color.secondary)
                    Text("\(forecast.windowLabel)：\(forecast.formattedSummary)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(forecast.isImminent ? Color.orange : Color.secondary)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background((forecast.isImminent ? Color.orange.opacity(0.10) : Color.primary.opacity(0.045)), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }

            if let statusReport = store.serviceStatuses[agentID] {
                ServiceStatusBadgeRow(report: statusReport)
            }

            if let err = liveSnap?.errorMessage, !err.isEmpty {
                Text(err)
                    .font(.system(size: 10))
                    .foregroundStyle(.orange)
            }

            ProviderCredentialEditorView(agentID: agentID, store: store)

            if let diag = store.diagnosticsByAgent[agentID], !diag.entries.isEmpty {
                ConnectionDiagnosticsDisclosure(summary: diag)
            }

            Divider().opacity(0.45)

            HStack {
                Button {
                    onRefresh()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("立即刷新")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 23)
                    .nativeGlassCapsuleButton()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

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
                    .font(.system(size: 11, weight: .medium))
                } else if let url = agentID.webLoginURL {
                    Button("打开官网") {
                        NSWorkspace.shared.open(url)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .focusEffectDisabled()
                }
            }
        }
        .padding(12)
        .frame(width: 296)
    }
}

// MARK: - Per-Agent Theme Color Popover (Brand Default + Curated Swatches + Native ColorPicker)

private struct AgentColorPopover: View {
    let agentID: AgentID
    let waterColor: NSColor
    let isCustomColor: Bool
    let numberColorMode: NumberColorMode
    let onColorChange: (String?) -> Void

    @State private var draftColor: NSColor
    @State private var hasPendingCommit = false
    @State private var isCommitLoopRunning = false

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
        self._draftColor = State(initialValue: waterColor)
    }

    private var activeHex: String {
        draftColor.srgbHexString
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
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                // Mini water + complementary digit live preview swatch
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(nsColor: draftColor).opacity(0.45),
                                    Color(nsColor: draftColor).opacity(0.88)
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                    Text("68")
                        .font(.system(size: 12, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(previewNumberColor)
                        .shadow(color: .black.opacity(0.55), radius: 2, y: 0.5)
                }
                .frame(width: 34, height: 28)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(agentID.displayName)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(isCustomColor ? "自定义 \(activeHex)" : "默认 · \(agentID.themeColorName)")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }

            HStack(alignment: .center, spacing: 7.5) {
                ForEach(MineralColorPreset.curated) { preset in
                    let isSelected = activeHex.caseInsensitiveCompare(preset.hex) == .orderedSame
                    let swatchColor = Color(nsColor: preset.nsColor)
                    Button {
                        if preset.hex.caseInsensitiveCompare(agentID.defaultAccentHex) == .orderedSame {
                            draftColor = agentID.defaultAccentColor
                            onColorChange(nil)
                        } else {
                            draftColor = preset.nsColor
                            onColorChange(preset.hex)
                        }
                    } label: {
                        Circle()
                            .fill(swatchColor)
                            .frame(width: 20, height: 20)
                            .overlay(
                                Circle()
                                    .strokeBorder(Color.white.opacity(isSelected ? 0.95 : 0.42), lineWidth: isSelected ? 2 : 0.75)
                            )
                            .shadow(color: swatchColor.opacity(isSelected ? 0.48 : 0.16), radius: isSelected ? 2.5 : 1)
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .help(preset.name)
                }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            Divider().opacity(0.45)

            HStack {
                ColorPicker(
                    "色盘",
                    selection: Binding(
                        get: { Color(nsColor: draftColor) },
                        set: { newColor in
                            draftColor = NSColor(newColor)
                            scheduleThrottledColorCommit()
                        }
                    ),
                    supportsOpacity: false
                )
                .font(.system(size: 11.5))

                Spacer()

                if isCustomColor {
                    Button("恢复主题色") {
                        draftColor = agentID.defaultAccentColor
                        onColorChange(nil)
                    }
                    .font(.system(size: 11, weight: .medium))
                    .buttonStyle(.plain)
                    .foregroundStyle(Color.accentColor)
                    .focusEffectDisabled()
                }
            }
        }
        .padding(12)
        .frame(width: 210)
        .onChange(of: waterColor) { _, newColor in
            if !hasPendingCommit {
                draftColor = newColor
            }
        }
        .onDisappear {
            if hasPendingCommit {
                hasPendingCommit = false
                onColorChange(draftColor.srgbHexString)
            }
        }
    }

    private func scheduleThrottledColorCommit() {
        hasPendingCommit = true
        guard !isCommitLoopRunning else { return }
        isCommitLoopRunning = true
        Task { @MainActor in
            while hasPendingCommit {
                hasPendingCommit = false
                onColorChange(draftColor.srgbHexString)
                try? await Task.sleep(nanoseconds: 40_000_000)
            }
            isCommitLoopRunning = false
        }
    }
}

// MARK: - 90 Mainstream AI & Coding Agents Selector Sheet (Pre-indexed Search + Lazy 120Hz Grid)

private enum AgentCatalogSearchIndex {
    /// Pre-lowercased haystack per agent so keystroke filtering across 90 services runs in <0.05ms.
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
    @ObservedObject var store: AgentGaugeStore
    @Binding var isPresented: Bool

    @State private var searchText: String = ""
    @State private var showInstalledOnly: Bool = false
    @State private var selectedCategory: AgentCategory? = nil
    @State private var installedSet: Set<AgentID> = Set(AgentID.allCases.filter(\.isInstalledOnMac))

    private var installedCount: Int { installedSet.count }
    private static let contentWidth: CGFloat = 420
    private static let columnSpacing: CGFloat = 8
    private static let tileWidth: CGFloat = (contentWidth - columnSpacing) / 2.0 // Exact 206.0pt invariant width!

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

        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("选择需要液态效果的应用")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("支持 \(AgentID.allCases.count) 款主流 AI / Coding Agent · 本机已装 \(installedCount) 款")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("完成") {
                    isPresented = false
                }
                .controlSize(.regular)
                .appleNativeGlassButton(prominent: true)
                .focusEffectDisabled()
            }
            .frame(width: Self.contentWidth)

            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    TextField("搜索 Claude、DeepSeek、Kiro、智谱、网关…", text: $searchText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 11.5))
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background(Color.primary.opacity(0.065), in: Capsule())

                SmoothCapsuleSegment(
                    options: [
                        .init(title: "全部 \(AgentID.allCases.count)", value: false),
                        .init(title: "已装 \(installedCount)", value: true)
                    ],
                    selection: $showInstalledOnly,
                    width: 156,
                    height: 26
                )
            }
            .frame(width: Self.contentWidth)

            // 3-category filter bar for browsing all 90 services cleanly
            HStack(spacing: 5) {
                categoryFilterPill(title: "全部分类", category: nil)
                ForEach(AgentCategory.allCases, id: \.self) { cat in
                    categoryFilterPill(title: cat.shortTabTitle, category: cat)
                }
                Spacer()
                Text("\(matching.count) 项")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            .frame(width: Self.contentWidth)

            // LazyVStack + shadow-free hairline tiles + Equatable cells = locked 120fps scrolling across all 90 models!
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 9) {
                    ForEach(AgentCategory.allCases, id: \.self) { category in
                        let items = matching.filter { $0.category == category }
                        if !items.isEmpty {
                            Text(category.rawValue)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, 4)
                                .padding(.top, 2)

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
                                            .frame(width: Self.tileWidth, height: 34)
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
        .padding(14)
        .frame(width: 448, height: 466)
    }

    private func categoryFilterPill(title: String, category: AgentCategory?) -> some View {
        let active = selectedCategory == category
        return Button {
            selectedCategory = category
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: active ? .semibold : .medium))
                .foregroundStyle(active ? .primary : .secondary)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(active ? Color.primary.opacity(0.11) : Color.primary.opacity(0.045), in: Capsule())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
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

    nonisolated static func == (lhs: CatalogTileView, rhs: CatalogTileView) -> Bool {
        lhs.agentID == rhs.agentID
            && lhs.isPinned == rhs.isPinned
            && lhs.isInstalled == rhs.isInstalled
            && lhs.accentHex == rhs.accentHex
            && lhs.tileWidth == rhs.tileWidth
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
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
                    .font(.system(size: 11.5, weight: .medium))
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

            Toggle("", isOn: Binding(
                get: { isPinned },
                set: { onToggle($0) }
            ))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .fixedSize()
            .focusEffectDisabled()
        }
        .padding(.horizontal, 8.5)
        .frame(width: tileWidth, height: 34)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.075) : Color.white.opacity(0.46),
            in: shape
        )
        .overlay(
            shape.strokeBorder(
                colorScheme == .dark ? Color.white.opacity(0.13) : Color.primary.opacity(0.085),
                lineWidth: 0.65
            )
        )
    }
}

// MARK: - Live Dock Badge Style, Size, Tone & Switch Studio Sheet (Zero-Lag 120Hz Local Sliders + 60fps Async Metal Batch)

private struct BadgeCustomizationSheet: View {
    @ObservedObject private var codexIcons = CodexDockIcons.shared
    @ObservedObject var store: AgentGaugeStore
    @Binding var isPresented: Bool

    // Local draft slider states so 120Hz NSSlider dragging NEVER broadcasts objectWillChange across the whole app!
    @State private var draftScale: Double
    @State private var draftOpacity: Double
    @State private var previewWaterLevel: Double = 64
    @State private var previewImages: [AgentID: NSImage] = [:]
    @State private var needsPreviewRender = false
    @State private var isPreviewLoopRunning = false

    private let previewAgents: [AgentID]

    init(store: AgentGaugeStore, isPresented: Binding<Bool>) {
        self.store = store
        self._isPresented = isPresented
        self._draftScale = State(initialValue: store.badgeScale)
        self._draftOpacity = State(initialValue: store.badgeOpacity)

        var candidates: [AgentID] = []
        for id in [AgentID.antigravity, .cursor, .workbuddy, .codex, .claude, .grokbot, .deepseek] {
            if id.installedAppURL != nil && !candidates.contains(id) {
                candidates.append(id)
            }
            if candidates.count == 3 { break }
        }
        if candidates.count < 3 {
            for id in store.pinnedAgents where id.installedAppURL != nil && !candidates.contains(id) {
                candidates.append(id)
                if candidates.count == 3 { break }
            }
        }
        self.previewAgents = candidates
    }

    private var previewRenderKey: String {
        "\(codexIcons.revision)-\(Int(round(previewWaterLevel)))-\(store.showDockBadge)-\(store.showPercentageSign)-\(store.numberColorMode.rawValue)-\(store.badgeStyle.rawValue)-\(Int(round(draftScale * 100)))-\(Int(round(draftOpacity * 100)))"
    }

    private var isPureTextStyle: Bool {
        store.badgeStyle == .haloText || store.badgeStyle == .pureSplitText
    }

    private func commitDraftSliders() {
        if abs(store.badgeScale - draftScale) > 0.001 {
            store.badgeScale = draftScale
        }
        if abs(store.badgeOpacity - draftOpacity) > 0.001 {
            store.badgeOpacity = draftOpacity
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            // Header
            HStack {
                VStack(alignment: .leading, spacing: 1.5) {
                    Text("图标余量 · 样式与大小自定义")
                        .font(.system(size: 13.5, weight: .semibold))
                    Text("精选 11 款水波液位、光学光圈、LED 点阵与灵动微岛样式 · 实时同步 Dock")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                }

                Spacer()

                HStack(spacing: 6) {
                    Button("恢复默认") {
                        store.resetBadgeCustomization()
                        draftScale = store.badgeScale
                        draftOpacity = store.badgeOpacity
                        previewWaterLevel = 64
                    }
                    .controlSize(.small)
                    .appleNativeGlassButton()
                    .focusEffectDisabled()

                    Button("完成") {
                        commitDraftSliders()
                        isPresented = false
                    }
                    .controlSize(.small)
                    .appleNativeGlassButton(prominent: true)
                    .focusEffectDisabled()
                }
            }

            // Live 256x256 Retina Metal Preview Stage (Zoom + 1:1 Real Dock Size + Water Slider)
            VStack(spacing: 7) {
                HStack(alignment: .top, spacing: 12) {
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(previewAgents) { id in
                            VStack(spacing: 4) {
                                livePreviewImage(for: id, size: 58)
                                Text(id.shortName)
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                    .fixedSize(horizontal: true, vertical: false)
                            }
                            .frame(width: 66)
                        }
                    }

                    Spacer(minLength: 8)

                    if let first = previewAgents.first {
                        Divider().frame(height: 58).opacity(0.35)

                        VStack(spacing: 6) {
                            HStack(spacing: 6) {
                                ForEach(previewAgents.prefix(2)) { id in
                                    livePreviewImage(for: id, size: 42)
                                }
                            }
                            .frame(height: 58, alignment: .center)

                            Text("1:1 真实 Dock 尺寸")
                                .font(.system(size: 9.5, weight: .medium))
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .id(first.rawValue)
                        }
                        .padding(.horizontal, 4)
                    }
                }

                Divider().opacity(0.35)

                HStack(spacing: 8) {
                    Image(systemName: "drop.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor)
                    Text("拖动测试水位")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Slider(value: $previewWaterLevel, in: 8...94)
                    Text("\(Int(round(previewWaterLevel)))%")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                        .frame(width: 34, alignment: .trailing)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .nativeGlassSurface(cornerRadius: 13)

            // 3 Independent Display Toggles: In-Icon Badge, % Sign, Hover Detail Card
            HStack(spacing: 10) {
                HStack(spacing: 5) {
                    Text("图标内显示余量")
                        .font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 2)
                    Toggle("", isOn: $store.showDockBadge)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .fixedSize()
                        .focusEffectDisabled()
                }
                .frame(maxWidth: .infinity)

                Divider().frame(height: 15).opacity(0.4)

                HStack(spacing: 5) {
                    Text("显示 % 号")
                        .font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 2)
                    Toggle("", isOn: $store.showPercentageSign)
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .labelsHidden()
                        .fixedSize()
                        .focusEffectDisabled()
                }
                .frame(maxWidth: .infinity)

                Divider().frame(height: 15).opacity(0.4)

                HStack(spacing: 5) {
                    Text("上方悬停详情")
                        .font(.system(size: 11, weight: .medium))
                    Spacer(minLength: 2)
                    Toggle("", isOn: Binding(
                        get: { store.tooltipDetailMode != .off },
                        set: { store.setHoverTooltipEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .labelsHidden()
                    .fixedSize()
                    .focusEffectDisabled()
                }
                .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            .nativeGlassSurface(cornerRadius: 11)

            // Size & Frosted Opacity Sliders (Native macOS 26 Tahoe Liquid Glass NSSlider!)
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Text("字号与组件大小")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(width: 88, alignment: .leading)
                    Slider(value: $draftScale, in: 0.65...1.80) { editing in
                        if !editing { commitDraftSliders() }
                    }
                    Text("\(Int(round(draftScale * 100)))%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .frame(width: 40, alignment: .trailing)
                }

                HStack(spacing: 8) {
                    Text("底座与衬底浓度")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isPureTextStyle ? .tertiary : .primary)
                        .frame(width: 88, alignment: .leading)
                    Slider(value: $draftOpacity, in: 0.40...0.98) { editing in
                        if !editing { commitDraftSliders() }
                    }
                    .disabled(isPureTextStyle)
                    Text("\(Int(round(draftOpacity * 100)))%")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(isPureTextStyle ? .tertiary : .primary)
                        .frame(width: 40, alignment: .trailing)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .nativeGlassSurface(cornerRadius: 11)
            .opacity(store.showDockBadge ? 1.0 : 0.48)

            // Equatable Visual Tone Swatches (Skipped completely during slider drags!)
            BadgeToneSelectorSection(
                selectedMode: store.numberColorMode,
                isEnabled: store.showDockBadge
            ) { chosen in
                store.numberColorMode = chosen
            }
            .equatable()

            // Equatable Fixed-Row Style Grid (Skipped completely during slider drags!)
            BadgeStyleGridSection(
                selectedStyle: store.badgeStyle,
                isEnabled: store.showDockBadge
            ) { chosen in
                store.badgeStyle = chosen
                if !store.showDockBadge {
                    store.showDockBadge = true
                }
            }
            .equatable()
        }
        .padding(14)
        .frame(width: 484, height: 528)
        .onAppear {
            triggerCoalescedPreviewRender()
        }
        .onChange(of: previewRenderKey) { _, _ in
            triggerCoalescedPreviewRender()
        }
        .onDisappear {
            commitDraftSliders()
        }
    }

    private func triggerCoalescedPreviewRender() {
        needsPreviewRender = true
        guard !isPreviewLoopRunning else { return }
        isPreviewLoopRunning = true

        Task { @MainActor in
            while needsPreviewRender {
                needsPreviewRender = false
                let batchItems = makeCurrentPreviewBatchItems()
                let cgMap = await NativeIconRenderer.shared.renderPreviewBatchAsync(batchItems)
                var updated = previewImages
                for (id, cg) in cgMap {
                    updated[id] = NSImage(cgImage: cg, size: NSSize(width: 128, height: 128))
                }
                previewImages = updated
                try? await Task.sleep(nanoseconds: 14_000_000)
            }
            isPreviewLoopRunning = false
        }
    }

    private func makeCurrentPreviewBatchItems() -> [NativeIconRenderer.PreviewBatchItem] {
        let level = previewWaterLevel
        let showBadge = store.showDockBadge
        let showPct = store.showPercentageSign
        let colorMode = store.numberColorMode
        let style = store.badgeStyle
        let scale = CGFloat(draftScale)
        let opacity = CGFloat(draftOpacity)

        return previewAgents.map { agentID in
            let appURL = agentID.installedAppURL ?? Bundle.main.bundleURL
            let demoReset: String = switch agentID {
            case .antigravity: "19h 0m"
            case .cursor:      "5d 4h"
            case .workbuddy:   "9d 3h"
            default:           "19h 0m"
            }
            let demoWindows: [QuotaWindow] = [
                QuotaWindow(label: "5h 限额", remainingPercent: level, resetText: demoReset, isPrimary: true),
                QuotaWindow(label: "周限额", remainingPercent: min(96, max(24, level * 0.65 + 32)), resetText: "5d 4h", isPrimary: false)
            ]
            let snap: QuotaSnapshot = {
                if agentID == .workbuddy {
                    let credits = max(120, Int(round(level * 60.0)))
                    return QuotaSnapshot(
                        agentID: .workbuddy,
                        remainingPercent: level,
                        creditsRemaining: credits,
                        creditsTotal: 6000,
                        resetText: demoReset,
                        windows: demoWindows,
                        sourceDescription: "preview"
                    )
                }
                return QuotaSnapshot(
                    agentID: agentID,
                    remainingPercent: level,
                    resetText: demoReset,
                    windows: demoWindows,
                    sourceDescription: "preview"
                )
            }()

            let params = IconRenderParams(
                waveTime: 1.55,
                bubbleTime: 2.25,
                hoverAlpha: 1.0,
                tilt: 0.03,
                ripple: 0.06,
                animate: true,
                showDockBadge: showBadge,
                showPercentageSign: showPct,
                waterTintHex: store.customWaterColors[agentID],
                numberColorMode: colorMode,
                badgeStyle: style,
                badgeScale: scale,
                badgeOpacity: opacity
            )
            return NativeIconRenderer.PreviewBatchItem(
                agentID: agentID,
                appURL: appURL,
                snapshot: snap,
                params: params
            )
        }
    }

    @ViewBuilder
    private func livePreviewImage(for agentID: AgentID, size: CGFloat) -> some View {
        if let img = previewImages[agentID] ?? AppIconCache.icon(for: agentID) {
            Image(nsImage: img)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        }
    }
}

private struct BadgeToneSelectorSection: View, Equatable {
    let selectedMode: NumberColorMode
    let isEnabled: Bool
    let onSelect: (NumberColorMode) -> Void

    nonisolated static func == (lhs: BadgeToneSelectorSection, rhs: BadgeToneSelectorSection) -> Bool {
        lhs.selectedMode == rhs.selectedMode && lhs.isEnabled == rhs.isEnabled
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("底座与水体色调")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 3)

            HStack(spacing: 6) {
                ForEach(NumberColorMode.studioCases) { mode in
                    let isSelected = (selectedMode == mode)
                    Button {
                        onSelect(mode)
                    } label: {
                        HStack(spacing: 5.5) {
                            toneSwatch(for: mode)
                            Text(mode.title)
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                                .foregroundStyle(isSelected ? .primary : .secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .nativeGlassSquareButton(
                            cornerRadius: 8.5,
                            tint: isSelected ? Color.accentColor.opacity(0.20) : nil
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                                .strokeBorder(isSelected ? Color.accentColor.opacity(0.65) : Color.clear, lineWidth: 1.1)
                        )
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                }
            }
        }
        .opacity(isEnabled ? 1.0 : 0.48)
    }

    @ViewBuilder
    private func toneSwatch(for mode: NumberColorMode) -> some View {
        switch mode {
        case .smartInvert:
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
        case .smokeGray:
            Circle()
                .fill(Color(white: 0.52))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.75), lineWidth: 1.0))
                .frame(width: 11, height: 11)
        case .obsidianBlack:
            Circle()
                .fill(Color(white: 0.14))
                .overlay(Circle().strokeBorder(Color.white.opacity(0.55), lineWidth: 1.0))
                .frame(width: 11, height: 11)
        case .adaptiveInk, .white:
            Circle()
                .fill(Color.cyan)
                .overlay(Circle().strokeBorder(Color.white.opacity(0.80), lineWidth: 1.0))
                .frame(width: 11, height: 11)
        }
    }
}

private struct BadgeStyleGridSection: View, Equatable {
    let selectedStyle: DockBadgeStyle
    let isEnabled: Bool
    let onSelect: (DockBadgeStyle) -> Void

    nonisolated static func == (lhs: BadgeStyleGridSection, rhs: BadgeStyleGridSection) -> Bool {
        lhs.selectedStyle == rhs.selectedStyle && lhs.isEnabled == rhs.isEnabled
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
        VStack(alignment: .leading, spacing: 5) {
            Text("余量展示样式（水波液位 · 精密仪表 · 灵动微岛）")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 3)

            VStack(spacing: 6) {
                ForEach(Array(Self.styleRows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 6) {
                        ForEach(row) { style in
                            styleTile(style)
                        }
                        if row.count < 4 {
                            ForEach(0..<(4 - row.count), id: \.self) { _ in
                                Color.clear
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 31)
                            }
                        }
                    }
                }
            }
        }
        .opacity(isEnabled ? 1.0 : 0.48)
    }

    private func styleTile(_ style: DockBadgeStyle) -> some View {
        let isSelected = (selectedStyle == style)
        return Button {
            onSelect(style)
        } label: {
            HStack(spacing: 5.5) {
                BadgeStyleMiniDiagram(style: style, isSelected: isSelected)
                Text(style.shortTitle)
                    .font(.system(size: 10.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 7.5)
            .frame(maxWidth: .infinity)
            .frame(height: 31)
            .nativeGlassSquareButton(
                cornerRadius: 8.5,
                tint: isSelected ? Color.accentColor.opacity(0.20) : nil
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.65) : Color.clear, lineWidth: 1.1)
            )
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .help(style.title)
    }
}

// MARK: - Miniature Squircle Geometry Icon for All 11 Curated DockBadgeStyles

private struct BadgeStyleMiniDiagram: View {
    let style: DockBadgeStyle
    let isSelected: Bool

    var body: some View {
        let fg = isSelected ? Color.accentColor : Color.secondary
        let squircle = RoundedRectangle(cornerRadius: 4.2, style: .continuous)

        ZStack {
            squircle
                .fill(Color.primary.opacity(0.06))

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height

                // Signature optical liquid water base across ALL 11 styles
                Rectangle()
                    .fill(fg.opacity(0.22))
                    .frame(width: w, height: h * 0.44)
                    .position(x: w * 0.50, y: h * 0.78)

                switch style {
                case .refTopTimerScrim:
                    Rectangle()
                        .fill(fg.opacity(0.65))
                        .frame(width: w, height: h * 0.25)
                        .position(x: w * 0.50, y: h * 0.125)
                    Text("37")
                        .font(.system(size: 6.2, weight: .black, design: .rounded))
                        .foregroundStyle(fg)
                        .position(x: w * 0.36, y: h * 0.76)

                case .pureSplitText:
                    Text("84")
                        .font(.system(size: 7.4, weight: .black, design: .rounded))
                        .foregroundStyle(fg)
                        .underline()
                        .position(x: w * 0.50, y: h * 0.55)

                case .haloText:
                    Text("84")
                        .font(.system(size: 7.4, weight: .black, design: .rounded))
                        .foregroundStyle(fg)
                        .position(x: w * 0.50, y: h * 0.56)

                case .concentricAutoDodge:
                    RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                        .fill(fg)
                        .frame(width: w * 0.56, height: h * 0.34)
                        .position(x: w * 0.38, y: h * 0.72)
                    Image(systemName: "arrow.up")
                        .font(.system(size: 5.5, weight: .bold))
                        .foregroundStyle(fg.opacity(0.85))
                        .position(x: w * 0.38, y: h * 0.30)

                case .apertureSweep:
                    Image(systemName: "camera.aperture")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(fg)
                        .position(x: w * 0.50, y: h * 0.50)

                case .retroLEDMatrix:
                    RoundedRectangle(cornerRadius: 2.4, style: .continuous)
                        .fill(fg.opacity(0.25))
                        .overlay(
                            HStack(spacing: 1.4) {
                                ForEach(0..<4, id: \.self) { i in
                                    Circle()
                                        .fill(i < 3 ? fg : fg.opacity(0.35))
                                        .frame(width: 2.1, height: 2.1)
                                }
                            }
                        )
                        .frame(width: w * 0.82, height: h * 0.38)
                        .position(x: w * 0.50, y: h * 0.72)

                case .dualTrackHUD:
                    VStack(alignment: .leading, spacing: 1.8) {
                        Capsule().fill(fg).frame(width: w * 0.54, height: 2.1)
                        Capsule().fill(fg.opacity(0.65)).frame(width: w * 0.68, height: 2.1)
                    }
                    .position(x: w * 0.48, y: h * 0.72)

                case .braunAnalogNeedle:
                    Circle()
                        .trim(from: 0.58, to: 0.92)
                        .stroke(fg.opacity(0.65), style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                        .frame(width: w * 0.80, height: h * 0.80)
                        .position(x: w * 0.50, y: h * 0.82)
                    Capsule()
                        .fill(Color.orange)
                        .frame(width: 1.4, height: h * 0.42)
                        .rotationEffect(.degrees(22))
                        .position(x: w * 0.56, y: h * 0.62)

                case .bottomPrismCells:
                    HStack(spacing: 1.3) {
                        ForEach(0..<4, id: \.self) { i in
                            RoundedRectangle(cornerRadius: 0.9)
                                .fill(i < 3 ? fg : fg.opacity(0.28))
                                .frame(width: 2.6, height: 3.4)
                        }
                    }
                    .position(x: w * 0.50, y: h * 0.76)

                case .topDynamicIsland:
                    Capsule()
                        .fill(fg)
                        .frame(width: w * 0.68, height: h * 0.30)
                        .position(x: w * 0.50, y: h * 0.25)

                case .topEnergyBrow:
                    Circle()
                        .trim(from: 0.60, to: 0.90)
                        .stroke(fg, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                        .frame(width: w * 0.86, height: h * 0.86)
                        .position(x: w * 0.50, y: h * 0.56)
                }
            }
            .clipShape(squircle)

            squircle
                .strokeBorder(Color.primary.opacity(0.24), lineWidth: 0.8)
        }
        .frame(width: 17, height: 17)
    }
}

// MARK: - Remote Push Update Inspector & One-Click Installer Popover

private struct UpdateInspectorPopover: View {
    @ObservedObject var updater: UpdateManager

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(Color.accentColor)

                VStack(alignment: .leading, spacing: 1) {
                    Text("远程更新与版本管理")
                        .font(.system(size: 12.5, weight: .semibold))
                    Text("当前版本 v\(updater.currentVersion) (Build \(updater.currentBuild))")
                        .font(.system(size: 10).monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                Spacer()
            }

            Divider().opacity(0.45)

            switch updater.state {
            case .available(let m):
                VStack(alignment: .leading, spacing: 6) {
                    Text(m.title ?? "发现新版本 v\(m.version)")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Color.accentColor)

                    if !m.notes.isEmpty {
                        VStack(alignment: .leading, spacing: 3.5) {
                            ForEach(Array(m.notes.prefix(4).enumerated()), id: \.offset) { _, note in
                                HStack(alignment: .top, spacing: 5) {
                                    Text("•")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(.secondary)
                                    Text(note)
                                        .font(.system(size: 10.5))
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
                                .font(.system(size: 11))
                            Text("一键覆盖更新至 v\(m.version) 并自动重启")
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .foregroundStyle(.white)
                        .background(Color.accentColor, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .focusEffectDisabled()
                    .padding(.top, 2)
                }

            case .downloading(let m, let progress):
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("正在下载 v\(m.version)…")
                            .font(.system(size: 11, weight: .medium))
                        Spacer()
                        Text("\(Int(round(progress * 100)))%")
                            .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    }
                    ProgressView(value: progress)
                        .progressViewStyle(.linear)
                }

            case .installing(let m):
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text("已通过签名校验，正在覆盖安装 v\(m.version) 并自动重启…")
                        .font(.system(size: 11, weight: .medium))
                }

            case .checking:
                HStack(spacing: 7) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在连接全球 CDN 检查远程推送…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }

            case .upToDate:
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.green)
                    Text("当前已是最新版本（v\(updater.currentVersion)）")
                        .font(.system(size: 11, weight: .medium))
                }

            case .failed(let msg, let retryable):
                VStack(alignment: .leading, spacing: 6) {
                    Text(msg)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                    if let m = retryable {
                        Button("重试覆盖更新 v\(m.version)") {
                            Task { await updater.installUpdate(m) }
                        }
                        .controlSize(.small)
                        .appleNativeGlassButton(prominent: true)
                    }
                }

            case .idle:
                Text("支持 Ed25519 数字签名与 SHA-256 双重校验，发现新版本时自动在菜单栏与顶部提示一键无感覆盖升级。")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().opacity(0.45)

            HStack {
                Text("启动与后台自动检查更新")
                    .font(.system(size: 11))
                Spacer()
                Toggle("", isOn: $updater.autoCheckUpdates)
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
                    .focusEffectDisabled()
            }

            HStack {
                Button {
                    Task { await updater.checkForUpdates(userInitiated: true) }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("立即检查更新")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 23)
                    .nativeGlassCapsuleButton()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Spacer()

                Button {
                    if let url = URL(string: "https://usage.komorebi.date/#changelog") {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    Text("更新日志 ↗")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 23)
                        .nativeGlassCapsuleButton()
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .padding(12)
        .frame(width: 276)
    }
}
