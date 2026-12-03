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

    /// Runs a full (or incremental cached) local scan of all detected clients off the main thread.
    /// Rolls up post-dedup events into exact 15-minute UTC buckets so `@MainActor` span/filter switches stay <1ms.
    public static func scanLocal(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        cacheURL: URL? = TokenSpendFileCache.defaultCacheURL(),
        existingCache: LockedTokenSpendFileCache? = nil
    ) -> ScanBundle {
        let t0 = Date()
        let rawResults = TokenSpendReaders.scanAll(
            home: home,
            environment: environment,
            cacheURL: cacheURL,
            existingCache: existingCache
        )
        let compactResults = rawResults.map { r in
            TokenSpendReaders.ClientScanResult(
                client: r.client,
                events: TokenSpendFileCache.rollUp15Min(r.events),
                filesScanned: r.filesScanned,
                rawEvents: r.rawEvents,
                duplicatesDropped: r.duplicatesDropped,
                forkReplaysDropped: r.forkReplaysDropped,
                compressedDecoded: r.compressedDecoded,
                compressedSkipped: r.compressedSkipped,
                note: r.note
            )
        }
        let ms = max(1, Int((Date().timeIntervalSince(t0) * 1000).rounded()))
        return ScanBundle(scannedAt: Date(), scanDurationMs: ms, clientResults: compactResults)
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
        var allActiveDays: Set<Date> = []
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

        // Memoize local calendar day & hour per 15-minute UTC slot (avoids 70K+ ICU Calendar allocations)
        var slotDayHourMemo: [Int64: (day: Date, hour: Int)] = [:]
        func dayAndHour(for date: Date) -> (day: Date, hour: Int) {
            let slot = Int64(floor(date.timeIntervalSince1970 / 900.0))
            if let hit = slotDayHourMemo[slot] { return hit }
            let day = calendar.startOfDay(for: date)
            let hour = calendar.component(.hour, from: date)
            let res = (day, hour)
            slotDayHourMemo[slot] = res
            return res
        }

        for clientRes in bundle.clientResults {
            if clientRes.compressedSkipped > 0 { hasSkippedZst = true }
            var auditTokens = 0
            var auditUnpriced = 0
            var auditCostUSD = 0.0
            var auditCounted = 0

            for ev in clientRes.events {
                if ev.isPartial { hasPartial = true }
                let count = max(1, ev.eventCount)
                let resolved = lookupPrice(ev.modelID)
                let evCost = resolved.map { $0.pricing.costBreakdown(for: ev.tokens) } ?? TokenCostBreakdown()
                let evUnpriced = (resolved == nil) ? ev.tokens.total : ev.tokens.unclassified

                auditTokens += ev.tokens.total
                auditUnpriced += evUnpriced
                auditCostUSD += evCost.total
                auditCounted += count

                // Filter client for heatmap, streak & report if user drilled into one client
                if let filter = clientFilter, ev.client != filter { continue }

                let (evDay, evHour) = dayAndHour(for: ev.timestamp)
                // Guard against clock-skew future timestamps so `sum(days) == totalCost` always holds.
                if evDay > todayStart { continue }
                if ev.tokens.total > 0 {
                    allActiveDays.insert(evDay)
                }
                if evDay >= heatmapStart {
                    heatmapTokens[evDay] = (heatmapTokens[evDay] ?? TokenBreakdown()) + ev.tokens
                    heatmapCosts[evDay] = (heatmapCosts[evDay] ?? TokenCostBreakdown()) + evCost
                    heatmapUnpriced[evDay, default: 0] += evUnpriced
                    heatmapEvents[evDay, default: 0] += count
                }

                // Check selected span
                if let start = spanStart, ev.timestamp < start { continue }

                totalTokens = totalTokens + ev.tokens
                totalCost = totalCost + evCost
                totalUnpricedTokens += evUnpriced
                totalEvents += count
                if resolved == nil {
                    unpricedModelSet.insert(ev.modelID)
                }

                dayTokens[evDay] = (dayTokens[evDay] ?? TokenBreakdown()) + ev.tokens
                dayCosts[evDay] = (dayCosts[evDay] ?? TokenCostBreakdown()) + evCost
                dayUnpriced[evDay, default: 0] += evUnpriced
                dayEvents[evDay, default: 0] += count

                if evDay == todayStart {
                    hourTokens[evHour] = (hourTokens[evHour] ?? TokenBreakdown()) + ev.tokens
                    hourCosts[evHour] = (hourCosts[evHour] ?? TokenCostBreakdown()) + evCost
                    hourEvents[evHour, default: 0] += count
                }

                clientTokens[ev.client] = (clientTokens[ev.client] ?? TokenBreakdown()) + ev.tokens
                clientCosts[ev.client] = (clientCosts[ev.client] ?? TokenCostBreakdown()) + evCost
                clientUnpriced[ev.client, default: 0] += evUnpriced
                clientEvents[ev.client, default: 0] += count

                let mKey = resolved?.canonicalKey ?? TokenSpendPricing.normalizeModelID(ev.modelID)
                let mName = resolved?.pricing.displayName ?? (mKey.isEmpty ? "Unknown" : mKey)
                modelTokens[mKey] = (modelTokens[mKey] ?? TokenBreakdown()) + ev.tokens
                modelCosts[mKey] = (modelCosts[mKey] ?? TokenCostBreakdown()) + evCost
                modelDisplay[mKey] = mName
                modelPriced[mKey] = (resolved != nil)
                modelEvents[mKey, default: 0] += count
            }

            if clientRes.filesScanned > 0 || !clientRes.events.isEmpty || clientRes.compressedSkipped > 0 {
                auditEntries.append(TokenSpendAuditEntry(
                    client: clientRes.client,
                    filesScanned: clientRes.filesScanned,
                    rawEvents: clientRes.rawEvents,
                    countedEvents: auditCounted,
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

        // Active days & current streak (counting backwards across FULL history, never capped at 112 days)
        let activeDaysCount = dayTokens.values.filter { $0.total > 0 }.count
        var streak = 0
        var sDay = todayStart
        if !allActiveDays.contains(sDay),
           let yesterday = calendar.date(byAdding: .day, value: -1, to: todayStart),
           allActiveDays.contains(calendar.startOfDay(for: yesterday)) {
            sDay = calendar.startOfDay(for: yesterday)
        }
        while allActiveDays.contains(sDay) {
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

/// Single-flight background coordinator that keeps `LockedTokenSpendFileCache` resident in RAM
/// (zero repeated binary plist decoding on 60s refreshes) and joins concurrent scan requests cleanly.
public actor TokenSpendScanCoordinator {
    public static let shared = TokenSpendScanCoordinator()

    private var residentCache: LockedTokenSpendFileCache?
    private var inFlightScan: Task<TokenSpendAggregator.ScanBundle, Never>?

    public func scan() async -> TokenSpendAggregator.ScanBundle {
        if let existing = inFlightScan {
            return await existing.value
        }

        let cacheURL = TokenSpendFileCache.defaultCacheURL()
        let activeCache: LockedTokenSpendFileCache
        if let existing = residentCache {
            activeCache = existing
        } else {
            let loaded = await Task.detached(priority: .utility) {
                LockedTokenSpendFileCache(TokenSpendFileCache.load(from: cacheURL))
            }.value
            residentCache = loaded
            activeCache = loaded
        }

        let task = Task.detached(priority: .utility) {
            TokenSpendAggregator.scanLocal(cacheURL: cacheURL, existingCache: activeCache)
        }
        inFlightScan = task
        let bundle = await task.value
        inFlightScan = nil
        return bundle
    }
}

/// Observable store driving both the Menu Bar `花费` tab and the spacious Deep-Dive Window.
@MainActor
public final class TokenSpendStore: ObservableObject {
    public static let shared = TokenSpendStore()

    @Published public var selectedSpan: TokenSpendSpan = .sevenDays {
        didSet {
            guard !suppressRebuild else { return }
            rebuildReport()
        }
    }
    @Published public var clientFilter: TokenSpendClient? = nil {
        didSet {
            guard !suppressRebuild else { return }
            rebuildReport()
        }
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
    private var scanGeneration: UInt64 = 0
    private var suppressRebuild = false
    private static let autoRefreshTTL: TimeInterval = 60

    public init() {}

    /// Injects a pre-scanned bundle & pricing table (used by tests and offline preview rendering).
    public func loadBundle(
        _ bundle: TokenSpendAggregator.ScanBundle,
        prices: [String: ModelAPIPricing] = [:],
        span: TokenSpendSpan? = nil
    ) {
        suppressRebuild = true
        self.lastBundle = bundle
        self.livePrices = prices
        self.hasScannedOnce = true
        if let span { self.selectedSpan = span }
        suppressRebuild = false
        rebuildReport()
    }

    /// Quietly warms the incremental cache off-main-thread right after app startup so clicking `花费` is instant (0ms).
    public func warmInBackground() {
        guard !hasScannedOnce, !isScanning else { return }
        rescan()
    }

    /// Ensures spend data is present; silently refreshes incrementally if stale (>60s) without hiding current UI.
    public func ensureLoaded() {
        if !hasScannedOnce {
            guard !isScanning else { return }
            rescan()
            return
        }
        if !isScanning && Date().timeIntervalSince(lastBundle.scannedAt) > Self.autoRefreshTTL {
            rescan()
        }
    }

    public func rescan() {
        guard !isScanning else { return }
        scanGeneration &+= 1
        let gen = scanGeneration
        isScanning = true
        Task { [weak self] in
            async let pricesTask = TokenSpendPricingCatalog.shared.loadPrices()
            async let bundleTask = TokenSpendScanCoordinator.shared.scan()
            let (prices, bundle) = await (pricesTask, bundleTask)
            guard let self, self.scanGeneration == gen else { return }
            if !prices.isEmpty {
                self.livePrices = prices
            }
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
