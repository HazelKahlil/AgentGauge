import AppKit
import Foundation

public enum AgentCategory: String, CaseIterable, Sendable {
    case codingAgent = "Coding Agent & AI IDE"
    case modelVendor = "自研大模型 · 官方套餐与消费端"
    case apiGateway = "API 余额与聚合网关"

    public var shortTabTitle: String {
        switch self {
        case .codingAgent: return "Coding"
        case .modelVendor: return "大模型"
        case .apiGateway: return "API 网关"
        }
    }
}

public enum AgentID: String, CaseIterable, Codable, Sendable, Identifiable {
    // I · Official Coding Agents & AI IDEs (37)
    case codex
    case antigravity
    case claude
    case cursor
    case grokbot
    case windsurf
    case workbuddy
    case kimicode
    case trae
    case kiro
    case vscode
    case qoder
    case zed
    case warp
    case devin
    case intellij
    case pycharm
    case webstorm
    case geminicli
    case grokcli
    case jetbrainsai
    case opencodego
    case commandcode
    case clinepass
    case dimagent
    case factory
    case kilocode
    case augment
    case ibmbob
    case gitkraken
    case xkiro
    case amp
    case codebuff
    case v0
    case devpass
    case helmcode
    case opendesign

    // II · First-Party Foundation Model Vendors & Consumer AI (34)
    case gemini
    case grok
    case deepseek
    case kimi
    case chatglm
    case zai
    case qwen
    case alibabatokenplan
    case qwencloud
    case doubao
    case minimax
    case stepfun
    case xiaomimimo
    case ollamacloud
    case openaiapi
    case xaiapi
    case perplexity
    case lechat
    case manus
    case poe
    case t3chat
    case elevenlabs
    case longcat
    case zoommate
    case notionai
    case nousportal
    case raycastai
    case abacus
    case venice
    case sakana
    case huggingface
    case replicate
    case tripo
    case v2ex

    // III · API Balances, Model Routers & Self-Hosted Gateways (19)
    case sub2api
    case newapi
    case litellm
    case bifrost
    case llmproxy
    case synthetic
    case chutes
    case hyper
    case atlascloud
    case aixy
    case neuralwatt
    case clawrouter
    case zenmux
    case deepinfra
    case typesafe
    case vercelaigateway
    case trustedrouter
    case siliconflow
    case siliconflowcn

    public var id: String { rawValue }

    public var catalogEntry: ProviderCatalogEntry {
        ProviderCatalog.entry(for: self)
    }

    public var category: AgentCategory {
        catalogEntry.category
    }

    public var displayName: String {
        if self == .cursor { return Self.cursorResolvedName() }
        return catalogEntry.displayName
    }

    public var shortName: String {
        if self == .cursor { return Self.cursorResolvedName() }
        return catalogEntry.shortName
    }

    /// Title shown in the catalog picker so both Grok Build and legacy Cursor users recognize the unified slot.
    public var catalogDisplayName: String {
        switch self {
        case .cursor: return "Grok Build (Cursor)"
        default: return shortName
        }
    }

    /// Adaptive name for `.cursor` following Cursor's official rebrand to `Grok Build`:
    /// - Shows `"Cursor"` when legacy `Cursor.app` is the installed bundle on disk;
    /// - Shows `"Grok Build"` when `Grok Build.app` is installed (or by default when no legacy `Cursor.app` bundle is present).
    public static func cursorResolvedName(installedAppURL: URL? = AgentID.cursor.installedAppURL) -> String {
        if let url = installedAppURL {
            let stem = url.deletingPathExtension().lastPathComponent.lowercased()
            if stem == "cursor" {
                return "Cursor"
            }
        }
        return "Grok Build"
    }

    /// Primary + alternate macOS Bundle Identifiers supported for this vendor's official app.
    public var bundleIdentifiers: [String] {
        catalogEntry.bundleIdentifiers
    }

    public var bundleIdentifier: String {
        bundleIdentifiers.first ?? ""
    }

    public func matches(bundleIdentifier bid: String) -> Bool {
        bundleIdentifiers.contains(bid)
    }

    /// True only for standalone `Grok Bot.app` (`com.anysphere.sand` / `ai.x.grokbot`), keeping `Grok Build.app` (formerly Cursor) on `.cursor`.
    public static func isStandaloneGrokBotApplication(
        at appURL: URL,
        bundleIdentifier: String? = nil,
        infoDictionary: [String: Any]? = nil
    ) -> Bool {
        let resolvedBID = bundleIdentifier ?? Bundle(url: appURL)?.bundleIdentifier
        if let bid = resolvedBID, AgentID.grokbot.bundleIdentifiers.contains(bid) {
            return true
        }
        let appBaseName = appURL.deletingPathExtension().lastPathComponent.lowercased()
        if appBaseName == "grok bot" || appBaseName == "grokbot" {
            return true
        }
        let plist = infoDictionary ?? Bundle(url: appURL)?.infoDictionary
        if let bundleName = (plist?["CFBundleName"] as? String)?.lowercased(),
           bundleName == "grok bot" || bundleName == "grokbot" {
            return true
        }
        return false
    }

