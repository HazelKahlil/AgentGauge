import Foundation

// MARK: - Local Token Spend Models

/// Disjoint token counters for one request, day, model, or client.
///
/// Accounting invariants:
/// - `input` is **fresh (non-cached) input** only. Clients that embed cached tokens inside
///   `input_tokens` (e.g., Codex CLI) subtract `cacheRead` before constructing `TokenBreakdown`.
/// - `cacheWrite1h` is a **subset inside `cacheWrite`** (Anthropic 1-hour ephemeral cache writes,
///   billed at 2.0x input rate instead of 1.25x 5-minute rate), so it is NOT added to `total`.
/// - `output` includes reasoning / thinking tokens counted **once** (never double-added when a
///   client already folds reasoning into output).
/// - `unclassified` holds tokens reported only in an opaque total (or ambiguous cache+input
///   records where subtraction cannot be proved) — counted in `total`, never guessed into a priced bucket.
public struct TokenBreakdown: Codable, Sendable, Equatable {
    public var input: Int
    public var cacheWrite: Int
    public var cacheWrite1h: Int
    public var cacheRead: Int
    public var output: Int
    public var unclassified: Int
    /// Subset of tokens belonging to single requests whose total prompt context (`input + cacheWrite + cacheRead`)
    /// exceeded a long-context pricing threshold (e.g. `200_000` for Anthropic/Gemini, `272_000` for OpenAI).
    public var longContext200k: LongContextSubset?
    public var longContext272k: LongContextSubset?

    public struct LongContextSubset: Codable, Sendable, Equatable {
        public var input: Int
        public var cacheWrite: Int
        public var cacheWrite1h: Int
        public var cacheRead: Int
        public var output: Int

        public init(input: Int = 0, cacheWrite: Int = 0, cacheWrite1h: Int = 0, cacheRead: Int = 0, output: Int = 0) {
            self.input = max(0, input)
            self.cacheWrite = max(0, cacheWrite)
            self.cacheWrite1h = max(0, min(cacheWrite1h, cacheWrite))
            self.cacheRead = max(0, cacheRead)
            self.output = max(0, output)
        }

        public var isEmpty: Bool {
            input == 0 && cacheWrite == 0 && cacheRead == 0 && output == 0
        }

        public static func + (lhs: LongContextSubset, rhs: LongContextSubset) -> LongContextSubset {
            LongContextSubset(
                input: lhs.input + rhs.input,
                cacheWrite: lhs.cacheWrite + rhs.cacheWrite,
                cacheWrite1h: lhs.cacheWrite1h + rhs.cacheWrite1h,
                cacheRead: lhs.cacheRead + rhs.cacheRead,
                output: lhs.output + rhs.output
            )
        }
    }

    public init(
        input: Int = 0,
        cacheWrite: Int = 0,
        cacheWrite1h: Int = 0,
        cacheRead: Int = 0,
        output: Int = 0,
        unclassified: Int = 0,
        longContext200k: LongContextSubset? = nil,
        longContext272k: LongContextSubset? = nil
    ) {
        self.input = max(0, input)
        self.cacheWrite = max(0, cacheWrite)
        self.cacheWrite1h = max(0, min(cacheWrite1h, self.cacheWrite))
        self.cacheRead = max(0, cacheRead)
        self.output = max(0, output)
        self.unclassified = max(0, unclassified)
        self.longContext200k = longContext200k
        self.longContext272k = longContext272k
    }

    public var classifiedTotal: Int {
        input + cacheWrite + cacheRead + output
    }

    public var total: Int {
        classifiedTotal + unclassified
    }

    /// Total prompt tokens processed (fresh input + cache write + cache read).
    public var totalPromptInput: Int {
        input + cacheWrite + cacheRead
    }

    /// Fraction of prompt input served from prompt cache (`0...1`), or `nil` when no prompt input exists.
    public var cacheHitRatio: Double? {
        let denom = totalPromptInput
        guard denom > 0, (cacheRead > 0 || cacheWrite > 0) else { return nil }
        return Double(cacheRead) / Double(denom)
    }

