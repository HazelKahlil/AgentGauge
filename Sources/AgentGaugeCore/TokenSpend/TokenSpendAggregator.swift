import Foundation
import SwiftUI

// MARK: - Single-Arithmetic Aggregator & Live @MainActor TokenSpendStore

public enum TokenSpendAggregator {
    /// Holds one full local scan across all clients so span/client filtering re-aggregates in <2ms.
    public struct ScanBundle: Sendable {
        public let scannedAt: Date
        public let scanDurationMs: Int
        public let clientResults: [TokenSpendReaders.ClientScanResult]

        public init(
            scannedAt: Date = Date(),
            scanDurationMs: Int = 0,
            clientResults: [TokenSpendReaders.ClientScanResult]
        ) {
            self.scannedAt = scannedAt
            self.scanDurationMs = scanDurationMs
            self.clientResults = clientResults
        }

        public static let empty = ScanBundle(scannedAt: .distantPast, scanDurationMs: 0, clientResults: [])
    }

    /// Runs a full local scan of all detected clients off the main thread.
    public static func scanLocal(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> ScanBundle {
        let t0 = Date()
        let results = TokenSpendReaders.scanAll(home: home, environment: environment)
        let ms = max(1, Int((Date().timeIntervalSince(t0) * 1000).rounded()))
        return ScanBundle(scannedAt: Date(), scanDurationMs: ms, clientResults: results)
    }

    /// Aggregates a `ScanBundle` into a `TokenSpendReport` using ONE unified pricing & bucketing pass.
    public static func buildReport(
        from bundle: ScanBundle,
        span: TokenSpendSpan,
        clientFilter: TokenSpendClient? = nil,
        now: Date = Date(),
        calendar: Calendar = .current,
        extraCatalog: [String: ModelAPIPricing] = [:]
    ) -> TokenSpendReport {
        let todayStart = calendar.startOfDay(for: now)
        let spanStart: Date? = {
            switch span {
            case .today: return todayStart
            case .sevenDays: return calendar.date(byAdding: .day, value: -6, to: todayStart)
            case .thirtyDays: return calendar.date(byAdding: .day, value: -29, to: todayStart)
            case .allTime: return nil
            }
        }()
        let heatmapStart = calendar.date(byAdding: .day, value: -111, to: todayStart) ?? todayStart

        var totalTokens = TokenBreakdown()
        var totalCost = TokenCostBreakdown()
        var totalUnpricedTokens = 0
        var unpricedModelSet: Set<String> = []
        var totalEvents = 0

        var dayTokens: [Date: TokenBreakdown] = [:]
        var dayCosts: [Date: TokenCostBreakdown] = [:]
        var dayUnpriced: [Date: Int] = [:]
        var dayEvents: [Date: Int] = [:]

        var heatmapTokens: [Date: TokenBreakdown] = [:]
        var heatmapCosts: [Date: TokenCostBreakdown] = [:]
        var heatmapUnpriced: [Date: Int] = [:]
        var heatmapEvents: [Date: Int] = [:]

        var hourTokens: [Int: TokenBreakdown] = [:]
        var hourCosts: [Int: TokenCostBreakdown] = [:]
        var hourEvents: [Int: Int] = [:]

        var clientTokens: [TokenSpendClient: TokenBreakdown] = [:]
        var clientCosts: [TokenSpendClient: TokenCostBreakdown] = [:]
        var clientUnpriced: [TokenSpendClient: Int] = [:]
        var clientEvents: [TokenSpendClient: Int] = [:]

        var modelTokens: [String: TokenBreakdown] = [:]
        var modelCosts: [String: TokenCostBreakdown] = [:]
        var modelDisplay: [String: String] = [:]
        var modelPriced: [String: Bool] = [:]
        var modelEvents: [String: Int] = [:]

        var auditEntries: [TokenSpendAuditEntry] = []
        var hasPartial = false
        var hasSkippedZst = false

        // Cache resolved pricing per raw model ID during this build pass
        var priceMemo: [String: (canonicalKey: String, pricing: ModelAPIPricing)?] = [:]
        func lookupPrice(_ rawModel: String) -> (canonicalKey: String, pricing: ModelAPIPricing)? {
            if let cached = priceMemo[rawModel] { return cached }
            let resolved = TokenSpendPricing.resolve(rawModel, extraCatalog: extraCatalog)
            priceMemo[rawModel] = resolved
            return resolved
        }

        for clientRes in bundle.clientResults {
            if clientRes.compressedSkipped > 0 { hasSkippedZst = true }
            var auditTokens = 0
            var auditUnpriced = 0
            var auditCostUSD = 0.0

            for ev in clientRes.events {
                if ev.isPartial { hasPartial = true }
                let resolved = lookupPrice(ev.modelID)
                let evCost = resolved.map { $0.pricing.costBreakdown(for: ev.tokens) } ?? TokenCostBreakdown()
                let evUnpriced = (resolved == nil) ? ev.tokens.total : ev.tokens.unclassified

                auditTokens += ev.tokens.total
                auditUnpriced += evUnpriced
                auditCostUSD += evCost.total

                // Filter client for heatmap & report if user drilled into one client
                if let filter = clientFilter, ev.client != filter { continue }

                let evDay = calendar.startOfDay(for: ev.timestamp)
                if evDay >= heatmapStart && evDay <= todayStart {
                    heatmapTokens[evDay] = (heatmapTokens[evDay] ?? TokenBreakdown()) + ev.tokens
                    heatmapCosts[evDay] = (heatmapCosts[evDay] ?? TokenCostBreakdown()) + evCost
                    heatmapUnpriced[evDay, default: 0] += evUnpriced
                    heatmapEvents[evDay, default: 0] += 1
                }

                // Check selected span
                if let start = spanStart, ev.timestamp < start { continue }

                totalTokens = totalTokens + ev.tokens
                totalCost = totalCost + evCost
                totalUnpricedTokens += evUnpriced
                totalEvents += 1
                if resolved == nil {
                    unpricedModelSet.insert(ev.modelID)
                }

                dayTokens[evDay] = (dayTokens[evDay] ?? TokenBreakdown()) + ev.tokens
                dayCosts[evDay] = (dayCosts[evDay] ?? TokenCostBreakdown()) + evCost
                dayUnpriced[evDay, default: 0] += evUnpriced
                dayEvents[evDay, default: 0] += 1

                if evDay == todayStart {
                    let hr = calendar.component(.hour, from: ev.timestamp)
                    hourTokens[hr] = (hourTokens[hr] ?? TokenBreakdown()) + ev.tokens
                    hourCosts[hr] = (hourCosts[hr] ?? TokenCostBreakdown()) + evCost
                    hourEvents[hr, default: 0] += 1
                }

                clientTokens[ev.client] = (clientTokens[ev.client] ?? TokenBreakdown()) + ev.tokens
                clientCosts[ev.client] = (clientCosts[ev.client] ?? TokenCostBreakdown()) + evCost
                clientUnpriced[ev.client, default: 0] += evUnpriced
                clientEvents[ev.client, default: 0] += 1

                let mKey = resolved?.canonicalKey ?? TokenSpendPricing.normalizeModelID(ev.modelID)
                let mName = resolved?.pricing.displayName ?? (mKey.isEmpty ? "Unknown" : mKey)
                modelTokens[mKey] = (modelTokens[mKey] ?? TokenBreakdown()) + ev.tokens
                modelCosts[mKey] = (modelCosts[mKey] ?? TokenCostBreakdown()) + evCost
                modelDisplay[mKey] = mName
                modelPriced[mKey] = (resolved != nil)
                modelEvents[mKey, default: 0] += 1
            }

            if clientRes.filesScanned > 0 || !clientRes.events.isEmpty || clientRes.compressedSkipped > 0 {
                auditEntries.append(TokenSpendAuditEntry(
                    client: clientRes.client,
                    filesScanned: clientRes.filesScanned,
                    rawEvents: clientRes.rawEvents,
                    countedEvents: clientRes.events.count,
                    duplicatesDropped: clientRes.duplicatesDropped,
                    forkReplaysDropped: clientRes.forkReplaysDropped,
                    compressedDecoded: clientRes.compressedDecoded,
                    compressedSkipped: clientRes.compressedSkipped,
                    totalTokens: auditTokens,
                    unpricedTokens: auditUnpriced,
                    costUSD: auditCostUSD,
                    note: clientRes.note
                ))
            }
        }

        // Build continuous gap-filled daily series for selected span
        let chartStart: Date = {
            switch span {
            case .today: return calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
            case .sevenDays: return calendar.date(byAdding: .day, value: -6, to: todayStart) ?? todayStart
            case .thirtyDays: return calendar.date(byAdding: .day, value: -29, to: todayStart) ?? todayStart
            case .allTime:
                let earliest = dayTokens.keys.min() ?? (calendar.date(byAdding: .day, value: -29, to: todayStart) ?? todayStart)
                return min(earliest, todayStart)
            }
        }()

        var days: [TokenSpendDayBucket] = []
        var cursor = chartStart
        while cursor <= todayStart {
            days.append(TokenSpendDayBucket(
                date: cursor,
                tokens: dayTokens[cursor] ?? TokenBreakdown(),
                cost: dayCosts[cursor] ?? TokenCostBreakdown(),
                unpricedTokens: dayUnpriced[cursor] ?? 0,
                eventsCount: dayEvents[cursor] ?? 0
            ))
            guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = calendar.startOfDay(for: next)
        }

        // 24-hour today buckets
        let todayHours = (0..<24).map { hr in
            TokenSpendHourBucket(
                hour: hr,
                tokens: hourTokens[hr] ?? TokenBreakdown(),
                cost: hourCosts[hr] ?? TokenCostBreakdown(),
                eventsCount: hourEvents[hr] ?? 0
            )
        }

        // 16-week (112 days) continuous Braun heatmap buckets
        var heatmapDays: [TokenSpendDayBucket] = []
        var hCur = heatmapStart
        while hCur <= todayStart {
            heatmapDays.append(TokenSpendDayBucket(
                date: hCur,
                tokens: heatmapTokens[hCur] ?? TokenBreakdown(),
                cost: heatmapCosts[hCur] ?? TokenCostBreakdown(),
                unpricedTokens: heatmapUnpriced[hCur] ?? 0,
                eventsCount: heatmapEvents[hCur] ?? 0
            ))
            guard let next = calendar.date(byAdding: .day, value: 1, to: hCur) else { break }
            hCur = calendar.startOfDay(for: next)
        }

        // Active days & current streak (counting backwards from today or yesterday)
        let activeDaysCount = dayTokens.values.filter { $0.total > 0 }.count
        var streak = 0
        var sDay = todayStart
        if (heatmapTokens[sDay]?.total ?? 0) == 0,
           let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
           (heatmapTokens[yesterday]?.total ?? 0) > 0 {
            sDay = yesterday
        }
        while (heatmapTokens[sDay]?.total ?? 0) > 0 {
            streak += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: sDay) else { break }
            sDay = calendar.startOfDay(for: prev)
        }

        // Ranked clients & models
        let denomCost = max(totalCost.total, 0.000001)
        let denomTok = max(Double(totalTokens.total), 1.0)

        let clients: [TokenSpendClientSummary] = clientTokens.keys.map { c in
            let t = clientTokens[c] ?? TokenBreakdown()
            let co = clientCosts[c] ?? TokenCostBreakdown()
            return TokenSpendClientSummary(
                client: c,
                tokens: t,
                cost: co,
                unpricedTokens: clientUnpriced[c] ?? 0,
                eventsCount: clientEvents[c] ?? 0,
                costShare: totalCost.total > 0 ? (co.total / denomCost) : (Double(t.total) / denomTok),
                tokenShare: Double(t.total) / denomTok
            )
        }.sorted { lhs, rhs in
            if abs(lhs.cost.total - rhs.cost.total) > 0.0001 { return lhs.cost.total > rhs.cost.total }
            return lhs.tokens.total > rhs.tokens.total
        }

        let models: [TokenSpendModelSummary] = modelTokens.keys.map { key in
            let t = modelTokens[key] ?? TokenBreakdown()
            let co = modelCosts[key] ?? TokenCostBreakdown()
            return TokenSpendModelSummary(
                modelKey: key,
                displayName: modelDisplay[key] ?? key,
                tokens: t,
                cost: co,
                isPriced: modelPriced[key] ?? false,
                eventsCount: modelEvents[key] ?? 0,
                costShare: totalCost.total > 0 ? (co.total / denomCost) : (Double(t.total) / denomTok),
                tokenShare: Double(t.total) / denomTok
            )
        }.sorted { lhs, rhs in
            if abs(lhs.cost.total - rhs.cost.total) > 0.0001 { return lhs.cost.total > rhs.cost.total }
            return lhs.tokens.total > rhs.tokens.total
        }

        auditEntries.sort {
            if abs($0.costUSD - $1.costUSD) > 0.001 { return $0.costUSD > $1.costUSD }
            return $0.totalTokens > $1.totalTokens
        }

        return TokenSpendReport(
            span: span,
            clientFilter: clientFilter,
            generatedAt: bundle.scannedAt,
            scanDurationMs: bundle.scanDurationMs,
            totalTokens: totalTokens,
            totalCost: totalCost,
            unpricedTokens: totalUnpricedTokens,
            unpricedModels: unpricedModelSet.sorted(),
            eventsCount: totalEvents,
            activeDays: activeDaysCount,
            currentStreakDays: streak,
            days: days,
            todayHours: todayHours,
            heatmapDays: heatmapDays,
            clients: clients,
            models: models,
            audit: auditEntries,
            hasPartialSources: hasPartial,
            hasSkippedCompressedFiles: hasSkippedZst
        )
    }
}

