import Foundation
import SwiftUI

// MARK: - Single-Arithmetic Aggregator & Live @MainActor TokenSpendStore

public enum TokenSpendAggregator {
    /// Holds one full local scan across all clients so span/client/account filtering re-aggregates in <2ms.
    public struct ScanBundle: Sendable {
        public let scannedAt: Date
        public let scanDurationMs: Int
        public let clientResults: [TokenSpendReaders.ClientScanResult]
        public let accountProfiles: [String: TokenSpendAccountProfile]

        public init(
            scannedAt: Date = Date(),
            scanDurationMs: Int = 0,
            clientResults: [TokenSpendReaders.ClientScanResult],
            accountProfiles: [String: TokenSpendAccountProfile] = [:]
        ) {
            self.scannedAt = scannedAt
            self.scanDurationMs = scanDurationMs
            self.clientResults = clientResults
            self.accountProfiles = accountProfiles
        }

        public static let empty = ScanBundle(scannedAt: .distantPast, scanDurationMs: 0, clientResults: [], accountProfiles: [:])
    }

    /// Runs a full (or incremental cached) local scan of all detected clients off the main thread.
    /// Rolls up post-dedup events into exact 15-minute UTC buckets so `@MainActor` span/filter switches stay <1ms.
    public static func scanLocal(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        cacheURL: URL? = TokenSpendFileCache.defaultCacheURL(),
        existingCache: LockedTokenSpendFileCache? = nil,
        registry: TokenSpendAccountRegistry? = nil,
        codexProfiles: [String: CodexAccountProfileActivity]? = nil
    ) -> ScanBundle {
        let t0 = Date()
        let isRealUserHome = home.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let effectiveRegistry: TokenSpendAccountRegistry? = registry ?? ((isRealUserHome && (cacheURL != nil || existingCache != nil)) ? .shared : nil)
        let discovered = TokenSpendAccountRegistry.discoverLocalAccounts(
            home: home,
            environment: environment,
            registry: effectiveRegistry
        )
        let rawResults = TokenSpendReaders.scanAll(
            home: home,
            environment: environment,
            cacheURL: cacheURL,
            existingCache: existingCache,
            discoveredAccounts: discovered,
            codexProfiles: codexProfiles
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
        return ScanBundle(
            scannedAt: Date(),
            scanDurationMs: ms,
            clientResults: compactResults,
            accountProfiles: discovered.profiles
        )
    }

    /// Aggregates a `ScanBundle` into a `TokenSpendReport` using ONE unified pricing & bucketing pass.
    public static func buildReport(
        from bundle: ScanBundle,
        span: TokenSpendSpan,
        clientFilter: TokenSpendClient? = nil,
        accountFilter: String? = nil,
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
            case .thisYear:
                let comps = calendar.dateComponents([.year], from: todayStart)
                return calendar.date(from: comps)
            case .allTime: return nil
            }
        }()
        let heatmapStart = calendar.date(byAdding: .day, value: -111, to: todayStart) ?? todayStart

        var totalTokens = TokenBreakdown()
        var totalCost = TokenCostBreakdown()
        var unfilteredSpanTokens = 0
        var unfilteredSpanCostUSD = 0.0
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

        var accountTokens: [String: TokenBreakdown] = [:]
        var accountCosts: [String: TokenCostBreakdown] = [:]
        var accountUnpriced: [String: Int] = [:]
        var accountEvents: [String: Int] = [:]
        var accountClient: [String: TokenSpendClient] = [:]

        var modelTokens: [String: TokenBreakdown] = [:]
        var modelCosts: [String: TokenCostBreakdown] = [:]
        var modelDisplay: [String: String] = [:]
        var modelPriced: [String: Bool] = [:]
        var modelEvents: [String: Int] = [:]

        var auditEntries: [TokenSpendAuditEntry] = []
        var allActiveDays: Set<Date> = []
        var hasPartial = false
        var hasSkippedZst = false