    /// Marks this single-request breakdown with long-context tier tags when its prompt context
    /// crosses `200_000` or `272_000` tokens.
    public func taggedForSingleRequestContext(_ contextTokens: Int) -> TokenBreakdown {
        var copy = self
        if contextTokens > 272_000 {
            copy.longContext272k = LongContextSubset(
                input: input, cacheWrite: cacheWrite, cacheWrite1h: cacheWrite1h,
                cacheRead: cacheRead, output: output
            )
            copy.longContext200k = copy.longContext272k
        } else if contextTokens > 200_000 {
            copy.longContext200k = LongContextSubset(
                input: input, cacheWrite: cacheWrite, cacheWrite1h: cacheWrite1h,
                cacheRead: cacheRead, output: output
            )
        }
        return copy
    }

    public static func + (lhs: TokenBreakdown, rhs: TokenBreakdown) -> TokenBreakdown {
        let lc200: LongContextSubset? = switch (lhs.longContext200k, rhs.longContext200k) {
        case (let a?, let b?): a + b
        case (let a?, nil): a
        case (nil, let b?): b
        case (nil, nil): nil
        }
        let lc272: LongContextSubset? = switch (lhs.longContext272k, rhs.longContext272k) {
        case (let a?, let b?): a + b
        case (let a?, nil): a
        case (nil, let b?): b
        case (nil, nil): nil
        }
        return TokenBreakdown(
            input: lhs.input + rhs.input,
            cacheWrite: lhs.cacheWrite + rhs.cacheWrite,
            cacheWrite1h: lhs.cacheWrite1h + rhs.cacheWrite1h,
            cacheRead: lhs.cacheRead + rhs.cacheRead,
            output: lhs.output + rhs.output,
            unclassified: lhs.unclassified + rhs.unclassified,
            longContext200k: lc200,
            longContext272k: lc272
        )
    }
}

/// API-equivalent USD cost split by token category, computed through one single arithmetic path.
public struct TokenCostBreakdown: Codable, Sendable, Equatable {
    public var input: Double
    public var cacheWrite: Double
    public var cacheRead: Double
    public var output: Double
    /// Dollars saved because `cacheRead` was billed at the cached rate instead of fresh `input` rate.
    public var cacheSavings: Double

    public init(
        input: Double = 0,
        cacheWrite: Double = 0,
        cacheRead: Double = 0,
        output: Double = 0,
        cacheSavings: Double = 0
    ) {
        self.input = input
        self.cacheWrite = cacheWrite
        self.cacheRead = cacheRead
        self.output = output
        self.cacheSavings = max(0, cacheSavings)
    }

    public var total: Double {
        input + cacheWrite + cacheRead + output
    }

    public static func + (lhs: TokenCostBreakdown, rhs: TokenCostBreakdown) -> TokenCostBreakdown {
        TokenCostBreakdown(
            input: lhs.input + rhs.input,
            cacheWrite: lhs.cacheWrite + rhs.cacheWrite,
            cacheRead: lhs.cacheRead + rhs.cacheRead,
            output: lhs.output + rhs.output,
            cacheSavings: lhs.cacheSavings + rhs.cacheSavings
        )
    }
}

