import AppKit
import ApplicationServices
import Foundation

struct GeminiNativeQuotaRead: Sendable {
    let pid: pid_t
    let snapshot: QuotaSnapshot?
}

enum GeminiNativeQuotaReader {
    static let sourceName = "Gemini 客户端用量限额"
    private static let panelTitle = #"(?i)^(?:用量限额|用量限額|用量上限|使用限额|使用限額|使用上限|Usage limits)$"#
    private static let currentHeading = #"(?i)(?:当前用量|当前使用量|目前用量|目前使用量|Current\s+usage)"#
    private static let weeklyHeading = #"(?i)(?:每周限额|每周上限|每週限額|每週上限|Weekly\s+limits?)"#
    private static let creditsHeading = #"(?i)(?:使用\s*AI\s*(?:点数|點數|积分|積分)|Use\s+AI\s+credits|高级设置|進階設定|Advanced settings)"#
    private static let usagePattern = #"(?i)(?:已使用|已用)\s*([0-9]+(?:[.,][0-9]+)?)\s*[%％]|([0-9]+(?:[.,][0-9]+)?)\s*[%％]\s*(?:used\b|已使用|已用)"#
    private static let usageRegex = try! NSRegularExpression(pattern: usagePattern)
    private static let resetHeading = #"(?i)(?:(?:重置时间|重置時間|重設時間)\s*[：:]?|\bResets?\s+(?:at\b|on\b|in\b)|\bResets?\s*[：:])"#

    static func fetch() async -> GeminiNativeQuotaRead? {
        let pid = await MainActor.run {
            AgentID.gemini.bundleIdentifiers.lazy
                .compactMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first?.processIdentifier }
                .first
        }
        guard let pid, !Task.isCancelled else { return nil }
        return await Task.detached(priority: .utility) {
            guard AXIsProcessTrusted() else { return nil as GeminiNativeQuotaRead? }
            return GeminiNativeQuotaRead(pid: pid, snapshot: readPanel(pid: pid))
        }.value
    }

    private static func readPanel(pid: pid_t) -> QuotaSnapshot? {
        let deadline = ProcessInfo.processInfo.systemUptime + 1.25
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.15)
        var windowsValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windowsValue) == .success,
              let windows = windowsValue as? [AXUIElement] else { return nil }

        for window in windows.prefix(8) {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return nil }
            AXUIElementSetMessagingTimeout(window, 0.15)
            var titleValue: CFTypeRef?
            guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue) == .success,
                  let title = titleValue as? String,
                  title.trimmingCharacters(in: .whitespacesAndNewlines).range(of: panelTitle, options: .regularExpression) != nil else { continue }
            return snapshot(from: labels(in: window, deadline: deadline))
        }
        return nil
    }

    private static func labels(in window: AXUIElement, deadline: TimeInterval) -> [String] {
        let attributes = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXChildrenAttribute]
        var pending = [window]
        var labels: [String] = []
        for _ in 0..<100 {
            guard ProcessInfo.processInfo.systemUptime < deadline, let node = pending.popLast() else { break }
            AXUIElementSetMessagingTimeout(node, 0.15)
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(node, attributes as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &values) == .success,
                  let values = values as? [Any], values.count == attributes.count else { continue }
            if let text = values.prefix(3).compactMap({ ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) })
                .first(where: { !$0.isEmpty && $0.count <= 1_000 }), labels.last != text {
                labels.append(text)
            }
            if let children = values[3] as? [AXUIElement] {
                pending.append(contentsOf: children.prefix(100).reversed())
            }
        }
        return labels
    }

    static func snapshot(from labels: [String]) -> QuotaSnapshot? {
        let text = labels.joined(separator: "\n")
        guard let currentTitle = text.range(of: currentHeading, options: .regularExpression),
              let weeklyTitle = text.range(of: weeklyHeading, options: .regularExpression, range: currentTitle.upperBound..<text.endIndex) else { return nil }
        let weeklyTail = text[weeklyTitle.upperBound...]
        let weeklyEnd = weeklyTail.range(of: creditsHeading, options: .regularExpression)?.lowerBound ?? weeklyTail.endIndex
        let currentText = String(text[currentTitle.upperBound..<weeklyTitle.lowerBound].prefix(260))
        let weeklyText = String(weeklyTail[..<weeklyEnd].prefix(260))

        guard let currentUsed = usedPercentage(in: currentText), let weeklyUsed = usedPercentage(in: weeklyText) else { return nil }
        let weeklyIsPrimary = weeklyUsed > currentUsed
        let current = QuotaWindow(label: "当前用量窗口", remainingPercent: 100 - currentUsed,
                                  resetText: resetText(in: currentText), isPrimary: !weeklyIsPrimary)
        let weekly = QuotaWindow(label: "每周限额", remainingPercent: 100 - weeklyUsed,
                                 resetText: resetText(in: weeklyText), isPrimary: weeklyIsPrimary)
        let windows = weeklyIsPrimary ? [weekly, current] : [current, weekly]
        let primary = windows[0]
        return QuotaSnapshot(agentID: .gemini, remainingPercent: primary.remainingPercent,
                             primaryLabel: primary.label, resetText: primary.resetText, windows: windows,
                             isWorking: true, sourceDescription: sourceName)
    }

    private static func usedPercentage(in text: String) -> Double? {
        let matches = usageRegex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        let values = matches.compactMap { match -> Double? in
            guard let range = Range(match.range(at: 1), in: text) ?? Range(match.range(at: 2), in: text) else { return nil }
            return Double(text[range].replacingOccurrences(of: ",", with: "."))
        }
        // A progress bar and its label can repeat the same value.
        guard let first = values.first, (0...100).contains(first), values.allSatisfy({ $0 == first }) else { return nil }
        return first
    }

    private static func resetText(in text: String) -> String? {
        guard let heading = text.range(of: resetHeading, options: .regularExpression) else { return nil }
        let tail = text[heading.upperBound...].drop(while: { $0.isWhitespace })
        let line = tail.prefix(while: { !$0.isNewline })
        let end = line.range(of: usagePattern, options: .regularExpression)?.lowerBound ?? line.endIndex
        return line[..<end].trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }
}

