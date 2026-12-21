import Foundation
import UserNotifications

/// Configuration for opt-in local quota & outage notifications (OFF by default).
public struct QuotaAlertSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    /// Low-remaining threshold percentage (`25`, `20`, `10`, or `5`).
    public var lowRemainingThresholdPercent: Int
    public var notifyLowQuota: Bool
    public var notifyExhausted: Bool
    public var notifyResetRecovery: Bool
    public var notifyConsecutiveFailures: Bool
    public var notifyServiceOutage: Bool

    public init(
        enabled: Bool = false,
        lowRemainingThresholdPercent: Int = 20,
        notifyLowQuota: Bool = true,
        notifyExhausted: Bool = true,
        notifyResetRecovery: Bool = true,
        notifyConsecutiveFailures: Bool = true,
        notifyServiceOutage: Bool = true
    ) {
        self.enabled = enabled
        self.lowRemainingThresholdPercent = lowRemainingThresholdPercent
        self.notifyLowQuota = notifyLowQuota
        self.notifyExhausted = notifyExhausted
        self.notifyResetRecovery = notifyResetRecovery
        self.notifyConsecutiveFailures = notifyConsecutiveFailures
        self.notifyServiceOutage = notifyServiceOutage
    }
}

public struct QuotaAlertEvent: Sendable, Equatable {
    public enum Kind: String, Sendable, Equatable {
        case lowQuota
        case exhausted
        case resetRecovered
        case consecutiveFailures
        case serviceOutage
    }

    public let agentID: AgentID
    public let kind: Kind
    public let dedupKey: String
    public let title: String
    public let body: String

    public init(agentID: AgentID, kind: Kind, dedupKey: String, title: String, body: String) {
        self.agentID = agentID
        self.kind = kind
        self.dedupKey = dedupKey
        self.title = title
        self.body = body
    }
}

/// Pure, deterministic, offline-testable alert evaluation and deduplication state machine.
public struct QuotaAlertEngine: Codable, Sendable, Equatable {
    private struct AgentMemory: Codable, Equatable {
        var lastLowAlertCycle: String?
        var lastExhaustedAlertCycle: String?
        var wasExhaustedOrLow: Bool = false
        var consecutiveFailures: Int = 0
        var failureAlertSent: Bool = false
        var lastOutageSignature: String?
    }

    private var memory: [String: AgentMemory] = [:]

    public init() {}

    /// Evaluates a newly refreshed `QuotaSnapshot` and returns any alerts that should fire once.
    public mutating func evaluateSnapshot(
        _ snapshot: QuotaSnapshot,
        settings: QuotaAlertSettings
    ) -> [QuotaAlertEvent] {
        let key = snapshot.agentID.rawValue
        var mem = memory[key] ?? AgentMemory()
        var events: [QuotaAlertEvent] = []

        if let rem = snapshot.remainingPercent {
            // Live reading recovered -> reset failure streak
            mem.consecutiveFailures = 0
            mem.failureAlertSent = false

            let pct = QuotaSnapshot.displayPercentInt(rem)
            let cycleTag = snapshot.resetsAt.map { String(Int($0.timeIntervalSince1970)) } ?? "active"
            let threshold = max(1, min(50, settings.lowRemainingThresholdPercent))

            // 1. Exhausted (0%)
            if pct == 0 {
                if settings.enabled && settings.notifyExhausted && mem.lastExhaustedAlertCycle != cycleTag {
                    mem.lastExhaustedAlertCycle = cycleTag
                    let resetHint = snapshot.formattedCountdown()
                    events.append(QuotaAlertEvent(
                        agentID: snapshot.agentID,
                        kind: .exhausted,
                        dedupKey: "exhausted:\(key):\(cycleTag)",
                        title: "\(snapshot.agentID.shortName) 额度已耗尽",
                        body: resetHint == "—" ? "当前周期额度已用尽。" : "当前周期额度已用尽，预计 \(resetHint) 后重置。"
                    ))
                }
                mem.wasExhaustedOrLow = true
            } else if pct <= threshold {
                // 2. Low remaining threshold crossed
                if settings.enabled && settings.notifyLowQuota && mem.lastLowAlertCycle != cycleTag {
                    mem.lastLowAlertCycle = cycleTag
                    let resetHint = snapshot.formattedCountdown()
                    events.append(QuotaAlertEvent(
                        agentID: snapshot.agentID,
                        kind: .lowQuota,
                        dedupKey: "low:\(key):\(cycleTag):\(threshold)",
                        title: "\(snapshot.agentID.shortName) 剩余额度仅 \(pct)%",
                        body: resetHint == "—" ? "已低于设定的 \(threshold)% 预警线。" : "已低于 \(threshold)% 预警线，预计 \(resetHint) 后重置。"
                    ))
                }
                mem.wasExhaustedOrLow = true
            } else {
                // 3. Reset recovery (jumped back above threshold + 15% margin, e.g. >= 50%)
                if mem.wasExhaustedOrLow && pct >= max(threshold + 15, 50) {
                    if settings.enabled && settings.notifyResetRecovery {
                        events.append(QuotaAlertEvent(
                            agentID: snapshot.agentID,
                            kind: .resetRecovered,
                            dedupKey: "reset:\(key):\(cycleTag)",
                            title: "\(snapshot.agentID.shortName) 额度已恢复（\(pct)%）",
                            body: "新一轮配额已刷新，可以继续使用。"
                        ))
                    }
                    mem.wasExhaustedOrLow = false
                    mem.lastLowAlertCycle = nil
                    mem.lastExhaustedAlertCycle = nil
                }
            }
        } else if snapshot.errorMessage != nil {
            // Unavailable / error -> track consecutive failures (alert on 3rd consecutive failure)
            mem.consecutiveFailures += 1
            if settings.enabled && settings.notifyConsecutiveFailures && mem.consecutiveFailures >= 3 && !mem.failureAlertSent {
                mem.failureAlertSent = true
                events.append(QuotaAlertEvent(
                    agentID: snapshot.agentID,
                    kind: .consecutiveFailures,
                    dedupKey: "fail:\(key)",
                    title: "\(snapshot.agentID.shortName) 连续刷新失败",
                    body: snapshot.errorMessage ?? "请检查凭据或网络连接。"
                ))
            }
        }

        memory[key] = mem
        return events
    }

