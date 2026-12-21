import AppKit
import CoreGraphics
import Observation
import SwiftUI

/// Display only. Neither these per-process aliases nor the changing digits are account keys.
struct EmailAlias {
    let prefix: String
    let suffix: String
    let tag: String
    private let seed: UInt

    init?(_ line: String) {
        guard line.contains("@") else { return nil }
        // Settings prepends the plan, the Dock appends it. Mask the entire address
        // field, including display names, plus tags and private domains.
        let fields = line.components(separatedBy: " · ")
        guard let first = fields.firstIndex(where: { $0.contains("@") }),
              let last = fields.lastIndex(where: { $0.contains("@") }) else { return nil }
        let address = fields[first].trimmingCharacters(in: .whitespacesAndNewlines)
        if first == last, address.first == "@", !address.dropFirst().contains("@") { return nil }
        prefix = fields[..<first].map { $0 + " · " }.joined()
        suffix = fields[(last + 1)...].map { " · " + $0 }.joined()
        // Swift's Hasher is randomly seeded for each process. Nothing persists.
        seed = UInt(bitPattern: address.lowercased().hashValue)
        tag = String(1000 + seed % 9000)
    }

    func masked(step: Int, generation: Int, compact: Bool = false) -> String {
        var hasher = Hasher()
        hasher.combine(seed)
        hasher.combine(step)
        // Alternate parity so two adjacent ticks never happen to look identical.
        let rolling = (UInt(bitPattern: hasher.finalize()) % 50) * 2 + UInt(step & 1)
        let digits = (rolling + UInt(generation % 100)) % 100
        let local = tag + "••\(digits / 10)\(digits % 10)"
        return compact ? local : prefix + local + "@•••.••" + suffix
    }
}

/// Shows real account identities during everyday use and masks them temporarily
/// only while an active macOS system screenshot session is in progress.
@MainActor @Observable
public final class AccountPrivacy: NSObject {
    public static let shared = AccountPrivacy()
    private static let captureBundles: Set<String> = ["com.apple.screencaptureui", "com.apple.screenshot.launcher"]
    private static let captureKeys: [CGKeyCode] = [20, 21, 23, 22] // ANSI 3, 4, 5, 6

    public private(set) var generation = 0
    public private(set) var capturing = false

    @ObservationIgnored var recoveryDelay: Duration = .milliseconds(250)
    @ObservationIgnored var shortcutHoldDelay: Duration = .milliseconds(600)
    @ObservationIgnored var maxCaptureDuration: Duration = .seconds(8)
    @ObservationIgnored var newCaptureWindow: Duration = .milliseconds(250)
    @ObservationIgnored var keyState: @MainActor (CGKeyCode) -> Bool = {
        CGEventSource.keyState(.combinedSessionState, key: $0)
    }

    @ObservationIgnored private var localMonitor: Any?
    @ObservationIgnored private var globalMonitor: Any?
    @ObservationIgnored private var keyWatchTask: Task<Void, Never>?
    @ObservationIgnored private var cooldownTask: Task<Void, Never>?
    @ObservationIgnored private var watchdogTask: Task<Void, Never>?
    @ObservationIgnored private var capturePIDs: Set<pid_t> = []
    @ObservationIgnored private var keyLatched = false
    @ObservationIgnored private var awaitingAttach = false
    @ObservationIgnored private var lastActivation: ContinuousClock.Instant?