/// Keep the last observed panel reading through brief AX misses without treating it as a new reading.
enum GeminiNativeQuotaState {
    struct Presentation {
        let snapshot: QuotaSnapshot
        let isFresh: Bool
    }

    case undiscovered
    case reading(pid_t, QuotaSnapshot)
    case waitingForPanel

    mutating func present(_ read: GeminiNativeQuotaRead?, now: Date = Date()) -> Presentation? {
        if let read, let snapshot = read.snapshot {
            self = .reading(read.pid, snapshot)
            return Presentation(snapshot: snapshot, isFresh: true)
        }
        if case .undiscovered = self { return nil }

        if case let .reading(pid, previous) = self, read?.pid == pid,
           (0..<300).contains(now.timeIntervalSince(previous.updatedAt)),
           previous.windows.allSatisfy({ $0.resetsAt.map { now < $0 } ?? true }) {
            return Presentation(snapshot: QuotaSnapshot(
                agentID: .gemini,
                remainingPercent: previous.remainingPercent,
                primaryLabel: previous.primaryLabel,
                resetText: previous.resetText,
                windows: previous.windows,
                isWorking: previous.isWorking,
                sourceDescription: "\(GeminiNativeQuotaReader.sourceName)（上次读取）",
                updatedAt: previous.updatedAt
            ), isFresh: false)
        }

        self = .waitingForPanel
        return Presentation(snapshot: QuotaSnapshot(
            agentID: .gemini, remainingPercent: nil,
            sourceDescription: GeminiNativeQuotaReader.sourceName,
            errorMessage: "请打开 Gemini 客户端的「用量限额」面板后刷新"
        ), isFresh: false)
    }
}