    /// Evaluates an official `ServiceHealthReport` and returns an outage alert once per distinct incident signature.
    public mutating func evaluateServiceHealth(
        _ report: ServiceHealthReport,
        settings: QuotaAlertSettings
    ) -> [QuotaAlertEvent] {
        let key = report.agentID.rawValue
        var mem = memory[key] ?? AgentMemory()
        var events: [QuotaAlertEvent] = []

        if !report.affectedNotifyingComponents.isEmpty {
            let sig = report.affectedNotifyingComponents
                .map { "\($0.id):\($0.state.rawValue)" }
                .sorted()
                .joined(separator: ",")
            if settings.enabled && settings.notifyServiceOutage && mem.lastOutageSignature != sig {
                mem.lastOutageSignature = sig
                events.append(QuotaAlertEvent(
                    agentID: report.agentID,
                    kind: .serviceOutage,
                    dedupKey: "outage:\(key):\(sig)",
                    title: "\(report.agentID.shortName) 官方服务异常",
                    body: report.summaryText
                ))
            }
        } else {
            mem.lastOutageSignature = nil
        }

        memory[key] = mem
        return events
    }
}

/// Dispatches `QuotaAlertEvent` via `UNUserNotificationCenter` safely (strictly guarded by `Bundle.main.bundleIdentifier != nil`
/// so headless tests and CLI executables never crash when touching UserNotifications).
public enum QuotaNotificationDispatcher {
    public static var canUseUserNotifications: Bool {
        guard let bid = Bundle.main.bundleIdentifier, !bid.isEmpty else { return false }
        return Bundle.main.bundleURL.pathExtension == "app"
    }

    public static func requestAuthorizationIfNeeded() {
        guard canUseUserNotifications else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    public static func deliver(_ events: [QuotaAlertEvent]) {
        guard !events.isEmpty, canUseUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        for event in events {
            let content = UNMutableNotificationContent()
            content.title = event.title
            content.body = event.body
            content.sound = .default
            let request = UNNotificationRequest(identifier: event.dedupKey, content: content, trigger: nil)
            center.add(request) { _ in }
        }
    }

    public static func sendTestNotification() {
        deliver([QuotaAlertEvent(
            agentID: .codex,
            kind: .lowQuota,
            dedupKey: "agentgauge.test.\(UUID().uuidString)",
            title: "\(AppIdentity.name) 通知测试",
            body: "额度预警与官方故障通知已就绪。"
        )])
    }
}