/// Local AI client sources capable of leaving deterministic token logs on macOS.
public enum TokenSpendClient: String, CaseIterable, Identifiable, Codable, Sendable, Hashable {
    case claudeCode = "claude_code"
    case codex = "codex"
    case antigravityIDE = "antigravity_ide"
    case antigravityCLI = "antigravity_cli"
    case geminiCLI = "gemini_cli"
    case openCode = "opencode"
    case kimiCode = "kimi_code"
    case hermes = "hermes"
    case piAgent = "pi_agent"
    case clineFamily = "cline_family"
    case qwenCode = "qwen_code"
    case factoryDroid = "factory_droid"
    case amp = "amp"
    case openClaw = "openclaw"
    case grok = "grok"
    case workBuddy = "workbuddy"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .antigravityIDE: return "Antigravity"
        case .antigravityCLI: return "Antigravity CLI"
        case .geminiCLI: return "Gemini CLI"
        case .openCode: return "OpenCode"
        case .kimiCode: return "Kimi Code"
        case .hermes: return "Hermes"
        case .piAgent: return "Pi Agent"
        case .clineFamily: return "Cline / Roo"
        case .qwenCode: return "Qwen Code"
        case .factoryDroid: return "Factory Droid"
        case .amp: return "Amp"
        case .openClaw: return "OpenClaw"
        case .grok: return "Grok CLI / Build"
        case .workBuddy: return "WorkBuddy"
        }
    }

    public var shortName: String {
        switch self {
        case .claudeCode: return "Claude"
        case .codex: return "Codex"
        case .antigravityIDE: return "Antigravity"
        case .antigravityCLI: return "Agy CLI"
        case .geminiCLI: return "Gemini CLI"
        case .openCode: return "OpenCode"
        case .kimiCode: return "Kimi Code"
        case .hermes: return "Hermes"
        case .piAgent: return "Pi"
        case .clineFamily: return "Cline"
        case .qwenCode: return "Qwen"
        case .factoryDroid: return "Droid"
        case .amp: return "Amp"
        case .openClaw: return "OpenClaw"
        case .grok: return "Grok"
        case .workBuddy: return "WorkBuddy"
        }
    }

    /// Matching `AgentID` for reusing installed macOS app icon when available.
    public var associatedAgentID: AgentID? {
        switch self {
        case .claudeCode: return .claude
        case .codex: return .codex
        case .antigravityIDE, .antigravityCLI: return .antigravity
        case .geminiCLI: return .geminicli
        case .openCode: return .opencodego
        case .kimiCode: return .kimicode
        case .clineFamily: return .clinepass
        case .qwenCode: return .qwen
        case .factoryDroid: return .factory
        case .amp: return .amp
        case .grok: return .grokcli
        case .workBuddy: return .workbuddy
        case .hermes, .piAgent, .openClaw: return nil
        }
    }

    /// Muted Dieter-Rams / mineral palette hex accent matching AgentGauge's aesthetic.
    public var accentHex: String {
        switch self {
        case .claudeCode: return "#C67A52" // anodized terracotta
        case .codex: return "#478577"      // mineral sage
        case .antigravityIDE: return "#587BA3" // slate blue
        case .antigravityCLI: return "#6D8EB4" // muted steel blue
        case .geminiCLI: return "#5E7FB5"  // cobalt mineral
        case .openCode: return "#7A749E"   // muted slate violet
        case .kimiCode: return "#4D8B9B"   // sea-glass teal
        case .hermes: return "#9B7B56"     // warm bronze
        case .piAgent: return "#688A6B"    // moss sage
        case .clineFamily: return "#8B6E8C" // dusty plum
        case .qwenCode: return "#6870A8"   // indigo mineral
        case .factoryDroid: return "#9E6A58" // oxide rust
        case .amp: return "#A37E4D"        // muted ochre
        case .openClaw: return "#8C6363"   // iron oxide
        case .grok: return "#636B7E"       // graphite slate
        case .workBuddy: return "#4B8EA3"  // cyan mineral
        }
    }
}

public enum TokenSpendSpan: String, CaseIterable, Identifiable, Codable, Sendable {
    case today
    case sevenDays
    case thirtyDays
    case thisYear
    case allTime

    public var id: String { rawValue }

    public var compactLabel: String {
        switch self {
        case .today: return L10n.tr("今日")
        case .sevenDays: return L10n.tr("7天")
        case .thirtyDays: return L10n.tr("30天")
        case .thisYear: return L10n.tr("今年")
        case .allTime: return "All"
        }
    }

    public var fullLabel: String {
        switch self {
        case .today: return L10n.tr("今天")
        case .sevenDays: return L10n.tr("近 7 天")
        case .thirtyDays: return L10n.tr("近 30 天")
        case .thisYear: return L10n.tr("今年累计")
        case .allTime: return L10n.tr("全部历史")
        }
    }
}

