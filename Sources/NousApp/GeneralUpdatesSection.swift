import NousCore
import AppKit
import SwiftUI

/// A check may reveal an update, but installation always requires an explicit second action.
enum UpdateRowAction: Equatable {
    case check, inspect, busy

    init(_ state: UpdateState) {
        switch state {
        case .idle, .upToDate, .failed(_, nil): self = .check
        case .available, .failed(_, .some): self = .inspect
        case .checking, .downloading, .installing: self = .busy
        }
    }
}

struct GeneralUpdatesSection: View {
    @ObservedObject var updater: UpdateManager
    @ObservedObject private var langStore = AppLanguageStore.shared
    @Binding var showInspector: Bool
    @State private var notesExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let historyURL = URL(string: "https://usage.komorebi.date/#changelog")!
    private static let notes: [String] = {
        guard let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let lines = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return lines.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }()

    var body: some View {
        VStack(spacing: 0) {
            NousIconHeader(version: updater.currentVersion)

            separator
            checkRow
            separator
            notesRow
            separator
            SettingsToggleRule("自动检查更新", isOn: $updater.autoCheckUpdates)
                .help("启动和后台运行时自动检查，有新版本时提醒你")
        }
        .settingsPlate()
    }

    private var separator: some View {
        Divider().opacity(0.45).padding(.leading, 17)
    }

    private var checkRow: some View {
        let action = UpdateRowAction(updater.state)
        return SettingsJumpRule(action == .inspect ? "查看更新" : "检查更新") {
            HStack(spacing: 7) {
                switch updater.state {
                case .idle:
                    SettingsRefreshIcon(isRefreshing: false)
                case .checking:
                    Text(L10n.tr("正在检查…", lang: langStore.language))
                    SettingsRefreshIcon(isRefreshing: true)
                case .upToDate:
                    Text(L10n.tr("已是最新版本", lang: langStore.language))
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                case .available(let release):
                    Text("v\(release.version) \(L10n.tr("可更新", lang: langStore.language))").foregroundStyle(Color.accentColor)
                    Image(systemName: "chevron.right")
                case .failed(let message, let retryable):
                    Text(L10n.tr(retryable == nil ? "检查失败，点按重试" : "更新失败，查看详情", lang: langStore.language))
                        .foregroundStyle(.orange)
                        .help(message)
                    Image(systemName: retryable == nil ? "arrow.clockwise" : "chevron.right")
                case .downloading(_, let progress):
                    Text("正在下载 \(Int(round(progress * 100)))%").monospacedDigit()
                    ProgressView(value: progress).frame(width: 96)
                case .installing:
                    Text(L10n.tr("正在安装，稍后重启…", lang: langStore.language))
                    ProgressView().controlSize(.mini)
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .animation(GaugeMotion.value(reduceMotion), value: action)
        } action: {
            switch action {
            case .check: Task { await updater.checkForUpdates(userInitiated: true) }
            case .inspect: showInspector.toggle()
            case .busy: break
            }
        }
        .disabled(action == .busy)
        .popover(isPresented: $showInspector, arrowEdge: .bottom) {
            UpdateInspectorPopover(updater: updater)
                .focusEffectDisabled()
        }
    }

    @ViewBuilder private var notesRow: some View {
        let hasNotes = !Self.notes.isEmpty
        SettingsJumpRule("更新说明") {
            Image(systemName: hasNotes ? "chevron.right" : "arrow.up.right")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(notesExpanded ? 90 : 0))
        } action: {
            if hasNotes {
                withAnimation(GaugeMotion.selection(reduceMotion)) { notesExpanded.toggle() }
            } else {
                NSWorkspace.shared.open(Self.historyURL)
            }
        }
        .accessibilityValue(hasNotes ? (notesExpanded ? "已展开" : "已折叠") : "在浏览器中查看")
        if notesExpanded {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Self.notes.indices, id: \.self) { index in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("•").foregroundStyle(.tertiary)
                        Text(Self.notes[index])
                            .fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                }
                Link(L10n.tr("查看全部版本 ↗", lang: langStore.language), destination: Self.historyURL)
            }
            .font(.system(size: 12))
            .lineSpacing(3)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 17)
            .padding(.bottom, 15)
            .transition(.opacity)
        }
    }
}

/// One locally observed release. Polls never present UI or postpone a reminder.
struct UpdateReminder: Codable {
    private static let key = "AgentGauge.updateReminder.v1"
    let version: String
    let build: Int
    let firstSeen: Date
    var lastShown: Date?

    private static func load(_ defaults: UserDefaults) -> Self? {
        guard let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(Self.self, from: data)
    }

    private func save(_ defaults: UserDefaults) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    private func matches(_ release: ReleaseManifest) -> Bool {
        version == release.version && build == release.build
    }

    static func observe(_ state: UpdateState, defaults: UserDefaults = .standard, now: Date = .now) {
        if case .upToDate = state { defaults.removeObject(forKey: key) }
        guard case .available(let release) = state, release.isFromSignedFeed else { return }
        if let saved = load(defaults), saved.matches(release), saved.firstSeen <= now { return }
        Self(version: release.version, build: release.build, firstSeen: now).save(defaults)
    }

    static func take(_ state: UpdateState, automatic: Bool, defaults: UserDefaults = .standard,
                     now: Date = .now) -> String? {
        guard automatic, case .available(let release) = state, release.isFromSignedFeed,
              var saved = load(defaults), saved.matches(release),
              now.timeIntervalSince(saved.firstSeen) >= 72 * 3600,
              now.timeIntervalSince(saved.lastShown ?? .distantPast) >= 7 * 86400 else { return nil }
        saved.lastShown = now
        saved.save(defaults)
        return release.version
    }
}

struct UpdateReminderCard: View {
    let version: String
    let later: () -> Void
    let review: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: "arrow.down.circle")
                .font(.system(size: 21, weight: .medium))
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 3) {
                Text("Nous v\(version) 可更新").font(.system(size: 13, weight: .semibold))
                Text("安装时会重新启动 Nous。").font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            Button("稍后", action: later).buttonStyle(SettingsSubtlePillButtonStyle())
            Button("查看更新", action: review)
                .buttonStyle(SettingsCapsuleButtonStyle(prominent: true, compact: true))
        }
        .padding(13)
        .background {
            let shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
            if opaque { shape.fill(Color(nsColor: .windowBackgroundColor)) }
            else { shape.fill(.regularMaterial) }
        }
        .overlay(RoundedRectangle(cornerRadius: 17, style: .continuous)
            .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.13), radius: 10, y: 4)
        .focusEffectDisabled()
        .accessibilityElement(children: .contain)
    }
}