    /// Path-aware bundle matcher keeping `Grok Build.app` + legacy `Cursor.app` on `.cursor`, and standalone `Grok Bot.app` on `.grokbot`.
    public func matchesApplication(
        at appURL: URL,
        bundleIdentifier: String?,
        infoDictionary: [String: Any]? = nil
    ) -> Bool {
        switch self {
        case .grokbot:
            return Self.isStandaloneGrokBotApplication(at: appURL, bundleIdentifier: bundleIdentifier, infoDictionary: infoDictionary)
        case .cursor:
            guard !Self.isStandaloneGrokBotApplication(at: appURL, bundleIdentifier: bundleIdentifier, infoDictionary: infoDictionary) else {
                return false
            }
            guard let bid = bundleIdentifier ?? Bundle(url: appURL)?.bundleIdentifier else { return false }
            return matches(bundleIdentifier: bid)
        default:
            guard let bid = bundleIdentifier ?? Bundle(url: appURL)?.bundleIdentifier else { return false }
            return matches(bundleIdentifier: bid)
        }
    }

    @MainActor
    public func runningApplications() -> [NSRunningApplication] {
        var seenPIDs = Set<pid_t>()
        var matches: [NSRunningApplication] = []
        for bid in bundleIdentifiers {
            for app in NSRunningApplication.runningApplications(withBundleIdentifier: bid) where !app.isTerminated {
                guard let url = app.bundleURL,
                      matchesApplication(at: url, bundleIdentifier: app.bundleIdentifier ?? bid),
                      seenPIDs.insert(app.processIdentifier).inserted else {
                    continue
                }
                matches.append(app)
            }
        }
        return matches
    }

    public var defaultAccentHex: String {
        catalogEntry.accentHex
    }

    public var defaultAccentColor: NSColor {
        NSColor.fromHex(defaultAccentHex) ?? NSColor(srgbRed: 0.33, green: 0.48, blue: 0.68, alpha: 1.0)
    }
}

// MARK: - Curated macOS Tahoe Mineral & Titanium Theme Presets (Low Saturation, High Legibility)

public struct MineralColorPreset: Identifiable, Sendable, Equatable {
    public let id: String
    public let name: String
    public let hex: String

    public init(id: String, name: String, hex: String) {
        self.id = id
        self.name = name
        self.hex = hex
    }

    public var nsColor: NSColor {
        NSColor.fromHex(hex) ?? NSColor(srgbRed: 0.35, green: 0.48, blue: 0.64, alpha: 1.0)
    }

    public static let defaultUIAccentHex = "#587BA3"

    public static let curated: [MineralColorPreset] = [
        MineralColorPreset(id: "mist_blue",   name: "钛雾蓝", hex: "#587BA3"),
        MineralColorPreset(id: "alpine_sage", name: "松石青", hex: "#478577"),
        MineralColorPreset(id: "iris_slate",  name: "暮云紫", hex: "#7268A6"),
        MineralColorPreset(id: "terracotta",  name: "陶土棕", hex: "#B07354"),
        MineralColorPreset(id: "fjord_teal",  name: "冰川青", hex: "#4B8494"),
        MineralColorPreset(id: "dusty_rose",  name: "烟灰粉", hex: "#A36A7B"),
        MineralColorPreset(id: "titanium",    name: "香槟钛", hex: "#8E7F6B")
    ]
}

extension AgentID {

    public var themeColorName: String {
        if self == .cursor { return "\(Self.cursorResolvedName()) 棱镜紫" }
        return catalogEntry.themeColorName
    }

    public var webLoginURL: URL? {
        catalogEntry.webLoginURLString.flatMap(URL.init(string:))
    }

    /// True only when this provider genuinely consumes WebKit cookies created by `openWebLogin(for:)`.
    public var usesWebKitSessionForQuota: Bool {
        catalogEntry.usesWebKitSessionForQuota
    }

    /// True when this provider reads cookies directly from the user's signed-in default browser
    /// via HTTP API (so "登录同步" opens the official page in the default browser and polls direct API).
    public var supportsDirectBrowserCookieSync: Bool {
        catalogEntry.supportsDirectBrowserCookieSync
    }

    /// True when either WebKit session sync or direct browser-cookie HTTP sync is supported.
    public var supportsBrowserLoginSync: Bool {
        (usesWebKitSessionForQuota || supportsDirectBrowserCookieSync) && webLoginURL != nil
    }

    public var authKind: ProviderAuthKind {
        catalogEntry.authKind
    }

    public var siteOptions: [ProviderSiteOption] {
        catalogEntry.siteOptions
    }

    public var searchKeywords: [String] {
        catalogEntry.searchKeywords
    }

    /// Non-WebKit local connection hint for CLI/desktop/API-key providers.
    public var localAuthGuidance: String? {
        catalogEntry.localAuthGuidance
    }

    public var cookieDomainSuffixes: [String] {
        catalogEntry.cookieDomainSuffixes
    }

    /// Exact HTTPS request hosts whose host-only and parent-domain cookies may be imported for this product.
    /// Prevents sibling subdomains (e.g. `mail.google.com`, `docs.google.com`) from ever being read or deleted.
    public var allowedCookieRequestHosts: [String] {
        guard let host = webLoginURL?.host?.lowercased() else { return [] }
        var hosts = [host]
        for extra in catalogEntry.extraCookieRequestHosts where !hosts.contains(extra.lowercased()) {
            hosts.append(extra.lowercased())
        }
        return hosts
    }
}

private final class InstalledAppLookupCache: @unchecked Sendable {
    static let shared = InstalledAppLookupCache()
    private let lock = NSLock()
    private var cache: [AgentID: URL?] = [:]
    private var lastFullScan: Date = .distantPast
    private var isRefreshingInBackground: Bool = false
    private let ttl: TimeInterval = 300.0
    private let scanQueue = DispatchQueue(label: "com.kahlil.AgentGauge.appScan", qos: .utility)

