import NousCore
import AppKit
import SwiftUI

struct NousIconCatalog: Decodable {
    struct Entry: Identifiable, Decodable, Equatable {
        let id: String
        let title: String
    }

    let defaultIcon: String
    let icons: [Entry]

    static func load(in bundle: Bundle) -> Self {
        guard let url = bundle.url(forResource: "catalog", withExtension: "json", subdirectory: "NousIcons"),
              let data = try? Data(contentsOf: url),
              let result = try? JSONDecoder().decode(Self.self, from: data),
              result.icons.contains(where: { $0.id == result.defaultIcon }) else {
            // swift run and the test executable have no packaged artwork.
            return Self(defaultIcon: "classic", icons: [.init(id: "classic", title: "黑白")])
        }
        return result
    }

    func entry(_ id: String?) -> Entry? {
        icons.first { $0.id == id }
    }
}

@MainActor
protocol DockIconTarget: AnyObject {
    var effectiveAppearance: NSAppearance { get }
    var applicationIconImage: NSImage! { get set }
    func activationPolicy() -> NSApplication.ActivationPolicy
    func setActivationPolicy(_ activationPolicy: NSApplication.ActivationPolicy) -> Bool
}

extension NSApplication: DockIconTarget {}

/// No stored value means "follow releases". Pinning the current default is an explicit choice.
/// Keep unknown IDs on disk so a downgrade cannot silently discard a newer choice.
@MainActor
final class NousAppIcon: ObservableObject {
    static let preferenceKey = "AgentGauge.applicationIcon.v1"
    static let shared = NousAppIcon(catalog: .load(in: .main), defaults: .standard)

    let catalog: NousIconCatalog
    private let defaults: UserDefaults
    @Published private(set) var pinnedID: String?
    private let bundle: Bundle
    private var fullCache: [String: NSImage?] = [:]
    private var thumbnailCache: [String: NSImage?] = [:]
    private var classicCache: [Bool: NSImage?] = [:]
    private var pendingApply: Task<Void, Never>?

    init(catalog: NousIconCatalog, defaults: UserDefaults, bundle: Bundle = .main) {
        self.catalog = catalog
        self.defaults = defaults
        self.bundle = bundle
        pinnedID = defaults.string(forKey: Self.preferenceKey)
    }

    var currentID: String {
        catalog.entry(pinnedID)?.id ?? catalog.defaultIcon
    }

    var label: String {
        let title = catalog.entry(currentID)?.title ?? "默认"
        return "Dock 图标 · " + title
    }

    func select(_ id: String?) {
        guard id != pinnedID, id == nil || catalog.entry(id) != nil else { return }
        if let id {
            defaults.set(id, forKey: Self.preferenceKey)
        } else {
            defaults.removeObject(forKey: Self.preferenceKey)
        }
        pinnedID = id
    }

    private func classicImage(dark: Bool) -> NSImage? {
        if let cached = classicCache[dark] { return cached }
        let loaded = bundle.url(forResource: dark ? "AppIconDark" : "AppIcon", withExtension: "svg")
            .flatMap { NSImage(contentsOf: $0) }
        classicCache[dark] = .some(loaded)
        return loaded
    }

    func image(_ id: String, dark: Bool) -> NSImage? {
        if id == "classic" {
            return classicImage(dark: dark)
        }
        if let cached = fullCache[id] { return cached }
        guard catalog.entry(id) != nil else { return nil }
        let loaded = bundle
            .url(forResource: id, withExtension: "png", subdirectory: "NousIcons")
            .flatMap { NSImage(contentsOf: $0) }
        fullCache[id] = .some(loaded)
        return loaded
    }

    func thumbnail(_ id: String, dark: Bool) -> NSImage? {
        if id == "classic" {
            return classicImage(dark: dark)
        }
        if let cached = thumbnailCache[id] { return cached }
        guard catalog.entry(id) != nil else { return nil }
        if let url = bundle.url(forResource: id, withExtension: "png", subdirectory: "NousIcons/Thumbnails"),
           let thumb = NSImage(contentsOf: url) {
            thumbnailCache[id] = .some(thumb)
            return thumb
        }
        let fallback = image(id, dark: dark)
        thumbnailCache[id] = .some(fallback)
        return fallback
    }

    // The Dock tile is created asynchronously when we leave menu-bar-only mode.
    // Seed it before promotion and restore the latest choice once it exists.
    func setDockVisible(_ visible: Bool, in app: any DockIconTarget) {
        let policy: NSApplication.ActivationPolicy = visible ? .regular : .accessory
        guard app.activationPolicy() != policy else { return }
        if visible { apply(to: app) }
        guard app.setActivationPolicy(policy) else { return }
        if visible { scheduleApply(to: app) }
    }

    // A tile can be replaced without the preference changing. Coalesce requests,
    // including a repeat click, but always read the newest selection at delivery.
    func scheduleApply(to app: any DockIconTarget) {
        guard pendingApply == nil else { return }
        pendingApply = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(17)) } catch { return }
            guard let self else { return }
            self.pendingApply = nil
            self.apply(to: app)
        }
    }

    /// Finder uses the signed package's icon. Never write custom icon resource forks into an app.
    func apply(to app: any DockIconTarget) {
        pendingApply?.cancel()
        pendingApply = nil
        let dark = app.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        // Render this release's artwork explicitly. A nil image can resolve to
        // the previous version's cached bundle icon after an in-place update.
        app.applicationIconImage = image(currentID, dark: dark) ?? image(catalog.defaultIcon, dark: dark)
    }
}