public enum TokenSpendCurrency: String, CaseIterable, Identifiable, Codable, Sendable {
    case usd = "USD"
    case cny = "CNY"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .usd: return "$"
        case .cny: return "¥"
        }
    }

    public static let defaultCNYPerUSD: Double = 7.25

    public func format(_ usdAmount: Double, cnyPerUSD: Double = defaultCNYPerUSD, compact: Bool = false) -> String {
        let v = (self == .cny) ? (usdAmount * cnyPerUSD) : usdAmount
        if v <= 0.0001 { return "\(symbol)0.00" }
        if compact && v >= 1_000_000 {
            return String(format: "%@%.2fM", symbol, v / 1_000_000.0)
        }
        if compact && v >= 100_000 {
            return String(format: "%@%.0fk", symbol, v / 1000.0)
        }
        if compact && v >= 1000 {
            return String(format: "%@%.1fk", symbol, v / 1000.0)
        }
        if v < 0.01 {
            return String(format: "%@%.3f", symbol, v)
        }
        if v >= 1000 {
            let rounded = Int(v.rounded())
            return "\(symbol)\(Self.formatGroupedInt(rounded))"
        }
        if v >= 100 {
            return String(format: "%@%.1f", symbol, v)
        }
        return String(format: "%@%.2f", symbol, v)
    }

    private static func formatGroupedInt(_ value: Int) -> String {
        let s = String(abs(value))
        var out = ""
        for (i, ch) in s.reversed().enumerated() {
            if i > 0 && i % 3 == 0 { out.append(",") }
            out.append(ch)
        }
        let grouped = String(out.reversed())
        return value < 0 ? "-\(grouped)" : grouped
    }
}

/// Atomic (or 15-minute rolled-up) normalized token event produced by a local log reader.
public struct TokenSpendEvent: Codable, Sendable, Equatable {
    public let timestamp: Date
    public let client: TokenSpendClient
    public let modelID: String
    public let tokens: TokenBreakdown
    public let dedupKey: String?
    public let isPartial: Bool
    /// Number of underlying raw API turns represented by this event (`1` for atomic events; `>= 1` for rolled-up buckets).
    public let eventCount: Int
    /// Optional canonical account identifier (e.g. `codex:acct_...` or `antigravity_ide:email`) for multi-account classification.
    public let accountID: String?

    public init(
        timestamp: Date,
        client: TokenSpendClient,
        modelID: String,
        tokens: TokenBreakdown,
        dedupKey: String? = nil,
        isPartial: Bool = false,
        eventCount: Int = 1,
        accountID: String? = nil
    ) {
        self.timestamp = timestamp
        self.client = client
        self.modelID = modelID
        self.tokens = tokens
        self.dedupKey = dedupKey
        self.isPartial = isPartial
        self.eventCount = max(1, eventCount)
        let trimmed = accountID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountID = (trimmed?.isEmpty == false) ? trimmed : nil
    }

    private enum CodingKeys: String, CodingKey {
        case timestamp, client, modelID, tokens, dedupKey, isPartial, eventCount, accountID
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.timestamp = try c.decode(Date.self, forKey: .timestamp)
        self.client = try c.decode(TokenSpendClient.self, forKey: .client)
        self.modelID = try c.decode(String.self, forKey: .modelID)
        self.tokens = try c.decode(TokenBreakdown.self, forKey: .tokens)
        self.dedupKey = try c.decodeIfPresent(String.self, forKey: .dedupKey)
        self.isPartial = try c.decodeIfPresent(Bool.self, forKey: .isPartial) ?? false
        self.eventCount = max(1, try c.decodeIfPresent(Int.self, forKey: .eventCount) ?? 1)
        let rawAcc = try c.decodeIfPresent(String.self, forKey: .accountID)?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.accountID = (rawAcc?.isEmpty == false) ? rawAcc : nil
    }

    /// Returns a copy stamped with `accountID` (preserving all other fields identically).
    public func withAccountID(_ accountID: String?) -> TokenSpendEvent {
        TokenSpendEvent(
            timestamp: timestamp,
            client: client,
            modelID: modelID,
            tokens: tokens,
            dedupKey: dedupKey,
            isPartial: isPartial,
            eventCount: eventCount,
            accountID: accountID
        )
    }
}

/// Persistent profile of an account observed on this Mac (either via live quota login or local client DB).
public struct TokenSpendAccountProfile: Codable, Sendable, Equatable, Identifiable {
    public var id: String { accountKey }
    public let accountKey: String
    public let client: TokenSpendClient
    public var displayLabel: String
    public var planTier: String?
    public var firstSeenAt: Date
    public var lastSeenAt: Date
    public var isActive: Bool

    public init(
        accountKey: String,
        client: TokenSpendClient,
        displayLabel: String,
        planTier: String? = nil,
        firstSeenAt: Date = Date(),
        lastSeenAt: Date = Date(),
        isActive: Bool = false
    ) {
        self.accountKey = accountKey
        self.client = client
        self.displayLabel = displayLabel
        self.planTier = planTier
        self.firstSeenAt = firstSeenAt
        self.lastSeenAt = lastSeenAt
        self.isActive = isActive
    }
}