    func prewarmAsync() {
        lock.lock()
        guard !isRefreshingInBackground else {
            lock.unlock()
            return
        }
        isRefreshingInBackground = true
        lock.unlock()

        scanQueue.async { [weak self] in
            guard let self else { return }
            var fresh: [AgentID: URL?] = [:]
            fresh.reserveCapacity(AgentID.allCases.count)
            for id in AgentID.allCases {
                fresh[id] = self.resolveInstalledURL(for: id)
            }
            self.lock.lock()
            self.cache = fresh
            self.lastFullScan = Date()
            self.isRefreshingInBackground = false
            self.lock.unlock()
        }
    }

    func url(for agentID: AgentID) -> URL? {
        let now = Date()
        lock.lock()
        let entry = cache[agentID]
        let isStale = now.timeIntervalSince(lastFullScan) >= ttl
        lock.unlock()

        if let entry {
            // Stale-while-revalidate: NEVER block @MainActor with 90x LaunchServices IPC when TTL expires!
            if isStale {
                prewarmAsync()
            }
            return entry
        }

        // Fast path for agents with no desktop bundle IDs (zero LaunchServices IPC!)
        if agentID.bundleIdentifiers.isEmpty && agentID != .cursor && agentID != .grokbot {
            lock.lock()
            cache[agentID] = nil
            lock.unlock()
            return nil
        }

        let resolved = resolveInstalledURL(for: agentID)
        lock.lock()
        cache[agentID] = resolved
        if lastFullScan == .distantPast {
            lastFullScan = now
        }
        lock.unlock()
        return resolved
    }

    private func resolveInstalledURL(for agentID: AgentID) -> URL? {
        if agentID.bundleIdentifiers.isEmpty && agentID != .cursor && agentID != .grokbot {
            return nil
        }

        let fm = FileManager.default
        let homeApps = fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true).path

        // Check explicit canonical bundle locations first (`Grok Build.app` precedes `Cursor.app` for `.cursor`; `Grok Bot.app` for `.grokbot`)
        var candidateURLs: [URL] = []
        if agentID == .cursor {
            for name in ["Grok Build.app", "Cursor.app"] {
                candidateURLs.append(URL(fileURLWithPath: "/Applications/\(name)"))
                candidateURLs.append(URL(fileURLWithPath: "\(homeApps)/\(name)"))
            }
        } else if agentID == .grokbot {
            candidateURLs.append(URL(fileURLWithPath: "/Applications/Grok Bot.app"))
            candidateURLs.append(URL(fileURLWithPath: "\(homeApps)/Grok Bot.app"))
        }

        for bid in agentID.bundleIdentifiers {
            candidateURLs.append(contentsOf: NSWorkspace.shared.urlsForApplications(withBundleIdentifier: bid))
            if let primary = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bid) {
                candidateURLs.append(primary)
            }
        }

        var seenPaths = Set<String>()
        for url in candidateURLs {
            let clean = url.standardizedFileURL
            guard seenPaths.insert(clean.path).inserted,
                  fm.fileExists(atPath: clean.path),
                  agentID.matchesApplication(at: clean, bundleIdentifier: Bundle(url: clean)?.bundleIdentifier) else {
                continue
            }
            return clean
        }
        return nil
    }
}

public extension AgentID {
    static func prewarmInstalledAppsAsync() {
        InstalledAppLookupCache.shared.prewarmAsync()
    }

    var installedAppURL: URL? {
        InstalledAppLookupCache.shared.url(for: self)
    }

    var isInstalledOnMac: Bool {
        installedAppURL != nil
    }

    static let defaultCoreSet: [AgentID] = [.antigravity, .cursor, .grokbot, .codex, .claude, .workbuddy]
}

public struct QuotaWindow: Sendable, Equatable {
    public let label: String
    public let remainingPercent: Double // 0...100
    public let resetsAt: Date?
    public let resetText: String?
    public let isPrimary: Bool
    /// Length of the rolling/fixed quota window in seconds when known (used for burn-rate forecasting).
    public let windowSeconds: Int?
    /// True only when `windowSeconds` is a known window length reported or structurally defined by the provider.
    public let reportsLength: Bool
    /// True when the upstream explicitly flags this window as exhausted / rate-limited.
    public let isExhausted: Bool

    public init(
        label: String,
        remainingPercent: Double,
        resetsAt: Date? = nil,
        resetText: String? = nil,
        isPrimary: Bool = false,
        windowSeconds: Int? = nil,
        reportsLength: Bool = false,
        isExhausted: Bool = false
    ) {
        self.label = label
        self.remainingPercent = max(0, min(100, remainingPercent))
        self.resetsAt = QuotaSnapshot.sanitizedResetDate(resetsAt)
        self.resetText = resetText
        self.isPrimary = isPrimary
        self.windowSeconds = windowSeconds.flatMap { $0 > 0 ? $0 : nil }
        self.reportsLength = reportsLength && (windowSeconds ?? 0) > 0
        self.isExhausted = isExhausted
    }

    /// Fraction of the window elapsed in `0...1`, or `nil` when reset time or window length is unavailable.
    public func elapsedFraction(at now: Date = Date()) -> Double? {
        guard reportsLength, let resetsAt, let length = windowSeconds, length > 0 else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        let total = Double(length)
        guard remaining > 0, remaining <= total * 1.05 else { return nil }
        return max(0, min(1, (total - remaining) / total))
    }

    public func formattedCountdown(now: Date = Date()) -> String {
        if let resetsAt {
            let diff = Int(resetsAt.timeIntervalSince(now))
            if diff <= 0 { return L10n.tr("即将重置") }
            let days = diff / 86400
            let hours = (diff % 86400) / 3600
            let mins = (diff % 3600) / 60
            if days > 0 {
                return "\(days)d \(hours)h"
            } else if hours > 0 {
                return "\(hours)h \(mins)m"
            } else {
                return "\(max(1, mins))m"
            }
        }
        if let resetText, !resetText.isEmpty {
            return L10n.tr(resetText)
        }
        return "—"
    }
}