struct NousIconHeader: View {
    let version: String
    @ObservedObject private var store = NousAppIcon.shared
    @State private var expanded = false
    @State private var hovered = false
    @Environment(\.settingsScrolling) private var scrolling
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            Button {
                withAnimation(GaugeMotion.selection(reduceMotion)) { expanded.toggle() }
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        artwork(store.currentID, size: 52)
                            .id(store.currentID)
                            .transition(.opacity)
                    }
                    .frame(width: 52, height: 52)
                    .animation(GaugeMotion.hover(reduceMotion), value: store.currentID)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(AppIdentity.name).font(NousType.label(AppIdentity.name, size: 17, weight: .semibold))
                        Text("v\(version)").font(.system(size: 12).monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    if store.catalog.icons.count > 1 {
                        let highlighted = hovered && !scrolling
                        HStack(spacing: 7) {
                            Text(store.label)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .contentTransition(.opacity)
                                .animation(GaugeMotion.hover(reduceMotion), value: store.label)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11.5, weight: .semibold))
                                .frame(width: 16, height: 16)
                                .rotationEffect(.degrees(expanded ? 90 : 0))
                        }
                        .foregroundStyle(highlighted ? Color.primary : Color.secondary)
                        .padding(.horizontal, 9)
                        .frame(height: 28)
                        .background(Color.primary.opacity(highlighted ? 0.075 : 0), in: Capsule())
                        .animation(GaugeMotion.hover(reduceMotion), value: highlighted)
                    }
                }
                .padding(.leading, 13)
                .padding(.trailing, 8)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(SettingsRowPressFeedbackStyle(reduceMotion: reduceMotion))
            .disabled(store.catalog.icons.count < 2)
            .onHover { hovered = $0 }
            .accessibilityLabel("Nous v\(version)，更换 Dock 图标")
            .accessibilityValue(store.label + (expanded ? "，已展开" : "，已收起"))
            .help(expanded ? "收起 Dock 图标" : "更换 Nous 的 Dock 图标")
            if expanded {
                choices.transition(.opacity)
            }
        }
    }

    private var choices: some View {
        VStack(spacing: 10) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                ForEach(store.catalog.icons) { icon in
                    let pinned = store.pinnedID == icon.id
                    Button {
                        choose(icon.id)
                    } label: {
                        VStack(spacing: 2) {
                            artwork(icon.id, size: 48)
                                .overlay(alignment: .bottomTrailing) {
                                    if pinned {
                                        Image(systemName: "checkmark.circle.fill")
                                            .symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, Color.accentColor)
                                            .font(.system(size: 15, weight: .semibold))
                                            .background(Circle().fill(.white))
                                            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                                    }
                                }
                                .animation(GaugeMotion.selection(reduceMotion), value: pinned)
                            Text(icon.title)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(IconChoiceStyle(selected: pinned))
                    .accessibilityLabel("固定为" + icon.title)
                    .accessibilityAddTraits(pinned ? .isSelected : [])
                }
            }
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(hint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                        .contentTransition(.opacity)
                        .animation(GaugeMotion.hover(reduceMotion), value: hint)
                    Text("访达显示版本默认图标，菜单栏图标单独设置。")
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                }
                .font(.system(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                Color.clear
                    .frame(width: 86, height: 26)
                    .overlay(alignment: .trailing) {
                        Button("跟随版本") { choose(nil) }
                            .controlSize(.small)
                            .help("恢复当前版本的默认图标，以后随版本更新")
                            .opacity(store.pinnedID == nil ? 0 : 1)
                            .disabled(store.pinnedID == nil)
                            .allowsHitTesting(store.pinnedID != nil)
                            .accessibilityHidden(store.pinnedID == nil)
                    }
                    .animation(GaugeMotion.hover(reduceMotion), value: store.pinnedID != nil)
            }
            .frame(height: 36)
        }
        .padding(.horizontal, 17)
        .padding(.bottom, 14)
    }

    private var hint: String {
        if store.pinnedID == nil { return "图标随版本更新。点选任一款即可固定，包括当前款。" }
        if store.currentID != store.pinnedID { return "原图标暂不可用，已保留你的选择。" }
        return "更新 Nous 时会保留你选择的 Dock 图标。"
    }

    private func choose(_ id: String?) {
        // Only the checkmark and artwork animate. Changes to the hint and action never reflow the grid.
        store.select(id)
        store.scheduleApply(to: NSApp)
    }

    private func artwork(_ id: String, size: CGFloat) -> some View {
        Image(nsImage: store.thumbnail(id, dark: scheme == .dark) ?? NSApp.applicationIconImage)
            .resizable().interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(scheme == .dark ? 0.22 : 0.13), radius: 1.5, y: 1)
            .accessibilityHidden(true)
    }
}

private struct IconChoiceStyle: ButtonStyle {
    let selected: Bool
    @State private var hovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(hovered ? 0.06 : 0)))
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.78 : 1)
            .animation(GaugeMotion.hover(reduceMotion), value: selected)
            .animation(GaugeMotion.hover(reduceMotion), value: hovered)
            .animation(GaugeMotion.hover(reduceMotion), value: configuration.isPressed)
            .onHover { hovered = $0 }
    }
}