        // Cache resolved pricing per raw model ID during this build pass (including `miss` so unpriced IDs never re-run regex!)
        enum PriceMemoEntry {
            case hit(String, ModelAPIPricing)
            case miss
        }
        var priceMemo: [String: PriceMemoEntry] = [:]
        // A pricing miss still needs a normalized grouping key. Only compute it
        // for visible rows, once per raw ID in this report (never across catalogs).
        var unpricedKeys: [String: String] = [:]
        func unpricedKey(_ raw: String) -> String {
            if let key = unpricedKeys[raw] { return key }
            let key = TokenSpendPricing.normalizeModelID(raw)
            unpricedKeys[raw] = key
            return key
        }

        func lookupPrice(_ rawModel: String) -> (canonicalKey: String, pricing: ModelAPIPricing)? {
            if let entry = priceMemo[rawModel] {
                switch entry {
                case .hit(let key, let p): return (key, p)
                case .miss: return nil
                }
            }
            if let resolved = TokenSpendPricing.resolve(rawModel, extraCatalog: extraCatalog) {
                priceMemo[rawModel] = .hit(resolved.canonicalKey, resolved.pricing)
                return resolved
            } else {
                priceMemo[rawModel] = .miss
                return nil
            }
        }

        // Memoize local calendar day & hour per 15-minute UTC slot (avoids 70K+ ICU Calendar allocations)
        var slotDayHourMemo: [Int64: (day: Date, hour: Int)] = [:]
        // A UTC day is only a lookup hint for interleaved sessions. Always verify
        // against the calendar's half-open local day (DST, skipped midnights).
        var localDayHints: [Int64: DateInterval] = [:]
        func dayAndHour(for date: Date) -> (day: Date, hour: Int) {
            let slot = Int64(floor(date.timeIntervalSince1970 / 900.0))
            if let hit = slotDayHourMemo[slot] { return hit }
            let hintKey = slot / 96
            let day: Date
            if let interval = localDayHints[hintKey], date >= interval.start, date < interval.end {
                day = interval.start
            } else if let interval = calendar.dateInterval(of: .day, for: date) {
                localDayHints[hintKey] = interval
                day = interval.start
            } else {
                day = calendar.startOfDay(for: date)
            }
            // Only today's records feed the hourly chart.
            let hour = day == todayStart ? calendar.component(.hour, from: date) : 0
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

                let evAccountKey = ev.accountID ?? TokenSpendAccountRegistry.defaultAccountKey(for: ev.client)

                // Always track account list (filtered by clientFilter & span, NOT by accountFilter) so user can switch accounts seamlessly
                let (evDay, evHour) = dayAndHour(for: ev.timestamp)
                // Guard against clock-skew future timestamps so `sum(days) == totalCost` always holds.
                if evDay > todayStart { continue }

                let passesClient = (clientFilter == nil || ev.client == clientFilter)
                let passesSpan = (spanStart == nil || ev.timestamp >= spanStart!)
                if passesSpan {
                    unfilteredSpanTokens += ev.tokens.total
                    unfilteredSpanCostUSD += evCost.total
                }
                if passesClient && passesSpan {
                    accountTokens[evAccountKey] = (accountTokens[evAccountKey] ?? TokenBreakdown()) + ev.tokens
                    accountCosts[evAccountKey] = (accountCosts[evAccountKey] ?? TokenCostBreakdown()) + evCost
                    accountUnpriced[evAccountKey, default: 0] += evUnpriced
                    accountEvents[evAccountKey, default: 0] += count
                    accountClient[evAccountKey] = ev.client
                }

                // Filter client & account for heatmap, streak & report
                if !passesClient { continue }
                if let accFilter = accountFilter, evAccountKey != accFilter { continue }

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
                if !passesSpan { continue }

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

                let mKey = resolved?.canonicalKey ?? unpricedKey(ev.modelID)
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
            case .thisYear:
                let yStart = spanStart ?? todayStart
                let earliest = dayTokens.keys.min() ?? yStart
                return min(max(yStart, earliest), todayStart)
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

        // Ranked clients, accounts & models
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

        // Ranked multi-account breakdown (always spans all accounts matching `clientFilter` so user can switch cleanly)
        let allAccTotalCost = accountCosts.values.reduce(0.0) { $0 + $1.total }
        let allAccTotalTok = max(1, accountTokens.values.reduce(0) { $0 + $1.total })
        var accountKeys = Set(accountTokens.keys)
        for (k, prof) in bundle.accountProfiles {
            if let filter = clientFilter, prof.client != filter { continue }
            // Avoid duplicate 0-token `antigravity_cli:<email>` rows in the global view when `antigravity_ide:<email>` is already present.
            if clientFilter == nil,
               prof.client == .antigravityCLI,
               (accountTokens[k]?.total ?? 0) == 0 {
                let ideSibling = TokenSpendAccountRegistry.canonicalAccountKey(client: .antigravityIDE, identifier: prof.displayLabel)
                if bundle.accountProfiles[ideSibling] != nil || accountTokens[ideSibling] != nil {
                    continue
                }
            }
            accountKeys.insert(k)
        }
        let accounts: [TokenSpendAccountSummary] = accountKeys.compactMap { key in
            let t = accountTokens[key] ?? TokenBreakdown()
            let co = accountCosts[key] ?? TokenCostBreakdown()
            let prof = bundle.accountProfiles[key]
            guard let client = accountClient[key] ?? prof?.client else { return nil }
            let label: String = {
                if let dl = prof?.displayLabel, !dl.isEmpty { return dl }
                if key.hasSuffix(":__local__") { return "\(client.shortName) · 本机历史" }
                if let colon = key.firstIndex(of: ":") {
                    let suffix = String(key[key.index(after: colon)...])
                    if suffix.hasPrefix("acct_") {
                        let raw = String(suffix.dropFirst(5))
                        return "\(client.shortName) · \(raw.prefix(8))"
                    }
                    return suffix
                }
                return key
            }()
            return TokenSpendAccountSummary(
                accountKey: key,
                client: client,
                displayLabel: label,
                planTier: prof?.planTier,
                tokens: t,
                cost: co,
                unpricedTokens: accountUnpriced[key] ?? 0,
                eventsCount: accountEvents[key] ?? 0,
                costShare: allAccTotalCost > 0 ? (co.total / allAccTotalCost) : (Double(t.total) / Double(allAccTotalTok)),
                tokenShare: Double(t.total) / Double(allAccTotalTok),
                isActive: prof?.isActive ?? false,
                lastSeenAt: prof?.lastSeenAt
            )
        }.sorted { lhs, rhs in
            func rankTier(_ item: TokenSpendAccountSummary) -> Int {
                let isLocalBucket = item.accountKey.hasSuffix(":__local__")
                if clientFilter != nil {
                    // Within a specific tool, pin the currently logged-in account right at #1 (even if 0 usage),
                    // followed by historical accounts with spend, then inactive 0-usage accounts.
                    if item.isActive && !isLocalBucket { return 0 }
                    if item.tokens.total > 0 && !isLocalBucket { return 1 }
                    if item.tokens.total > 0 { return 2 }
                    return 3
                } else {
                    // Across all tools: real accounts with spend -> currently active 0-usage switched accounts ->
                    // synthetic `:__local__` buckets -> historical inactive 0-usage accounts.
                    if !isLocalBucket && item.tokens.total > 0 { return 0 }
                    if !isLocalBucket && item.isActive { return 1 }
                    if isLocalBucket && item.tokens.total > 0 { return 2 }
                    return 3
                }
            }
            let lt = rankTier(lhs)
            let rt = rankTier(rhs)
            if lt != rt { return lt < rt }
            if lhs.tokens.total > 0 || rhs.tokens.total > 0 {
                if lhs.tokens.total != rhs.tokens.total { return lhs.tokens.total > rhs.tokens.total }
                if abs(lhs.cost.total - rhs.cost.total) > 0.01 { return lhs.cost.total > rhs.cost.total }
            }
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            if let lSeen = lhs.lastSeenAt, let rSeen = rhs.lastSeenAt, abs(lSeen.timeIntervalSince(rSeen)) > 1 {
                return lSeen > rSeen
            }
            return lhs.displayLabel < rhs.displayLabel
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
            accountFilter: accountFilter,
            generatedAt: bundle.scannedAt,
            scanDurationMs: bundle.scanDurationMs,
            totalTokens: totalTokens,
            totalCost: totalCost,
            unfilteredSpanTotalTokens: unfilteredSpanTokens,
            unfilteredSpanTotalCostUSD: unfilteredSpanCostUSD,
            unpricedTokens: totalUnpricedTokens,
            unpricedModels: unpricedModelSet.sorted(),
            eventsCount: totalEvents,
            activeDays: activeDaysCount,
            currentStreakDays: streak,
            days: days,
            todayHours: todayHours,
            heatmapDays: heatmapDays,
            clients: clients,
            accounts: accounts,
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

    private let loadCache: @Sendable () async -> LockedTokenSpendFileCache
    private let runScan: @Sendable (LockedTokenSpendFileCache) async -> TokenSpendAggregator.ScanBundle

    init(loadCache: @escaping @Sendable () async -> LockedTokenSpendFileCache = {
        LockedTokenSpendFileCache(TokenSpendFileCache.load(from: TokenSpendFileCache.defaultCacheURL()))
    }, runScan: @escaping @Sendable (LockedTokenSpendFileCache) async -> TokenSpendAggregator.ScanBundle = { cache in
        let profiles = await CodexProfileActivityStore.shared.refreshIfStale()
        return TokenSpendAggregator.scanLocal(existingCache: cache, codexProfiles: profiles)
    }) {
        self.loadCache = loadCache
        self.runScan = runScan
    }

    public func scan() async -> TokenSpendAggregator.ScanBundle {
        await scanTask().value
    }

    func scanTask() -> Task<TokenSpendAggregator.ScanBundle, Never> {
        if let existing = inFlightScan { return existing }
        // Publish the flight before the first suspension, including cold cache I/O.
        let task = Task(priority: .utility) {
            defer { inFlightScan = nil }
            if let residentCache { return await runScan(residentCache) }
            let cache = await loadCache()
            residentCache = cache
            return await runScan(cache)
        }
        inFlightScan = task
        return task
    }
}

/// Observable store driving both the Menu Bar `花费` tab and the spacious Deep-Dive Window.
@MainActor
public final class TokenSpendStore: ObservableObject {
    public static let shared = TokenSpendStore(backgroundReports: true)

    @Published public var selectedSpan: TokenSpendSpan = {
        if let raw = UserDefaults.standard.string(forKey: "AgentGauge.tokenSpendSpan"),
           let s = TokenSpendSpan(rawValue: raw) {
            return s
        }
        return .thisYear
    }() {
        didSet {
            guard selectedSpan != oldValue else { return }
            UserDefaults.standard.set(selectedSpan.rawValue, forKey: "AgentGauge.tokenSpendSpan")
            guard !suppressRebuild else { return }
            rebuildReport()
        }
    }
    @Published public var clientFilter: TokenSpendClient? = nil {
        didSet {
            guard !suppressRebuild else { return }
            if let acc = accountFilter,
               let filter = clientFilter,
               !acc.hasPrefix("\(filter.rawValue):") {
                suppressRebuild = true
                accountFilter = nil
                suppressRebuild = false
            }
            rebuildReport()
        }
    }
    @Published public var accountFilter: String? = nil {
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
    @Published public private(set) var report: TokenSpendReport = .empty() {
        didSet { warmSpanCacheIfNeeded() }
    }
    @Published public private(set) var hasScannedOnce: Bool = false
    /// One-shot UI signal telling `MenuBarTokenSpendView` to open directly on the `按账号` list.
    @Published public var preferAccountBreakdown: Bool = false

    private struct ReportMemoKey: Hashable {
        let dayOrdinal: Int
        let span: TokenSpendSpan
        let clientFilter: TokenSpendClient?
        let accountFilter: String?
    }

    struct PersistedStartupSnapshot: Codable, Sendable {
        var schemaVersion: Int = 2
        let dayOrdinal: Int
        let authFingerprint: UInt64
        var reportsBySpan: [String: TokenSpendReport] = [:]
    }

    private static let snapshotQueue = DispatchQueue(label: "Nous.spend.snapshot", qos: .utility)

    struct Sources: Sendable {
        var now: @Sendable () -> Date = { Date() }
        var fingerprint: @Sendable () -> UInt64 = { TokenSpendAccountRegistry.combinedAuthFingerprint() }
        var scan: @Sendable () async -> TokenSpendAggregator.ScanBundle = { await TokenSpendScanCoordinator.shared.scan() }
        var prices: @Sendable () async -> [String: ModelAPIPricing] = { await TokenSpendPricingCatalog.shared.loadPrices() }
        var profiles: @Sendable () async -> [String: TokenSpendAccountProfile] = {
            _ = await CodexProfileActivityStore.shared.refreshIfStale(force: false)
            return TokenSpendAccountRegistry.discoverLocalAccounts(
                home: FileManager.default.homeDirectoryForCurrentUser,
                environment: ProcessInfo.processInfo.environment,
                registry: .shared
            ).profiles
        }
    }

    private let sources: Sources

    // A serial worker bounds work during fast filter changes. Obsolete
    // queued requests exit before traversing the event history.
    private actor ReportWorker {
        func build(_ bundle: TokenSpendAggregator.ScanBundle, key: ReportMemoKey, now: Date,
                   prices: [String: ModelAPIPricing]) -> TokenSpendReport? {
            guard !Task.isCancelled else { return nil }
            return TokenSpendAggregator.buildReport(from: bundle, span: key.span,
                clientFilter: key.clientFilter, accountFilter: key.accountFilter, now: now, extraCatalog: prices)
        }
    }

    private let reportWorker: ReportWorker?
    private var pendingReport: Task<Void, Never>?
    private var spanPrefetch: Task<Void, Never>?
    public var isPreparingReport: Bool { pendingReport != nil }

    /// Only a period change may retain the previous, correctly labelled
    /// report. Never carry data across client or account boundaries.
    public var isSwitchingSpan: Bool {
        isPreparingReport && report.span != selectedSpan &&
            report.accountFilter == accountFilter && report.clientFilter == clientFilter
    }
    private var lastBundle: TokenSpendAggregator.ScanBundle = .empty {
        didSet {
            spanPrefetch?.cancel()
            spanPrefetch = nil
            pendingReport?.cancel()
            pendingReport = nil
        }
    }
    private var livePrices: [String: ModelAPIPricing] = [:]
    private var reportMemo: [ReportMemoKey: TokenSpendReport] = [:]
    private var didHydrateStartupSnapshot: Bool = false
    private var scanGeneration: UInt64 = 0
    private var lastAuthFingerprint: UInt64?
    private var inFlightFingerprint: UInt64?
    private var needsRescan = false
    private var isSyncingAccounts: Bool = false
    private var suppressRebuild = false
    private static let autoRefreshTTL: TimeInterval = 60

    private nonisolated static func startupSnapshotURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AgentGauge/token-spend-report-snapshot-v1.json")
    }

    // Standalone stores used by the synchronous offline renderer have no run loop.
    public convenience init() { self.init(backgroundReports: false) }

    init(backgroundReports: Bool, sources: Sources = .init()) {
        self.sources = sources
        reportWorker = backgroundReports ? ReportWorker() : nil
    }

    /// Asynchronously pre-hydrates the `<0.5ms` startup report snapshot off `@MainActor` immediately at launch
    /// so clicking `花费` even within 50ms of startup shows real data with zero spinner and zero main-thread disk I/O.
    public func prehydrateStartupSnapshotAsync() {
        guard self === Self.shared, !hasScannedOnce, !didHydrateStartupSnapshot else { return }
        didHydrateStartupSnapshot = true
        let snapURL = Self.startupSnapshotURL()
        Task.detached(priority: .userInitiated) {
            guard let data = try? Data(contentsOf: snapURL),
                  let decoded = try? JSONDecoder().decode(PersistedStartupSnapshot.self, from: data) else { return }
            await TokenSpendStore.shared.restoreStartupSnapshot(decoded)
        }
    }

    func restoreStartupSnapshot(_ snapshot: PersistedStartupSnapshot) {
        let day = Self.dayOrdinal(sources.now())
        guard !hasScannedOnce, lastBundle.clientResults.isEmpty, snapshot.schemaVersion == 2,
              snapshot.dayOrdinal == day, snapshot.authFingerprint == sources.fingerprint() else { return }
        for (rawSpan, rep) in snapshot.reportsBySpan {
            guard let span = TokenSpendSpan(rawValue: rawSpan), rep.span == span,
                  Self.dayOrdinal(rep.generatedAt) == day, rep.clientFilter == nil, rep.accountFilter == nil else { continue }
            reportMemo[ReportMemoKey(dayOrdinal: day, span: span, clientFilter: nil, accountFilter: nil)] = rep
        }
        if clientFilter == nil, accountFilter == nil,
           let hit = reportMemo[ReportMemoKey(dayOrdinal: day, span: selectedSpan, clientFilter: nil, accountFilter: nil)] {
            report = hit
            hasScannedOnce = true
        }
    }

    static func dayOrdinal(_ date: Date) -> Int {
        let cal = Calendar.current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        return (comps.year ?? 2026) * 10_000 + (comps.month ?? 1) * 100 + (comps.day ?? 1)
    }

    /// Focuses `花费` directly onto `client`'s multi-account breakdown (`按账号`) in a single report rebuild.
    public func focusClientAccounts(_ client: TokenSpendClient?) {
        prehydrateStartupSnapshotAsync()
        suppressRebuild = true
        clientFilter = client
        accountFilter = nil
        preferAccountBreakdown = true
        suppressRebuild = false
        rebuildReport()
        ensureLoaded()
    }

    /// Injects a pre-scanned bundle & pricing table (used by tests and offline preview rendering).
    public func loadBundle(
        _ bundle: TokenSpendAggregator.ScanBundle,
        prices: [String: ModelAPIPricing] = [:],
        span: TokenSpendSpan? = nil
    ) {
        suppressRebuild = true
        self.lastBundle = bundle
        self.livePrices = prices
        self.reportMemo.removeAll(keepingCapacity: true)
        self.hasScannedOnce = true
        if let span { self.selectedSpan = span }
        suppressRebuild = false
        rebuildReport(synchronous: true)
    }

    /// Quietly warms the incremental cache off-main-thread right after app startup so clicking `花费` is instant (0ms).
    public func warmInBackground() {
        prehydrateStartupSnapshotAsync()
        guard !isScanning else { return }
        if lastBundle.clientResults.isEmpty {
            rescan()
        }
    }

    /// Fast (<1.5ms) account-switch detector: checks local auth file POSIX `stat` fingerprints (`<0.05ms`)
    /// and immediately refreshes `accountProfiles` + triggers an incremental background rescan when any account switched.
    @discardableResult
    public func syncAccountsIfNeeded(force: Bool = false) -> Bool {
        let sources = self.sources
        let currentFP = sources.fingerprint()
        if let inFlightFingerprint {
            if force || currentFP != inFlightFingerprint { needsRescan = true }
            return true
        }
        guard force || currentFP != lastAuthFingerprint else { return false }
        guard !lastBundle.clientResults.isEmpty else {
            rescan()
            return true
        }
        inFlightFingerprint = currentFP
        isSyncingAccounts = true
        let now = sources.now()
        let day = Self.dayOrdinal(now)

        let baseBundle = self.lastBundle
        let currentSpan = self.selectedSpan
        let currentClient = self.clientFilter
        let currentAccount = self.accountFilter
        let currentPrices = self.livePrices

        Task { [weak self] in
            let (updatedBundle, prebuilt) = await Task.detached(priority: .userInitiated) {
                let profiles = await sources.profiles()
                let nextBundle = TokenSpendAggregator.ScanBundle(
                    scannedAt: baseBundle.scannedAt,
                    scanDurationMs: baseBundle.scanDurationMs,
                    clientResults: baseBundle.clientResults,
                    accountProfiles: profiles
                )
                let rep = TokenSpendAggregator.buildReport(
                    from: nextBundle,
                    span: currentSpan,
                    clientFilter: currentClient,
                    accountFilter: currentAccount,
                    now: now,
                    extraCatalog: currentPrices
                )
                return (nextBundle, rep)
            }.value
            guard let self else { return }
            self.isSyncingAccounts = false
            self.inFlightFingerprint = nil
            guard self.lastBundle.scannedAt == baseBundle.scannedAt else { return }
            guard !self.needsRescan, currentFP == sources.fingerprint(), day == Self.dayOrdinal(sources.now()) else {
                self.rescan()
                return
            }
            self.lastBundle = updatedBundle
            self.reportMemo.removeAll(keepingCapacity: true)
            let key = ReportMemoKey(
                dayOrdinal: day,
                span: currentSpan,
                clientFilter: currentClient,
                accountFilter: currentAccount
            )
            self.reportMemo[key] = prebuilt
            if self.selectedSpan == currentSpan && self.clientFilter == currentClient && self.accountFilter == currentAccount {
                self.report = prebuilt
            } else {
                self.rebuildReport()
            }
            if !self.isScanning {
                self.rescan()
            }
        }
        return true
    }

    /// Ensures spend data is present; immediately picks up account switches or refreshes incrementally if stale (>60s).
    public func ensureLoaded() {
        prehydrateStartupSnapshotAsync()
        let now = sources.now()
        if hasScannedOnce, Self.dayOrdinal(report.generatedAt) != Self.dayOrdinal(now) {
            rebuildReport()
            rescan()
            return
        }
        if lastBundle.clientResults.isEmpty {
            guard !isScanning else { return }
            rescan()
            return
        }
        if syncAccountsIfNeeded() {
            return
        }
        if !isScanning && now.timeIntervalSince(lastBundle.scannedAt) > Self.autoRefreshTTL {
            rescan()
        }
    }

    public func rescan() {
        guard !isScanning, !isSyncingAccounts else { return }
        let sources = self.sources
        let now = sources.now()
        let dayOrd = Self.dayOrdinal(now)
        let fingerprint = sources.fingerprint()
        inFlightFingerprint = fingerprint
        needsRescan = false
        scanGeneration &+= 1
        let gen = scanGeneration
        isScanning = true
        let targetSpan = selectedSpan
        let targetClient = clientFilter
        let targetAccount = accountFilter
        let fallbackPrices = livePrices
        let shouldPersistSnapshot = (self === Self.shared)

        Task { [weak self] in
            async let pricesTask = sources.prices()
            async let bundleTask = sources.scan()
            let (fetchedPrices, bundle) = await (pricesTask, bundleTask)
            let effectivePrices = fetchedPrices.isEmpty ? fallbackPrices : fetchedPrices

            // Pre-build reports OFF `@MainActor` so background 60s refreshes consume 0.0ms of main-thread UI time!
            let precomputed = await Task.detached(priority: .utility) { () -> (
                activeKey: (TokenSpendSpan, TokenSpendClient?, String?),
                activeReport: TokenSpendReport,
                unfilteredBySpan: [TokenSpendSpan: TokenSpendReport]
            ) in
                var bySpan: [TokenSpendSpan: TokenSpendReport] = [:]
                for sp in [TokenSpendSpan.today, .sevenDays, .thirtyDays, .thisYear, .allTime] {
                    bySpan[sp] = TokenSpendAggregator.buildReport(
                        from: bundle,
                        span: sp,
                        clientFilter: nil,
                        accountFilter: nil,
                        now: now,
                        extraCatalog: effectivePrices
                    )
                }
                let activeRep: TokenSpendReport
                if targetClient == nil && targetAccount == nil, let hit = bySpan[targetSpan] {
                    activeRep = hit
                } else {
                    activeRep = TokenSpendAggregator.buildReport(
                        from: bundle,
                        span: targetSpan,
                        clientFilter: targetClient,
                        accountFilter: targetAccount,
                        now: now,
                        extraCatalog: effectivePrices
                    )
                }
                return ((targetSpan, targetClient, targetAccount), activeRep, bySpan)
            }.value

            guard let self, self.scanGeneration == gen else { return }
            self.inFlightFingerprint = nil
            guard !self.needsRescan, fingerprint == sources.fingerprint(), dayOrd == Self.dayOrdinal(sources.now()) else {
                self.isScanning = false
                self.rescan()
                return
            }
            if shouldPersistSnapshot {
                Self.snapshotQueue.async {
                    var snapshot = PersistedStartupSnapshot(dayOrdinal: dayOrd, authFingerprint: fingerprint)
                    for (span, report) in precomputed.unfilteredBySpan {
                        snapshot.reportsBySpan[span.rawValue] = report
                    }
                    if let data = try? JSONEncoder().encode(snapshot) {
                        let url = Self.startupSnapshotURL()
                        TokenSpendDisk.write(data, to: url)
                    }
                }
            }
            if !fetchedPrices.isEmpty {
                self.livePrices = fetchedPrices
            }
            self.lastAuthFingerprint = fingerprint
            self.lastBundle = bundle
            self.reportMemo.removeAll(keepingCapacity: true)
            for (sp, r) in precomputed.unfilteredBySpan {
                self.reportMemo[ReportMemoKey(dayOrdinal: dayOrd, span: sp, clientFilter: nil, accountFilter: nil)] = r
            }
            self.reportMemo[ReportMemoKey(
                dayOrdinal: dayOrd,
                span: precomputed.activeKey.0,
                clientFilter: precomputed.activeKey.1,
                accountFilter: precomputed.activeKey.2
            )] = precomputed.activeReport
            self.hasScannedOnce = true
            self.isScanning = false
            if self.selectedSpan == precomputed.activeKey.0
                && self.clientFilter == precomputed.activeKey.1
                && self.accountFilter == precomputed.activeKey.2 {
                self.report = precomputed.activeReport
            } else {
                self.rebuildReport()
            }
        }
    }

    public func toggleCurrency() {
        currency = (currency == .usd) ? .cny : .usd
    }

    var hasCachedAllSpans: Bool { missingSpans(at: sources.now()).isEmpty }

    private func missingSpans(at now: Date) -> [ReportMemoKey] {
        let day = Self.dayOrdinal(now)
        return TokenSpendSpan.allCases.compactMap { span -> ReportMemoKey? in
            let key = ReportMemoKey(dayOrdinal: day, span: span, clientFilter: clientFilter, accountFilter: accountFilter)
            return reportMemo[key] == nil ? key : nil
        }
    }

    /// Normal scans already populate all five keys. After a filter change,
    /// account sync or injected bundle, warm just that scope in idle time.
    /// Never queue more than one speculative job ahead of user input.
    private func warmSpanCacheIfNeeded() {
        guard let reportWorker, !lastBundle.clientResults.isEmpty else { return }
        let now = sources.now()
        let missing = missingSpans(at: now)
        guard !missing.isEmpty else { return }
        let bundle = lastBundle, prices = livePrices
        spanPrefetch?.cancel()
        spanPrefetch = Task(priority: .utility) { [weak self] in
            // Let rapid alternating clicks settle before speculating.
            try? await Task.sleep(for: .milliseconds(120))
            for key in missing {
                guard !Task.isCancelled,
                      let result = await reportWorker.build(bundle, key: key, now: now, prices: prices),
                      !Task.isCancelled, let self, key.dayOrdinal == Self.dayOrdinal(self.sources.now()) else { return }
                self.reportMemo[key] = result
            }
            self?.spanPrefetch = nil
        }
    }

    private func rebuildReport(synchronous: Bool = false) {
        spanPrefetch?.cancel()
        spanPrefetch = nil
        pendingReport?.cancel()
        pendingReport = nil
        let now = sources.now()
        let dayOrd = Self.dayOrdinal(now)
        let key = ReportMemoKey(
            dayOrdinal: dayOrd,
            span: selectedSpan,
            clientFilter: clientFilter,
            accountFilter: accountFilter
        )
        if !lastBundle.clientResults.isEmpty || didHydrateStartupSnapshot,
           let cached = reportMemo[key] {
            report = cached
            return
        }
        guard !lastBundle.clientResults.isEmpty else {
            report = .empty(span: selectedSpan, clientFilter: clientFilter, accountFilter: accountFilter)
            return
        }
        if !synchronous, let reportWorker {
            // Retain the last complete period only within the same day and scope.
            if report.accountFilter != accountFilter || report.clientFilter != clientFilter ||
                Self.dayOrdinal(report.generatedAt) != dayOrd {
                report = .empty(span: selectedSpan, clientFilter: clientFilter, accountFilter: accountFilter)
            }
            let bundle = lastBundle, prices = livePrices
            pendingReport = Task { [weak self] in
                guard !Task.isCancelled,
                      let result = await reportWorker.build(bundle, key: key, now: now, prices: prices),
                      !Task.isCancelled, let self else { return }
                guard dayOrd == Self.dayOrdinal(self.sources.now()) else {
                    self.rebuildReport()
                    return
                }
                // Both a new selection and a newly scanned bundle cancel this task.
                self.pendingReport = nil
                self.reportMemo[key] = result
                self.report = result
            }
            return
        }
        let built = TokenSpendAggregator.buildReport(
            from: lastBundle,
            span: selectedSpan,
            clientFilter: clientFilter,
            accountFilter: accountFilter,
            now: now,
            extraCatalog: livePrices
        )
        reportMemo[key] = built
        report = built
    }
}