public struct QuotaSnapshot: Sendable, Equatable {
    public let agentID: AgentID
    public let remainingPercent: Double? // nil = unauthenticated or unavailable (NEVER fabricated as 100%!)
    public let creditsRemaining: Int?    // non-nil for Credits-based agents (e.g. WorkBuddy / Windsurf 积分)
    public let creditsTotal: Int?
    public let balanceDisplay: String?   // non-nil for API currency balance pools (e.g. DeepSeek / Kimi "¥11.28")
    public let dockBalanceShort: String? // compact currency label for 144x144 Dock icon (e.g. "¥11")
    public let accountEmail: String?     // Verified unique account email (used for continuity & per-account multiplier keys)
    public let accountHandle: String?    // Optional non-email display nickname / handle (e.g. domestic CN phone-login nickname)
    public let planTier: String?         // Subscription plan & multiplier (e.g. Google AI Ultra, Pro Lite (5x), Max 20x)
    public let primaryLabel: String?
    public let resetsAt: Date?
    public let resetText: String?
    public let windows: [QuotaWindow]
    public let subtitle: String?
    public let isWorking: Bool
    public let sourceDescription: String
    public let updatedAt: Date
    public let requiresWebLogin: Bool
    public let errorMessage: String?

    public init(
        agentID: AgentID,
        remainingPercent: Double?,
        creditsRemaining: Int? = nil,
        creditsTotal: Int? = nil,
        balanceDisplay: String? = nil,
        dockBalanceShort: String? = nil,
        accountEmail: String? = nil,
        accountHandle: String? = nil,
        planTier: String? = nil,
        primaryLabel: String? = nil,
        resetsAt: Date? = nil,
        resetText: String? = nil,
        windows: [QuotaWindow] = [],
        subtitle: String? = nil,
        isWorking: Bool = false,
        sourceDescription: String,
        updatedAt: Date = Date(),
        requiresWebLogin: Bool = false,
        errorMessage: String? = nil
    ) {
        self.agentID = agentID
        self.remainingPercent = remainingPercent.map { max(0, min(100, $0)) }
        self.creditsRemaining = creditsRemaining
        self.creditsTotal = creditsTotal
        self.balanceDisplay = balanceDisplay?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.dockBalanceShort = dockBalanceShort?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.accountEmail = accountEmail?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.accountHandle = accountHandle?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.planTier = planTier?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        self.primaryLabel = primaryLabel
        self.resetsAt = Self.sanitizedResetDate(resetsAt)
        self.resetText = resetText
        self.windows = windows
        self.subtitle = subtitle
        self.isWorking = isWorking
        self.sourceDescription = sourceDescription
        self.updatedAt = updatedAt
        self.requiresWebLogin = requiresWebLogin
        self.errorMessage = errorMessage
    }

    public static func unavailableCardText(for snapshot: Self?, isProbing: Bool) -> String {
        guard let snapshot else { return L10n.tr(isProbing ? "探测中" : "等待探测") }
        return snapshot.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? snapshot.agentID.localAuthGuidance
            ?? L10n.tr(snapshot.requiresWebLogin ? "需登录" : "暂无额度数据")
    }

    public var isCreditsBased: Bool {
        creditsRemaining != nil || balanceDisplay != nil
    }

    public var hasLiveReading: Bool {
        remainingPercent != nil || creditsRemaining != nil || balanceDisplay != nil
    }

    public var displayAccountStatus: String {
        if let acct = accountEmail, !acct.isEmpty {
            return acct
        }
        if let handle = accountHandle, !handle.isEmpty {
            return handle
        }
        if hasLiveReading {
            return "已连接（\(sourceDescription)）"
        }
        return "未识别 / 未登录"
    }

    /// Minimum plausible reset timestamp (`2000-01-01T00:00:00Z`).
    /// Filters unset Unix epoch sentinels (`0`, `1970-01-01T00:00:00Z`) across all providers so untouched buckets
    /// never display false "即将重置" or repeatedly invalidate caches.
    public static let minimumValidResetEpoch: TimeInterval = 946_684_800
    public static let maximumValidResetEpoch: TimeInterval = 4_102_444_800 // 2100-01-01T00:00:00Z

    public static func sanitizedResetDate(_ date: Date?) -> Date? {
        guard let date else { return nil }
        let ts = date.timeIntervalSince1970
        guard ts.isFinite, ts >= minimumValidResetEpoch, ts <= maximumValidResetEpoch else { return nil }
        return date
    }

    private static func normalizeEpochSeconds(_ rawValue: Double) -> TimeInterval? {
        guard rawValue.isFinite, rawValue > 0 else { return nil }
        // Any epoch > 1e11 (~year 5138 in seconds, or 1973-03-03 in milliseconds) is millisecond-denominated.
        let secs = rawValue > 100_000_000_000 ? (rawValue / 1000.0) : rawValue
        return secs
    }