/// Observable store driving both the Menu Bar `花费` tab and the spacious Deep-Dive Sheet.
@MainActor
public final class TokenSpendStore: ObservableObject {
    public static let shared = TokenSpendStore()

    @Published public var selectedSpan: TokenSpendSpan = .sevenDays {
        didSet { rebuildReport() }
    }
    @Published public var clientFilter: TokenSpendClient? = nil {
        didSet { rebuildReport() }
    }
    @Published public var currency: TokenSpendCurrency = {
        if let raw = UserDefaults.standard.string(forKey: "AgentGauge.tokenSpendCurrency"),
           let c = TokenSpendCurrency(rawValue: raw) {
            return c
        }
        return .usd
    }() {
        didSet {
            UserDefaults.standard.set(currency.rawValue, forKey: "AgentGauge.tokenSpendCurrency")
        }
    }
    @Published public private(set) var isScanning: Bool = false
    @Published public private(set) var report: TokenSpendReport = .empty()
    @Published public private(set) var hasScannedOnce: Bool = false

    private var lastBundle: TokenSpendAggregator.ScanBundle = .empty
    private var livePrices: [String: ModelAPIPricing] = [:]
    private var scanTask: Task<Void, Never>?

    public init() {}

    /// Injects a pre-scanned bundle & pricing table (used by tests and offline preview rendering).
    public func loadBundle(
        _ bundle: TokenSpendAggregator.ScanBundle,
        prices: [String: ModelAPIPricing] = [:],
        span: TokenSpendSpan? = nil
    ) {
        self.lastBundle = bundle
        self.livePrices = prices
        self.hasScannedOnce = true
        if let span { self.selectedSpan = span }
        rebuildReport()
    }

    public func ensureLoaded() {
        guard !hasScannedOnce, !isScanning else { return }
        rescan()
    }

    public func rescan() {
        scanTask?.cancel()
        isScanning = true
        scanTask = Task { [weak self] in
            async let pricesTask = TokenSpendPricingCatalog.shared.loadPrices()
            async let bundleTask = Task.detached(priority: .utility) {
                TokenSpendAggregator.scanLocal()
            }.value
            let (prices, bundle) = await (pricesTask, bundleTask)
            guard !Task.isCancelled, let self else { return }
            self.livePrices = prices
            self.lastBundle = bundle
            self.hasScannedOnce = true
            self.isScanning = false
            self.rebuildReport()
        }
    }

    public func toggleCurrency() {
        currency = (currency == .usd) ? .cny : .usd
    }

    private func rebuildReport() {
        report = TokenSpendAggregator.buildReport(
            from: lastBundle,
            span: selectedSpan,
            clientFilter: clientFilter,
            extraCatalog: livePrices
        )
    }
}
