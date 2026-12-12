import Foundation

/// Non-sensitive, machine-readable JSON snapshot cache & CLI `--json` exporter.
/// Stored at `~/Library/Application Support/AgentGauge/latest-snapshots.json` so external
/// scripts (`AgentGauge --json`, Raycast, SketchyBar, tmux) read live quota in <10ms with
/// ZERO network requests and ZERO secrets/emails/cookies exposed.
public struct QuotaJSONReport: Codable, Sendable, Equatable {
    public struct WindowEntry: Codable, Sendable, Equatable {
        public let label: String
        public let remainingPercent: Double
        public let displayPercent: Int
        public let resetsAt: Date?
        public let resetText: String?
        public let isPrimary: Bool
        public let windowSeconds: Int?
        public let isExhausted: Bool
        public let burnRateSummary: String?
    }

    public struct ServiceEntry: Codable, Sendable, Equatable {
        public let id: String
        public let displayName: String
        public let shortName: String
        public let category: String
        public let remainingPercent: Double?
        public let displayPercent: Int?
        public let creditsRemaining: Int?
        public let creditsTotal: Int?
        public let balanceDisplay: String?
        public let planTier: String?
        public let primaryLabel: String?
        public let resetsAt: Date?
        public let resetText: String?
        public let burnRateForecast: String?
        public let serviceStatus: String?
        public let sourceDescription: String
        public let updatedAt: Date
        public let errorMessage: String?
        public let windows: [WindowEntry]
    }

    public let schemaVersion: Int
    public let generatedAt: Date
    public let totalCatalogCount: Int
    public let services: [ServiceEntry]

    public static func defaultCacheURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("AgentGauge", isDirectory: true)
            .appendingPathComponent("latest-snapshots.json")
    }

    public static func build(
        from snapshots: [AgentID: QuotaSnapshot],
        statuses: [AgentID: ServiceHealthReport] = [:],
        enabledAgents: Set<AgentID>? = nil,
        now: Date = Date()
    ) -> QuotaJSONReport {
        let orderedIDs: [AgentID] = AgentID.allCases.filter { id in
            if let enabledAgents { return enabledAgents.contains(id) }
            return snapshots[id] != nil
        }

        let entries: [ServiceEntry] = orderedIDs.compactMap { id in
            guard let snap = snapshots[id] else { return nil }
            let forecast = snap.urgentBurnRateForecast(now: now)?.formattedSummary
            let statusState = statuses[id]?.state.rawValue
            let wins = snap.windows.map { w in
                WindowEntry(
                    label: w.label,
                    remainingPercent: w.remainingPercent,
                    displayPercent: QuotaSnapshot.displayPercentInt(w.remainingPercent),
                    resetsAt: w.resetsAt,
                    resetText: w.resetText,
                    isPrimary: w.isPrimary,
                    windowSeconds: w.windowSeconds,
                    isExhausted: w.isExhausted,
                    burnRateSummary: QuotaBurnRate.forecast(for: w, now: now)?.formattedSummary
                )
            }
            return ServiceEntry(
                id: id.rawValue,
                displayName: id.displayName,
                shortName: id.shortName,
                category: id.category.rawValue,
                remainingPercent: snap.remainingPercent,
                displayPercent: snap.remainingPercent.map(QuotaSnapshot.displayPercentInt),
                creditsRemaining: snap.creditsRemaining,
                creditsTotal: snap.creditsTotal,
                balanceDisplay: snap.balanceDisplay,
                planTier: snap.planTier,
                primaryLabel: snap.primaryLabel,
                resetsAt: snap.resetsAt,
                resetText: snap.resetText,
                burnRateForecast: forecast,
                serviceStatus: statusState,
                sourceDescription: snap.sourceDescription,
                updatedAt: snap.updatedAt,
                errorMessage: snap.errorMessage.map { QuotaResponseLog.redactText($0) },
                windows: wins
            )
        }

        return QuotaJSONReport(
            schemaVersion: 1,
            generatedAt: now,
            totalCatalogCount: AgentID.allCases.count,
            services: entries
        )
    }

    public func encodedJSON(prettyPrinted: Bool = true) -> Data? {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        if prettyPrinted {
            enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        } else {
            enc.outputFormatting = [.sortedKeys]
        }
        return try? enc.encode(self)
    }

    public static func save(_ report: QuotaJSONReport, to url: URL = defaultCacheURL()) {
        guard let data = report.encodedJSON(prettyPrinted: true) else { return }
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
            try data.write(to: tmp, options: .atomic)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Best-effort snapshot persistence.
        }
    }

    public static func load(from url: URL = defaultCacheURL()) -> QuotaJSONReport? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(QuotaJSONReport.self, from: data)
    }

    /// Formats the cached snapshot report as JSON for `--json` CLI execution (zero network calls).
    public static func cliJSONString(
        cacheURL: URL = defaultCacheURL(),
        filterAgentRawValue: String? = nil,
        now: Date = Date()
    ) -> String {
        let base = load(from: cacheURL) ?? QuotaJSONReport(
            schemaVersion: 1,
            generatedAt: now,
            totalCatalogCount: AgentID.allCases.count,
            services: []
        )
        let filtered: QuotaJSONReport
        if let raw = filterAgentRawValue?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty {
            filtered = QuotaJSONReport(
                schemaVersion: base.schemaVersion,
                generatedAt: base.generatedAt,
                totalCatalogCount: base.totalCatalogCount,
                services: base.services.filter { $0.id.lowercased() == raw || $0.shortName.lowercased() == raw }
            )
        } else {
            filtered = base
        }
        guard let data = filtered.encodedJSON(prettyPrinted: true),
              let text = String(data: data, encoding: .utf8) else {
            return #"{"schemaVersion":1,"services":[]}"#
        }
        return text
    }
}