    /// Shared reset timestamp parser for all providers (Unix seconds, Unix milliseconds, fractional/standard ISO-8601).
    public static func parseValidResetDate(from raw: Any?) -> Date? {
        if let d = raw as? Date {
            return sanitizedResetDate(d)
        }
        if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            guard let secs = normalizeEpochSeconds(n.doubleValue) else { return nil }
            return sanitizedResetDate(Date(timeIntervalSince1970: secs))
        }
        if let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            let fFrac = ISO8601DateFormatter()
            fFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let d = fFrac.date(from: s) {
                return sanitizedResetDate(d)
            }
            let fStd = ISO8601DateFormatter()
            fStd.formatOptions = [.withInternetDateTime]
            if let d = fStd.date(from: s) {
                return sanitizedResetDate(d)
            }
            if let v = Double(s), let secs = normalizeEpochSeconds(v) {
                return sanitizedResetDate(Date(timeIntervalSince1970: secs))
            }
        }
        return nil
    }

    /// Boundary-honest integer percentage:
    /// - `<= 0.05%` -> `0` (truly exhausted / rate-limited)
    /// - `(0.05%, 1.0%)` -> `1` (sliver of quota remains; never falsely reports hard `0%`)
    /// - `(99.0%, 99.95%)` -> `99` (already consumed tokens; never falsely reports untouched `100%`)
    public static func displayPercentInt(_ pct: Double) -> Int {
        let clamped = max(0, min(100, pct))
        if clamped <= 0.05 { return 0 }
        if clamped < 1.0 { return 1 }
        if clamped > 99.0 && clamped < 99.95 { return 99 }
        return Int(round(clamped))
    }

    /// True when quota/credits/balance/tier/pool/windows/error meaningfully changed (prevents repetitive 120s log spam).
    public func hasMeaningfulChange(from previous: QuotaSnapshot?) -> Bool {
        guard let prev = previous else { return true }
        let curPct = remainingPercent.map(Self.displayPercentInt)
        let prevPct = prev.remainingPercent.map(Self.displayPercentInt)
        let curWins = windows.map { "\($0.label):\(Self.displayPercentInt($0.remainingPercent))" }
        let prevWins = prev.windows.map { "\($0.label):\(Self.displayPercentInt($0.remainingPercent))" }
        return curPct != prevPct
            || curWins != prevWins
            || primaryLabel != prev.primaryLabel
            || creditsRemaining != prev.creditsRemaining
            || balanceDisplay != prev.balanceDisplay
            || planTier != prev.planTier
            || requiresWebLogin != prev.requiresWebLogin
            || errorMessage != prev.errorMessage
    }

    /// Compact pill badge for tight card headers (e.g. "AI Ultra · 20x", "Pro Lite · 5x", "Pro · 20x", "Max · 20x", "Ultra · 20x", "Plus").
    /// Always preserves explicit `Nx` multipliers (`3x`, `5x`, `10x`, `20x`) without ever truncating them off.
    public var compactPlanBadge: String? {
        guard let raw = planTier, !raw.isEmpty else { return nil }
        let lower = raw.lowercased()

        // Extract any explicit multiplier token (e.g. "20x", "5x", "3x") once up front so it is never lost
        let detectedMult: String? = {
            if let range = lower.range(of: #"\b(20|10|5|3|2)x\b"#, options: .regularExpression) {
                return String(lower[range])
            }
            return nil
        }()
        func withMult(_ base: String) -> String {
            guard let m = detectedMult else { return base }
            if base.lowercased().contains(m) { return base }
            return "\(base) · \(m)"
        }

        if lower.contains("google ai ultra") { return withMult("AI Ultra") }
        if lower.contains("google ai pro")   { return withMult("AI Pro") }
        if lower.contains("pro lite")        { return withMult("Pro Lite") }
        if lower.contains("chatgpt pro")     { return withMult("Pro") }
        if lower.contains("chatgpt plus")    { return withMult("Plus") }
        if lower.contains("chatgpt team")    { return withMult("Team") }
        if lower.contains("chatgpt go")      { return withMult("Go") }
        if lower.contains("claude max") || lower == "max" || lower.hasPrefix("max ") || lower.hasPrefix("max·") {
            return withMult("Max")
        }
        if lower.contains("claude pro")      { return withMult("Pro") }
        if lower.contains("copilot pro+")    { return withMult("Pro+") }
        if lower.contains("copilot pro")     { return withMult("Copilot Pro") }
        if lower.contains("copilot free")    { return "Free" }
        if lower.contains("copilot business") { return "Business" }
        if lower.contains("deepseek api")    { return "API 余额" }
        if lower.contains("kimi api")        { return "API 余额" }
        if lower.contains("kimi code") {
            let stripped = raw.replacingOccurrences(of: "Kimi Code", with: "", options: .caseInsensitive)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return withMult(stripped.isEmpty ? "Kimi Code" : stripped)
        }
        if lower.contains("coding plan")     { return withMult("Coding Plan") }
        if lower.contains("token plan")      { return withMult("Token Plan") }
        if lower.contains("supergrok heavy") { return withMult("Heavy") }
        if lower.contains("supergrok")       { return withMult("SuperGrok") }
        if lower.hasPrefix("pro+") || lower.contains("pro plus") { return withMult("Pro+") }
        if lower.hasPrefix("ultra")          { return withMult("Ultra") }
        if lower.hasPrefix("premium")        { return withMult("Premium") }
        if lower.contains("套餐")            { return withMult(raw.replacingOccurrences(of: "套餐", with: "").trimmingCharacters(in: .whitespaces)) }

        if let m = detectedMult {
            let stripped = Self.stripMultiplierSuffix(from: raw)
            let shortBase = stripped.count > 10 ? String(stripped.prefix(9)) + "…" : stripped
            return shortBase.isEmpty ? m : "\(shortBase) · \(m)"
        }
        if raw.count > 14 {
            return String(raw.prefix(13)) + "…"
        }
        return raw
    }

    public static func stripMultiplierSuffix(from tier: String) -> String {
        var s = tier
        let patterns = [
            #"\s*\(\s*(?:20|10|5|3|2)x\s*\)"#,
            #"\s*[·•\-]\s*(?:20|10|5|3|2)x\b"#,
            #"\s+\b(?:20|10|5|3|2)x\b"#
        ]
        for pat in patterns {
            s = s.replacingOccurrences(of: pat, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns a copy of this snapshot with an explicit per-account multiplier (`3x` / `5x` / `20x`) applied cleanly to `planTier`.
    public func applyingPlanMultiplier(_ choice: PlanMultiplierChoice) -> QuotaSnapshot {
        guard choice != .auto else { return self }
        let baseRaw = Self.stripMultiplierSuffix(from: planTier ?? "")
        let formattedTier: String = {
            if baseRaw.isEmpty {
                switch agentID {
                case .antigravity, .gemini: return "Google AI Ultra (\(choice.rawValue))"
                case .codex: return choice == .x20 ? "ChatGPT Pro (20x)" : "ChatGPT Pro Lite (\(choice.rawValue))"
                case .claude: return "Claude Max (\(choice.rawValue))"
                case .cursor: return choice == .x20 ? "Ultra · 20x" : "Pro+ · \(choice.rawValue)"
                case .grokbot, .grok: return choice == .x20 ? "SuperGrok Heavy · 20x" : "SuperGrok (\(choice.rawValue))"
                default: return choice.rawValue
                }
            }
            if agentID == .codex {
                let low = baseRaw.lowercased()
                if choice == .x20 && low.contains("pro lite") {
                    return "ChatGPT Pro (20x)"
                }
                if choice == .x5 && low == "chatgpt pro" {
                    return "ChatGPT Pro Lite (5x)"
                }
            }
            if agentID == .claude {
                let low = baseRaw.lowercased()
                if low == "pro" || low == "claude pro" || low == "max" || low == "claude max" {
                    return "Claude Max (\(choice.rawValue))"
                }
            }
            return "\(baseRaw) (\(choice.rawValue))"
        }()

        return QuotaSnapshot(
            agentID: agentID,
            remainingPercent: remainingPercent,
            creditsRemaining: creditsRemaining,
            creditsTotal: creditsTotal,
            balanceDisplay: balanceDisplay,
            dockBalanceShort: dockBalanceShort,
            accountEmail: accountEmail,
            accountHandle: accountHandle,
            planTier: formattedTier,
            primaryLabel: primaryLabel,
            resetsAt: resetsAt,
            resetText: resetText,
            windows: windows,
            subtitle: subtitle,
            isWorking: isWorking,
            sourceDescription: sourceDescription,
            updatedAt: updatedAt,
            requiresWebLogin: requiresWebLogin,
            errorMessage: errorMessage
        )
    }

    /// Combined single-line account + subscription summary.
    public var formattedIdentityLine: String? {
        var parts: [String] = []
        if let tier = planTier, !tier.isEmpty {
            parts.append(tier)
        }
        if let acct = accountEmail, !acct.isEmpty {
            parts.append(acct)
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// Formatted value for Settings Bento Card (e.g. "¥11.28", "500 积分", or "85%").
    public func formattedCardValue(showPercentageSign: Bool) -> String {
        if let bal = balanceDisplay {
            return bal
        }
        if let credits = creditsRemaining {
            return "\(credits) 积分"
        }
        guard let rem = remainingPercent else { return "—" }
        return "\(Self.displayPercentInt(rem))\(showPercentageSign ? "%" : "")"
    }

    /// Compact formatted value for the 144x144 Dock Icon (never appends % for Credits or Currency Balance!).
    public func formattedDockIconValue(showPercentageSign: Bool) -> String {
        if let shortBal = dockBalanceShort {
            return shortBal
        }
        if let bal = balanceDisplay {
            return bal
        }
        if let credits = creditsRemaining {
            if credits >= 10_000 {
                return String(format: "%.0fk", Double(credits) / 1000.0)
            } else if credits >= 1_000 {
                let k = Double(credits) / 1000.0
                return k.truncatingRemainder(dividingBy: 1.0) < 0.05
                    ? String(format: "%.0fk", k)
                    : String(format: "%.1fk", k)
            }
            return "\(credits)"
        }
        guard let rem = remainingPercent else { return "" }
        return "\(Self.displayPercentInt(rem))\(showPercentageSign ? "%" : "")"
    }

    /// Formatted summary for Hover Tooltip & Menu Bar (e.g. "余额 ¥11.28", "剩 500/500 积分", or "剩 85%").
    public func formattedTooltipValue(showPercentageSign: Bool) -> String {
        if let bal = balanceDisplay {
            return "余额 \(bal)"
        }
        if let credits = creditsRemaining {
            if let total = creditsTotal, total > 0 {
                return "剩 \(credits)/\(total) 积分"
            }
            return "剩 \(credits) 积分"
        }
        guard let rem = remainingPercent else { return "—" }
        return "剩 \(Self.displayPercentInt(rem))\(showPercentageSign ? "%" : "")"
    }

    public func formattedCountdown(now: Date = Date()) -> String {
        if let resetsAt {
            let diff = Int(resetsAt.timeIntervalSince(now))
            if diff <= 0 { return L10n.tr("即将重置") }
            let days = diff / 86400
            let hours = (diff % 86400) / 3600
            let mins = (diff % 3600) / 60
            if days > 0 {
                return "\(days)d \(hours)h"
            } else if hours > 0 {
                return "\(hours)h \(mins)m"
            } else {
                return "\(max(1, mins))m"
            }
        }
        if let resetText, !resetText.isEmpty {
            return L10n.tr(resetText)
        }
        return "—"
    }
}

public protocol UsageProvider: Sendable {
    var agentID: AgentID { get }
    func fetchSnapshot() async -> QuotaSnapshot
}

public enum TooltipDetailMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case multiModel = "multiModel"
    case primaryOnly = "primaryOnly"
    case off = "off"

    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .multiModel: return "多模型 / 多窗口明细"
        case .primaryOnly: return "仅显示主/周额度"
        case .off: return "关闭上方悬停详情"
        }
    }
}

/// Controls which isolated quota pool drives Antigravity's primary Dock water level & hero percentage.
/// Antigravity enforces separate 5h + Weekly pools for Google Gemini models vs 3P (Claude / GPT) models.
public enum AntigravityPoolFocus: String, CaseIterable, Codable, Sendable, Identifiable {
    case autoActiveModel = "autoActiveModel"
    case minBottleneck = "minBottleneck"
    case geminiOnly = "geminiOnly"
    case anthropicOnly = "anthropicOnly"

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .autoActiveModel: return L10n.tr("跟随模型")
        case .minBottleneck:   return L10n.tr("双池最低")
        case .geminiOnly:      return "Gemini"
        case .anthropicOnly:   return "Claude/GPT"
        }
    }

    public var helpDescription: String {
        switch self {
        case .autoActiveModel:
            return "自动识别 Antigravity 最近一次对话所用的模型池（Gemini 或 Claude / GPT），切换模型即刻同步水位"
        case .minBottleneck:
            return "始终显示 Gemini 池与 Claude / GPT 池中余量最低的木桶瓶颈，任一池见底立即预警"
        case .geminiOnly:
            return "固定在 Dock 图标主读数展示 Gemini 模型池余量"
        case .anthropicOnly:
            return "固定在 Dock 图标主读数展示 Claude / GPT 模型池余量"
        }
    }
}

