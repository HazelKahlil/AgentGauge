import Foundation

/// Pure burn-rate projection for rolling or fixed-length quota windows.
/// Only projects when the provider genuinely states (or structurally defines) the window length (`reportsLength == true`),
/// at least 3% of the window has elapsed (suppressing noisy cold-start spikes), and current pace would exhaust quota
/// meaningfully before the window resets.
public enum QuotaBurnRate {
    public struct Forecast: Sendable, Equatable, Codable {
        public let windowLabel: String
        public let timeToExhaustion: TimeInterval
        public let exhaustsAt: Date
        public let resetsAt: Date
        /// Rounded human-readable projection, e.g. `"按当前速率约 1.5h 后耗尽"`
        public let formattedSummary: String
        /// Compact tag for tight popover / hover badges, e.g. `"约 45m 耗尽"`
        public let compactTag: String
        /// True when projected exhaustion is within 2 hours.
        public let isImminent: Bool

        public init(
            windowLabel: String,
            timeToExhaustion: TimeInterval,
            exhaustsAt: Date,
            resetsAt: Date,
            formattedSummary: String,
            compactTag: String,
            isImminent: Bool
        ) {
            self.windowLabel = windowLabel
            self.timeToExhaustion = timeToExhaustion
            self.exhaustsAt = exhaustsAt
            self.resetsAt = resetsAt
            self.formattedSummary = formattedSummary
            self.compactTag = compactTag
            self.isImminent = isImminent
        }
    }

    public static let minimumElapsedFraction: Double = 0.03
    public static let minimumUsedFraction: Double = 0.03
    /// Only alert when projected exhaustion lands before reset with a meaningful safety margin (5 min)
    /// and within a practical lookahead horizon (or before 95% of remaining window elapses).
    public static let imminentHorizonSeconds: TimeInterval = 2 * 3600

    public static func forecast(
        for window: QuotaWindow,
        now: Date = Date()
    ) -> Forecast? {
        guard window.reportsLength,
              !window.isExhausted,
              let windowSeconds = window.windowSeconds, windowSeconds > 0,
              let resetsAt = window.resetsAt else {
            return nil
        }

        let remainingSeconds = resetsAt.timeIntervalSince(now)
        let totalSeconds = Double(windowSeconds)
        guard remainingSeconds > 300, remainingSeconds < totalSeconds else {
            return nil
        }

        let elapsedSeconds = totalSeconds - remainingSeconds
        let elapsedFraction = elapsedSeconds / totalSeconds
        guard elapsedFraction >= minimumElapsedFraction else {
            return nil
        }

        let remainingFraction = max(0, min(1, window.remainingPercent / 100.0))
        let usedFraction = 1.0 - remainingFraction
        guard remainingFraction > 0.005, usedFraction >= minimumUsedFraction else {
            return nil
        }

        let burnRatePerSecond = usedFraction / elapsedSeconds
        guard burnRatePerSecond.isFinite, burnRatePerSecond > 0 else { return nil }

        let timeToExhaustion = remainingFraction / burnRatePerSecond
        guard timeToExhaustion.isFinite, timeToExhaustion > 0 else { return nil }

        // Must genuinely run out before the window resets (with at least 5 minutes margin)
        guard timeToExhaustion + 300 < remainingSeconds else {
            return nil
        }

        let exhaustsAt = now.addingTimeInterval(timeToExhaustion)
        let isImminent = timeToExhaustion <= imminentHorizonSeconds
        let roundedText = formatRoundedDuration(timeToExhaustion)

        return Forecast(
            windowLabel: window.label,
            timeToExhaustion: timeToExhaustion,
            exhaustsAt: exhaustsAt,
            resetsAt: resetsAt,
            formattedSummary: "按当前速率约 \(roundedText) 后耗尽",
            compactTag: "约 \(roundedText) 耗尽",
            isImminent: isImminent
        )
    }

    public static func formatRoundedDuration(_ seconds: TimeInterval) -> String {
        let mins = max(5, Int((seconds / 60.0).rounded()))
        if mins < 60 {
            let rounded5 = max(5, ((mins + 2) / 5) * 5)
            if rounded5 >= 60 { return "1h" }
            return "\(rounded5)m"
        }
        let hours = seconds / 3600.0
        if hours < 24.0 {
            let halfHours = (hours * 2.0).rounded() / 2.0
            if halfHours.truncatingRemainder(dividingBy: 1.0) < 0.05 {
                return "\(Int(halfHours))h"
            }
            return String(format: "%.1fh", halfHours)
        }
        let days = Int((hours / 24.0).rounded())
        return "\(max(1, days))d"
    }
}

public extension QuotaSnapshot {
    /// Returns the most urgent burn-rate exhaustion forecast across this snapshot's windows, if any.
    func urgentBurnRateForecast(now: Date = Date()) -> QuotaBurnRate.Forecast? {
        let candidates = windows.compactMap { QuotaBurnRate.forecast(for: $0, now: now) }
        return candidates.min(by: { $0.timeToExhaustion < $1.timeToExhaustion })
    }
}