    public func start() {
        guard localMonitor == nil, globalMonitor == nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags
            if let self { MainActor.assumeIsolated { self.modifiersChanged(flags) } }
            return event
        }
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags
            Task { @MainActor [weak self] in self?.modifiersChanged(flags) }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didActivateApplicationNotification,
                     NSWorkspace.didDeactivateApplicationNotification, NSWorkspace.didHideApplicationNotification,
                     NSWorkspace.didTerminateApplicationNotification] {
            workspace.addObserver(self, selector: #selector(applicationChanged(_:)), name: name, object: nil)
        }
        for id in Self.captureBundles {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: id) where app.isActive && !app.isHidden {
                captureChanged(pid: app.processIdentifier, running: true)
            }
        }
    }

    public func stop() {
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        localMonitor = nil
        globalMonitor = nil
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        keyWatchTask?.cancel(); keyWatchTask = nil
        cooldownTask?.cancel(); cooldownTask = nil
        watchdogTask?.cancel(); watchdogTask = nil
        capturePIDs.removeAll()
        keyLatched = false
        awaitingAttach = false
        capturing = false
    }

    func modifiersChanged(_ flags: NSEvent.ModifierFlags) {
        let mods = flags.intersection([.command, .shift, .option, .control])
        guard mods.isSuperset(of: [.command, .shift]), !mods.contains(.option) else {
            keyWatchTask?.cancel(); keyWatchTask = nil
            keyLatched = false
            return
        }
        pollCaptureKeys()
        guard keyWatchTask == nil else { return }
        keyWatchTask = Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(2.5)
            while !Task.isCancelled && ContinuousClock.now < deadline {
                do { try await Task.sleep(for: .milliseconds(12)) } catch { return }
                self?.pollCaptureKeys()
            }
            if !Task.isCancelled { self?.keyWatchTask = nil }
        }
    }

    private func pollCaptureKeys() {
        let pressed = Self.captureKeys.contains { keyState($0) }
        if pressed && !keyLatched {
            keyLatched = true
            activateCapture(fromShortcut: true)
        } else if !pressed {
            keyLatched = false
        }
    }

    @objc private func applicationChanged(_ note: Notification) {
        guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
        if [NSWorkspace.didTerminateApplicationNotification, NSWorkspace.didDeactivateApplicationNotification,
            NSWorkspace.didHideApplicationNotification].contains(note.name) {
            captureChanged(pid: app.processIdentifier, running: false)
        } else if let id = app.bundleIdentifier, Self.captureBundles.contains(id) {
            captureChanged(pid: app.processIdentifier, running: true)
        }
    }

    func captureChanged(pid: pid_t, running: Bool) {
        if running {
            let inserted = capturePIDs.insert(pid).inserted
            if !inserted && capturing && cooldownTask == nil { return armWatchdog() }
            activateCapture(fromShortcut: false)
            armWatchdog()
        } else if capturePIDs.remove(pid) != nil, capturePIDs.isEmpty {
            watchdogTask?.cancel(); watchdogTask = nil
            awaitingAttach = false
            scheduleCooldown(after: recoveryDelay)
        }
    }

    private func activateCapture(fromShortcut: Bool) {
        let now = ContinuousClock.now
        let inWindow = lastActivation.map { now - $0 < newCaptureWindow } ?? false
        let merged = inWindow && ((awaitingAttach && !fromShortcut) || (capturing && cooldownTask == nil))
        if !capturing || !merged {
            generation += 1
            lastActivation = now
        }
        awaitingAttach = fromShortcut && capturePIDs.isEmpty
        capturing = true
        cooldownTask?.cancel(); cooldownTask = nil
        if capturePIDs.isEmpty { scheduleCooldown(after: shortcutHoldDelay) }
    }

    private func armWatchdog() {
        watchdogTask?.cancel()
        let timeout = maxCaptureDuration
        watchdogTask = Task { [weak self] in
            do { try await Task.sleep(for: timeout) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.capturePIDs = self.capturePIDs.filter {
                guard let app = NSRunningApplication(processIdentifier: $0), !app.isTerminated, !app.isHidden else { return false }
                return app.isActive
            }
            if self.capturePIDs.isEmpty {
                self.watchdogTask = nil
                self.scheduleCooldown(after: self.recoveryDelay)
            } else {
                self.armWatchdog()
            }
        }
    }

    private func scheduleCooldown(after delay: Duration) {
        cooldownTask?.cancel()
        cooldownTask = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            guard let self, !Task.isCancelled, self.capturePIDs.isEmpty else { return }
            self.cooldownTask = nil
            self.awaitingAttach = false
            self.capturing = false
        }
    }

    // Diagnostics remain redacted even when no screenshot is active.
    private nonisolated static let embedded = try! NSRegularExpression(
        pattern: #"(?:"[^"\r\n]+"|[^\s@<>()\[\],;:，；：、]+)@[^\s@<>()\[\],;:，；：、]+"#
    )
    public nonisolated static func redacted(_ text: String) -> String {
        guard text.contains("@") else { return text }
        return embedded.stringByReplacingMatches(
            in: text,
            range: NSRange(text.startIndex..., in: text),
            withTemplate: "••••@•••.••"
        )
    }
}

public struct PrivateAccountText: View {
    private let source: String
    private let alias: EmailAlias?
    private let compact: Bool
    private let privacy: AccountPrivacy
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ source: String, compact: Bool = false) {
        self.source = source
        self.alias = EmailAlias(source)
        self.compact = compact
        self.privacy = .shared
    }

    private static func maskedAccessibilityLabel(for alias: EmailAlias) -> String {
        "\(alias.prefix)邮箱已隐藏，账号 \(alias.tag)\(alias.suffix)"
    }

    public var body: some View {
        if let alias {
            Group {
                if privacy.capturing {
                    mask(alias)
                        .transition(.identity)
                } else {
                    Text(verbatim: source)
                        .transition(.identity)
                }
            }
            .monospacedDigit()
            .privacySensitive()
            .transaction { $0.animation = nil }
        } else {
            Text(verbatim: source).help(source)
        }
    }

    @ViewBuilder
    private func mask(_ alias: EmailAlias) -> some View {
        let label = Self.maskedAccessibilityLabel(for: alias)
        let generation = privacy.generation
        if reduceMotion {
            Text(verbatim: alias.masked(step: 0, generation: generation, compact: compact))
                .accessibilityLabel(label)
        } else {
            // Anchor every window to the same ticks and only animate masked digits.
            let interval = 0.5
            let now = Date.now.timeIntervalSinceReferenceDate
            let start = Date(timeIntervalSinceReferenceDate: (now / interval).rounded(.down) * interval)
            TimelineView(.periodic(from: start, by: interval)) { context in
                let step = Int(context.date.timeIntervalSinceReferenceDate / interval)
                Text(verbatim: alias.masked(step: step, generation: generation, compact: compact))
                    .contentTransition(.numericText())
                    .animation(.easeOut(duration: 0.16), value: step)
                    .accessibilityLabel(label)
            }
        }
    }
}