/// Unified per-account subscription multiplier override (`自动 / 3x / 5x / 20x`) across tiered AI platforms
/// (Antigravity / Gemini AI Ultra, ChatGPT / Codex Pro, Claude Max, Cursor Ultra / Pro+, Grok Bot / SuperGrok).
public enum PlanMultiplierChoice: String, CaseIterable, Codable, Sendable, Identifiable {
    case auto = "auto"
    case x3 = "3x"
    case x5 = "5x"
    case x20 = "20x"

    public var id: String { rawValue }

    public var shortTitle: String {
        switch self {
        case .auto: return L10n.tr("自动")
        case .x3:   return "3x"
        case .x5:   return "5x"
        case .x20:  return "20x"
        }
    }
}

public extension AgentID {
    /// Multiplier choices relevant to each tiered AI subscription platform.
    var supportedMultiplierChoices: [PlanMultiplierChoice] {
        switch self {
        case .antigravity, .gemini, .codex, .claude, .grokbot, .grok:
            return [.auto, .x5, .x20]
        case .cursor:
            return [.auto, .x3, .x5, .x20]
        default:
            return []
        }
    }

    var supportsPlanMultiplierBadge: Bool {
        !supportedMultiplierChoices.isEmpty
    }
}

/// Kept as an alias so existing references stay source-compatible.
public typealias AntigravityUltraMultiplier = PlanMultiplierChoice