/// Aggregated usage & API-equivalent spend for one `(client, account)` bucket in a report.
public struct TokenSpendAccountSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String { accountKey }
    public let accountKey: String
    public let client: TokenSpendClient
    public let displayLabel: String
    public let planTier: String?
    public let tokens: TokenBreakdown
    public let cost: TokenCostBreakdown
    public let unpricedTokens: Int
    public let eventsCount: Int
    public let costShare: Double
    public let tokenShare: Double
    public let isActive: Bool
    public let lastSeenAt: Date?

    public init(
        accountKey: String,
        client: TokenSpendClient,
        displayLabel: String,
        planTier: String? = nil,
        tokens: TokenBreakdown = TokenBreakdown(),
        cost: TokenCostBreakdown = TokenCostBreakdown(),
        unpricedTokens: Int = 0,
        eventsCount: Int = 0,
        costShare: Double = 0,
        tokenShare: Double = 0,
        isActive: Bool = false,
        lastSeenAt: Date? = nil
    ) {
        self.accountKey = accountKey
        self.client = client
        self.displayLabel = displayLabel
        self.planTier = planTier
        self.tokens = tokens
        self.cost = cost
        self.unpricedTokens = unpricedTokens
        self.eventsCount = eventsCount
        self.costShare = costShare
        self.tokenShare = tokenShare
        self.isActive = isActive
        self.lastSeenAt = lastSeenAt
    }
}

/// Per-client accuracy & deduplication audit metadata surfaced transparently to the user.
public struct TokenSpendAuditEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: String { client.rawValue }
    public let client: TokenSpendClient
    public let filesScanned: Int
    public let rawEvents: Int
    public let countedEvents: Int
    public let duplicatesDropped: Int
    public let forkReplaysDropped: Int
    public let compressedDecoded: Int
    public let compressedSkipped: Int
    public let totalTokens: Int
    public let unpricedTokens: Int
    public let costUSD: Double
    public let note: String?

    public init(
        client: TokenSpendClient,
        filesScanned: Int,
        rawEvents: Int,
        countedEvents: Int,
        duplicatesDropped: Int = 0,
        forkReplaysDropped: Int = 0,
        compressedDecoded: Int = 0,
        compressedSkipped: Int = 0,
        totalTokens: Int = 0,
        unpricedTokens: Int = 0,
        costUSD: Double = 0,
        note: String? = nil
    ) {
        self.client = client
        self.filesScanned = filesScanned
        self.rawEvents = rawEvents
        self.countedEvents = countedEvents
        self.duplicatesDropped = duplicatesDropped
        self.forkReplaysDropped = forkReplaysDropped
        self.compressedDecoded = compressedDecoded
        self.compressedSkipped = compressedSkipped
        self.totalTokens = totalTokens
        self.unpricedTokens = unpricedTokens
        self.costUSD = costUSD
        self.note = note
    }
}

public struct TokenSpendDayBucket: Codable, Sendable, Equatable, Identifiable {
    public var id: Date { date }
    public let date: Date
    public let tokens: TokenBreakdown
    public let cost: TokenCostBreakdown
    public let unpricedTokens: Int
    public let eventsCount: Int

    public init(
        date: Date,
        tokens: TokenBreakdown = TokenBreakdown(),
        cost: TokenCostBreakdown = TokenCostBreakdown(),
        unpricedTokens: Int = 0,
        eventsCount: Int = 0
    ) {
        self.date = date
        self.tokens = tokens
        self.cost = cost
        self.unpricedTokens = unpricedTokens
        self.eventsCount = eventsCount
    }
}

public struct TokenSpendHourBucket: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { hour }
    public let hour: Int // 0...23
    public let tokens: TokenBreakdown
    public let cost: TokenCostBreakdown
    public let eventsCount: Int
}

public struct TokenSpendClientSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: TokenSpendClient { client }
    public let client: TokenSpendClient
    public let tokens: TokenBreakdown
    public let cost: TokenCostBreakdown
    public let unpricedTokens: Int
    public let eventsCount: Int
    public let costShare: Double // 0...1
    public let tokenShare: Double // 0...1
}