public enum DockBadgeStyle: String, CaseIterable, Codable, Sendable, Identifiable {
    // 0 · High-Clarity 42pt Instrument Readout Styles (5)
    case solidBottomPill = "solidBottomPill"
    case slimBarCorner = "slimBarCorner"
    case sideRuleGauge = "sideRuleGauge"
    case compactRingTag = "compactRingTag"
    case dualLineReset = "dualLineReset"

    // I · Liquid Water Styles (4: #01 Screenshot Replica, 2 Kept Pure-Text Styles, #19 Concentric Auto-Dodge)
    case refTopTimerScrim = "refTopTimerScrim"
    case pureSplitText = "pureSplitText"
    case haloText = "haloText"
    case concentricAutoDodge = "concentricAutoDodge"

    // II · Precision Optical & Hardware Instrument Styles (4: #07, #08, #09, #11)
    case apertureSweep = "apertureSweep"
    case retroLEDMatrix = "retroLEDMatrix"
    case dualTrackHUD = "dualTrackHUD"
    case braunAnalogNeedle = "braunAnalogNeedle"

    // III · Luminous Micro-Cells & Floating Dynamic Pods (3: #15, #20, #23)
    case bottomPrismCells = "bottomPrismCells"
    case topDynamicIsland = "topDynamicIsland"
    case topEnergyBrow = "topEnergyBrow"

    public var id: String { rawValue }

    public var usesLiquidWater: Bool {
        true
    }

    public var title: String {
        switch self {
        case .solidBottomPill:     return "高对比实底 · 下部居中大读数"
        case .slimBarCorner:       return "极细底栏余量条 + 角落读数"
        case .sideRuleGauge:       return "精密窄竖侧尺 + 底部读数"
        case .compactRingTag:      return "下部圆环进度 + 数字紧凑短签"
        case .dualLineReset:       return "下部余量与重置倒计时双行标"
        case .refTopTimerScrim:    return "截图原版 · 顶栏时间 + 微阴白字"
        case .pureSplitText:       return "纯数字 · 随水波动态反相"
        case .haloText:            return "纯数字 · 微晶护边描边字"
        case .concentricAutoDodge: return "同心 R角磨砂章 · 低水自动避让"
        case .apertureSweep:       return "相机光学光圈扇叶扫描"
        case .retroLEDMatrix:      return "复古像素 LED 辉光点阵带"
        case .dualTrackHUD:        return "底部 5h/周限双轨微仪表 HUD"
        case .braunAnalogNeedle:   return "博朗极简圆弧刻度 + 橙红指针"
        case .bottomPrismCells:    return "底部 5 颗辉光小方块 + 双读数"
        case .topDynamicIsland:    return "顶部居中毛玻璃灵动微岛"
        case .topEnergyBrow:       return "顶部内弧发光能量眉"
        }
    }

    public var shortTitle: String {
        let raw: String
        switch self {
        case .solidBottomPill:     raw = "实底大读数"
        case .slimBarCorner:       raw = "底栏细条读数"
        case .sideRuleGauge:       raw = "窄竖侧尺读数"
        case .compactRingTag:      raw = "圆环紧凑短签"
        case .dualLineReset:       raw = "余量重置双行"
        case .refTopTimerScrim:    raw = "截图顶栏时间"
        case .pureSplitText:       raw = "动态反相字"
        case .haloText:            raw = "微晶描边字"
        case .concentricAutoDodge: raw = "同心R角(避让)"
        case .apertureSweep:       raw = "光圈扇叶扫描"
        case .retroLEDMatrix:      raw = "像素LED点阵"
        case .dualTrackHUD:        raw = "双轨微仪表"
        case .braunAnalogNeedle:   raw = "博朗圆弧指针"
        case .bottomPrismCells:    raw = "底部5格晶块"
        case .topDynamicIsland:    raw = "顶部灵动微岛"
        case .topEnergyBrow:       raw = "顶部弧形光眉"
        }
        return L10n.tr(raw)
    }

    public var symbolName: String {
        switch self {
        case .solidBottomPill:     return "inset.filled.bottomthird.square"
        case .slimBarCorner:       return "capsule.lefthalf.filled"
        case .sideRuleGauge:       return "ruler"
        case .compactRingTag:      return "circle.circle"
        case .dualLineReset:       return "timer"
        case .refTopTimerScrim:    return "inset.filled.topthird.square"
        case .pureSplitText:       return "circle.lefthalf.striped.horizontal.inverse"
        case .haloText:            return "textformat.123"
        case .concentricAutoDodge: return "inset.filled.bottomleft.rectangle"
        case .apertureSweep:       return "camera.aperture"
        case .retroLEDMatrix:      return "circle.grid.3x3.fill"
        case .dualTrackHUD:        return "chart.bar.xaxis"
        case .braunAnalogNeedle:   return "gauge.with.needle"
        case .bottomPrismCells:    return "square.grid.4x3.fill"
        case .topDynamicIsland:    return "capsule.inset.filled"
        case .topEnergyBrow:       return "弧"
        }
    }
}

public enum NumberColorMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case smartInvert = "smartInvert"
    case smokeGray = "smokeGray"
    case obsidianBlack = "obsidianBlack"
    case adaptiveInk = "adaptiveInk"
    case white = "white"

    public static var studioCases: [NumberColorMode] {
        [.smartInvert, .smokeGray, .obsidianBlack, .adaptiveInk]
    }

    public var id: String { rawValue }
    public var title: String {
        let raw: String
        switch self {
        case .smartInvert:   raw = "智能反转"
        case .smokeGray:     raw = "高级烟灰"
        case .obsidianBlack: raw = "深黑曜石"
        case .adaptiveInk:   raw = "主题水色"
        case .white:         raw = "纯白"
        }
        return L10n.tr(raw)
    }
}

public extension NSColor {
    static func fromHex(_ hex: String) -> NSColor? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else {
            return nil
        }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    var srgbHexString: String {
        let c = usingColorSpace(.sRGB) ?? self
        let r = Int(round(max(0, min(1, c.redComponent)) * 255.0))
        let g = Int(round(max(0, min(1, c.greenComponent)) * 255.0))
        let b = Int(round(max(0, min(1, c.blueComponent)) * 255.0))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// APCA / Apple Liquid Glass HIG Adaptive Tonal Ink:
    /// Achieves 11:1–16:1 luminance contrast without hue clashing or muddy shadows.
    /// - Light icons (e.g. Antigravity / ChatGPT): ultra-deep same-hue editorial ink (Midnight Navy, Deep Forest, etc.)
    /// - Dark icons (e.g. Cursor): crisp luminous ice-tinted white in the same tonal family.
    func adaptiveDigitColor(isDarkIcon: Bool) -> NSColor {
        let srgb = usingColorSpace(.sRGB) ?? self
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 1
        srgb.getHue(&h, saturation: &s, brightness: &b, alpha: &a)

        if isDarkIcon {
            // Crisp luminous ice-tinted white — 15:1+ contrast on dark icons, harmonious with theme hue
            let tintS: CGFloat = min(0.14, s * 0.18)
            return NSColor(hue: h, saturation: tintS, brightness: 1.0, alpha: 1.0)
        } else {
            // Ultra-deep same-hue editorial ink — 11:1–15:1 contrast over translucent water AND bare white, zero hue clash!
            let inkS: CGFloat = s < 0.08 ? 0.08 : min(0.88, max(0.68, s))
            let inkB: CGFloat = 0.24
            return NSColor(hue: h, saturation: inkS, brightness: inkB, alpha: 1.0)
        }
    }
}

public extension String {
    var nilIfEmpty: String? {
        isEmpty ? nil : self
    }

    func decodeJWTPayload() -> [String: Any]? {
        let segments = split(separator: ".")
        guard segments.count >= 2 else { return nil }
        var base64 = String(segments[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = base64.count % 4
        if rem > 0 {
            base64 += String(repeating: "=", count: 4 - rem)
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }
}