public struct TokenSpendModelSummary: Codable, Sendable, Equatable, Identifiable {
    public var id: String { modelKey }
    public let modelKey: String
    public let displayName: String
    public let tokens: TokenBreakdown
    public let cost: TokenCostBreakdown
    public let isPriced: Bool
    public let eventsCount: Int
    public let costShare: Double
    public let tokenShare: Double
}

/// Complete, UI-ready snapshot of local Token Spend for a chosen span and optional client/account filter.
public struct TokenSpendReport: Codable, Sendable, Equatable {
    public let span: TokenSpendSpan
    public let clientFilter: TokenSpendClient?
    public let accountFilter: String?
    public let generatedAt: Date
    public let scanDurationMs: Int
    public let totalTokens: TokenBreakdown
    public let totalCost: TokenCostBreakdown
    /// All-accounts, all-clients cumulative tokens for the selected `span` (remains invariant even when filtering on a 0-usage switched account).
    public let unfilteredSpanTotalTokens: Int
    /// All-accounts, all-clients cumulative USD cost for the selected `span`.
    public let unfilteredSpanTotalCostUSD: Double
    public let unpricedTokens: Int
    public let unpricedModels: [String]
    public let eventsCount: Int
    public let activeDays: Int
    public let currentStreakDays: Int
    /// Continuous gap-filled daily buckets for the chosen span (or last 30 days for `.today`).
    public let days: [TokenSpendDayBucket]
    /// 24-hour buckets for today (used when `span == .today`).
    public let todayHours: [TokenSpendHourBucket]
    /// 16-week (112 days) continuous daily buckets ending today for the Braun heatmap.
    public let heatmapDays: [TokenSpendDayBucket]
    public let clients: [TokenSpendClientSummary]
    public let accounts: [TokenSpendAccountSummary]
    public let models: [TokenSpendModelSummary]
    public let audit: [TokenSpendAuditEntry]
    public let hasPartialSources: Bool
    public let hasSkippedCompressedFiles: Bool

    public var isEmpty: Bool {
        totalTokens.total == 0 && eventsCount == 0
    }

    public static func empty(
        span: TokenSpendSpan = .sevenDays,
        clientFilter: TokenSpendClient? = nil,
        accountFilter: String? = nil
    ) -> TokenSpendReport {
        TokenSpendReport(
            span: span,
            clientFilter: clientFilter,
            accountFilter: accountFilter,
            generatedAt: Date(),
            scanDurationMs: 0,
            totalTokens: TokenBreakdown(),
            totalCost: TokenCostBreakdown(),
            unfilteredSpanTotalTokens: 0,
            unfilteredSpanTotalCostUSD: 0,
            unpricedTokens: 0,
            unpricedModels: [],
            eventsCount: 0,
            activeDays: 0,
            currentStreakDays: 0,
            days: [],
            todayHours: [],
            heatmapDays: [],
            clients: [],
            accounts: [],
            models: [],
            audit: [],
            hasPartialSources: false,
            hasSkippedCompressedFiles: false
        )
    }

    public static func formatCompactTokens(_ count: Int) -> String {
        let v = Double(count)
        if v >= 1_000_000_000_000 { return String(format: "%.2fT", v / 1_000_000_000_000) }
        if v >= 100_000_000_000 { return String(format: "%.1fB", v / 1_000_000_000) }
        if v >= 1_000_000_000 { return String(format: "%.2fB", v / 1_000_000_000) }
        if v >= 100_000_000 { return String(format: "%.0fM", v / 1_000_000) }
        if v >= 10_000_000 { return String(format: "%.1fM", v / 1_000_000) }
        if v >= 1_000_000 { return String(format: "%.2fM", v / 1_000_000) }
        if v >= 10_000 { return String(format: "%.1fK", v / 1_000) }
        if v >= 1_000 { return String(format: "%.2fK", v / 1_000) }
        return "\(count)"
    }

    /// Chinese billion (`亿`) companion label for large totals (`>= 100M`), e.g. `557.1 亿`.
    public static func formatChineseYi(_ count: Int) -> String? {
        guard count >= 100_000_000 else { return nil }
        let yi = Double(count) / 100_000_000.0
        if yi >= 1000 { return String(format: "%.0f 亿", yi) }
        return String(format: "%.1f 亿", yi)
    }
}
