import Darwin
import Foundation
import SQLite3

// MARK: - Persistent Multi-Account Registry (Remembers Every Observed Account Across Switches)

/// Thread-safe, disk-backed directory of all accounts ever observed on this Mac across local AI clients.
///
/// Design invariants:
/// - Never stores secrets, tokens, cookies, or refresh tokens — only canonical `accountKey`, display label,
///   optional `planTier`, and `firstSeenAt`/`lastSeenAt` timestamps.
/// - Persisted atomically with `0600` POSIX permissions at `~/Library/Application Support/AgentGauge/token-spend-accounts-v1.json`.
/// - When a user switches accounts in Antigravity, Codex/ChatGPT, Claude Code, Grok, Gemini, or WorkBuddy, previous
///   accounts remain remembered and classified rather than overwritten, while newly switched unused accounts
///   are recognized immediately with `isActive = true`.
public final class TokenSpendAccountRegistry: @unchecked Sendable {
    public static let shared = TokenSpendAccountRegistry()

    private struct DiskPayload: Codable {
        var schemaVersion: Int = 1
        var profiles: [String: TokenSpendAccountProfile] = [:]
        /// Maps client-scoped raw IDs (e.g. Codex `creator_account_id` / `creator_user_id`) to canonical `accountKey`.
        var aliases: [String: String] = [:]
    }

    private let lock = NSLock()
    private let persistenceLock = NSLock()
    private let fileURL: URL?
    private var payload: DiskPayload
    private var batchDepth: Int = 0
    private var batchDirty: Bool = false
    private var cachedDiscovery: (homePath: String, authFP: UInt64, profileRev: UInt64, value: DiscoveredAccounts)? = nil

    public static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AgentGauge/token-spend-accounts-v1.json")
    }

    public init(fileURL: URL? = TokenSpendAccountRegistry.defaultFileURL()) {
        self.fileURL = fileURL
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           var decoded = try? JSONDecoder().decode(DiskPayload.self, from: data) {
            let placeholderSuffixes = ["@example.com", "@example.org", "@example.net", "@example.invalid", "@test.com", "@localhost"]
            let beforeCount = decoded.profiles.count
            decoded.profiles = decoded.profiles.filter { (_, prof) in
                let lower = prof.displayLabel.lowercased()
                return !placeholderSuffixes.contains(where: { lower.hasSuffix($0) })
            }
            self.payload = decoded
            if decoded.profiles.count != beforeCount {
                persistLatest()
            }
        } else {
            self.payload = DiskPayload()
        }
    }

    // MARK: - Canonical Keys & Recording

    public static func canonicalAccountKey(client: TokenSpendClient, identifier: String) -> String {
        let cleaned = identifier.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(client.rawValue):\(cleaned)"
    }

    public static func defaultAccountKey(for client: TokenSpendClient) -> String {
        "\(client.rawValue):__local__"
    }

    /// Maps an `AgentID` (from live quota snapshots) to the local `TokenSpendClient`(s) it feeds.
    public static func spendClients(for agentID: AgentID) -> [TokenSpendClient] {
        switch agentID {
        case .claude: return [.claudeCode]
        case .codex: return [.codex]
        case .antigravity: return [.antigravityIDE, .antigravityCLI]
        case .geminicli: return [.geminiCLI]
        case .opencodego: return [.openCode]
        case .kimicode: return [.kimiCode]
        case .clinepass: return [.clineFamily]
        case .qwen: return [.qwenCode]
        case .factory: return [.factoryDroid]
        case .amp: return [.amp]
        case .grokcli, .grokbot, .cursor: return [.grok]
        case .workbuddy: return [.workBuddy]
        default: return []
        }
    }

    /// Records a live account observed from `NousStore` quota probes so every signed-in account
    /// (including switched Antigravity / Codex / Claude accounts) is remembered permanently.
    public func recordObservedAccount(
        agentID: AgentID,
        email: String?,
        handle: String?,
        planTier: String?,
        now: Date = Date()
    ) {
        let rawLabel = (email?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? (handle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        guard let label = rawLabel else { return }

        let clients = Self.spendClients(for: agentID)
        guard !clients.isEmpty else { return }

        for client in clients {
            upsertProfile(
                client: client,
                identifier: label,
                displayLabel: label,
                planTier: Self.normalizePlanTier(planTier),
                markActive: true,
                observedAt: now
            )
        }
    }

    @discardableResult
    public func upsertProfile(
        client: TokenSpendClient,
        identifier: String,
        displayLabel: String? = nil,
        planTier: String? = nil,
        aliasRawID: String? = nil,
        aliasRawIDs: [String] = [],
        markActive: Bool = false,
        exclusiveActiveForClient: Bool = true,
        firstSeenAt: Date? = nil,
        observedAt: Date = Date()
    ) -> String {
        let trimmedID = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return Self.defaultAccountKey(for: client) }

        let key = Self.canonicalAccountKey(client: client, identifier: trimmedID)
        let label = (displayLabel?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? trimmedID
        let normalizedPlan = Self.normalizePlanTier(planTier)
        let earliest = firstSeenAt.map { min($0, observedAt) } ?? observedAt

        var shouldSave = false
        lock.lock()
        if markActive && exclusiveActiveForClient {
            for (k, var p) in payload.profiles where p.client == client && k != key && p.isActive {
                p.isActive = false
                payload.profiles[k] = p
                shouldSave = true
            }
        }
        if var existing = payload.profiles[key] {
            var changed = false
            if label != existing.displayLabel && (!label.hasPrefix("acct_") || existing.displayLabel.hasPrefix("acct_")) {
                existing.displayLabel = label
                changed = true
            }
            if let mergedPlan = Self.mergePlanTier(existing: existing.planTier, incoming: normalizedPlan),
               existing.planTier != mergedPlan {
                existing.planTier = mergedPlan
                changed = true
            }
            if earliest < existing.firstSeenAt {
                existing.firstSeenAt = earliest
                changed = true
            }
            if observedAt > existing.lastSeenAt {
                existing.lastSeenAt = observedAt
                changed = true
            }
            if markActive && !existing.isActive {
                existing.isActive = true
                changed = true
            }
            if changed {
                payload.profiles[key] = existing
                shouldSave = true
            }
        } else {
            payload.profiles[key] = TokenSpendAccountProfile(
                accountKey: key,
                client: client,
                displayLabel: label,
                planTier: normalizedPlan,
                firstSeenAt: earliest,
                lastSeenAt: observedAt,
                isActive: markActive
            )
            shouldSave = true
        }

        var allRawAliases = aliasRawIDs
        if let raw = aliasRawID { allRawAliases.append(raw) }
        for rawItem in allRawAliases {
            let raw = rawItem.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { continue }
            let aliasKey = "\(client.rawValue):\(raw.lowercased())"
            if payload.aliases[aliasKey] != key {
                payload.aliases[aliasKey] = key
                shouldSave = true
            }
        }

        var flush = false
        if shouldSave {
            cachedDiscovery = nil
            if batchDepth > 0 {
                batchDirty = true
            } else {
                flush = true
            }
        }
        lock.unlock()

        if flush { persistLatest() }
        return key
    }

    private func beginBatch() {
        lock.lock()
        batchDepth += 1
        lock.unlock()
    }

    private func endBatchAndPersistIfNeeded() {
        lock.lock()
        batchDepth = max(0, batchDepth - 1)
        let flush = batchDepth == 0 && batchDirty
        if flush { batchDirty = false }
        lock.unlock()
        if flush { persistLatest() }
    }

    /// Forces exact active-account set for `client` when an authoritative local auth file was read.
    public func setActiveAccountKeys(_ activeKeys: Set<String>, for client: TokenSpendClient) {
        guard !activeKeys.isEmpty || client == .codex else { return }
        var flush = false
        lock.lock()
        var changed = false
        for (k, var p) in payload.profiles where p.client == client {
            let shouldBeActive = activeKeys.contains(k)
            if p.isActive != shouldBeActive {
                p.isActive = shouldBeActive
                payload.profiles[k] = p
                changed = true
            }
        }
        if changed {
            cachedDiscovery = nil
            if batchDepth > 0 {
                batchDirty = true
            } else {
                flush = true
            }
        }
        lock.unlock()
        if flush { persistLatest() }
    }

    public func activeAccountKey(for client: TokenSpendClient) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let active = payload.profiles.values
            .filter({ $0.client == client && $0.isActive })
            .max(by: { $0.lastSeenAt < $1.lastSeenAt }) {
            return active.accountKey
        }
        // Historical switcher metadata is not proof of a live Codex identity.
        guard client != .codex else { return nil }
        return payload.profiles.values
            .filter { $0.client == client }
            .max(by: { $0.lastSeenAt < $1.lastSeenAt })?
            .accountKey
    }

    /// Fast (<0.05ms) lookup of distinct known accounts for an `AgentID` (deduping shared IDE/CLI emails like Antigravity).
    public func accounts(for agentID: AgentID) -> [TokenSpendAccountProfile] {
        let clients = Set(Self.spendClients(for: agentID))
        guard !clients.isEmpty else { return [] }
        lock.lock()
        let matching = payload.profiles.values.filter { clients.contains($0.client) }
        lock.unlock()

        var byIdentity: [String: TokenSpendAccountProfile] = [:]
        for prof in matching {
            let idKey = prof.displayLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !idKey.isEmpty else { continue }
            if let existing = byIdentity[idKey] {
                let preferNew = (prof.isActive && !existing.isActive)
                    || (prof.isActive == existing.isActive && prof.client == .antigravityIDE && existing.client == .antigravityCLI)
                    || (prof.isActive == existing.isActive && prof.lastSeenAt > existing.lastSeenAt)
                if preferNew {
                    byIdentity[idKey] = prof
                }
            } else {
                byIdentity[idKey] = prof
            }
        }
        return byIdentity.values.sorted { lhs, rhs in
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            if lhs.lastSeenAt != rhs.lastSeenAt { return lhs.lastSeenAt > rhs.lastSeenAt }
            return lhs.displayLabel < rhs.displayLabel
        }
    }

    public func resolveAlias(client: TokenSpendClient, rawID: String) -> String? {
        let aliasKey = "\(client.rawValue):\(rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())"
        lock.lock()
        defer { lock.unlock() }
        return payload.aliases[aliasKey]
    }

    public func allProfiles() -> [String: TokenSpendAccountProfile] {
        lock.lock()
        defer { lock.unlock() }
        return payload.profiles
    }

    public func allAliases() -> [String: String] {
        lock.lock()
        defer { lock.unlock() }
        return payload.aliases
    }

    // MARK: - Ultra-Fast POSIX stat Auth Fingerprinting (<0.05ms, Zero File Content Reads)

    /// Computes per-`AgentID` 64-bit FNV-1a fingerprints over local auth/account files so account switches
    /// are detected within milliseconds on UI wake or 2s heartbeat without reading or parsing files.
    public static func perAgentAuthFingerprints(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [AgentID: UInt64] {
        let codexHome: URL = {
            if let custom = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return URL(fileURLWithPath: custom)
            }
            return home.appendingPathComponent(".codex", isDirectory: true)
        }()
        let geminiRoot: URL = {
            if let custom = environment["GEMINI_CLI_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return URL(fileURLWithPath: custom)
            }
            return home.appendingPathComponent(".gemini", isDirectory: true)
        }()
        let cockpit = home.appendingPathComponent(".antigravity_cockpit", isDirectory: true)

        func hashFiles(_ items: [(URL, Bool)]) -> UInt64 {
            var h: UInt64 = 0xcbf29ce484222325
            @inline(__always) func mix(_ v: UInt64) {
                var x = v
                for _ in 0..<8 {
                    h ^= (x & 0xFF)
                    h = h &* 0x100000001b3
                    x >>= 8
                }
            }
            for (url, includeWAL) in items {
                var st = stat()
                if stat(url.path, &st) == 0 {
                    mix(UInt64(bitPattern: Int64(st.st_dev)))
                    mix(st.st_ino)
                    mix(UInt64(max(0, st.st_size)))
                    mix(UInt64(bitPattern: Int64(st.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(st.st_mtimespec.tv_nsec)))
                } else {
                    mix(0xDEADBEEF)
                }
                if includeWAL {
                    var wst = stat()
                    if stat(url.path + "-wal", &wst) == 0 {
                        mix(UInt64(bitPattern: Int64(wst.st_dev)))
                        mix(wst.st_ino)
                        mix(UInt64(max(0, wst.st_size)))
                        mix(UInt64(bitPattern: Int64(wst.st_mtimespec.tv_sec) &* 1_000_000_000 &+ Int64(wst.st_mtimespec.tv_nsec)))
                    }
                }
            }
            return h
        }

        let accountStore = cockpit.appendingPathComponent("account_store.sqlite")
        var out: [AgentID: UInt64] = [:]
        out[.codex] = hashFiles([
            (codexHome.appendingPathComponent("auth.json"), false),
            (codexHome.appendingPathComponent("auth.json.bak"), false),
            (codexHome.appendingPathComponent(".cockpit_codex_auth.json"), false),
            (codexHome.appendingPathComponent(".cockpit_codex_auth.json.bak"), false),
            (home.appendingPathComponent("Library/Application Support/CodexBar/codex-account-snapshots.json"), false),
            (cockpit.appendingPathComponent("codex_accounts.sqlite"), true),
            (accountStore, true),
        ])
        out[.antigravity] = hashFiles([
            (cockpit.appendingPathComponent("antigravity_runtime_current_accounts.json"), false),
            (cockpit.appendingPathComponent("antigravity_accounts.sqlite"), true),
            (accountStore, true),
        ])
        out[.claude] = hashFiles([
            (home.appendingPathComponent(".claude.json"), false),
            (cockpit.appendingPathComponent("claude_accounts.sqlite"), true),
            (accountStore, true),
        ])
        out[.geminicli] = hashFiles([
            (geminiRoot.appendingPathComponent("google_accounts.json"), false),
        ])
        let grokCursorHash = hashFiles([
            (home.appendingPathComponent(".grok/auth.json"), false),
            (cockpit.appendingPathComponent("cursor_accounts.sqlite"), true),
        ])
        out[.grokcli] = grokCursorHash
        out[.cursor] = grokCursorHash
        out[.workbuddy] = hashFiles([
            (cockpit.appendingPathComponent("workbuddy_accounts.sqlite"), true),
            (cockpit.appendingPathComponent("codebuddy_accounts.sqlite"), true),
            (cockpit.appendingPathComponent("codebuddy_cn_accounts.sqlite"), true),
        ])
        return out
    }

    public static func combinedAuthFingerprint(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> UInt64 {
        let map = perAgentAuthFingerprints(home: home, environment: environment)
        var h: UInt64 = 0xcbf29ce484222325
        for id in AgentID.allCases {
            if let v = map[id] {
                h ^= v
                h = h &* 0x100000001b3
            }
        }
        return h
    }

    // MARK: - Local Client Account Discovery (Read-Only, Zero Secrets Exported)

    /// Snapshot of discovered local accounts for one scan pass.
    public struct DiscoveredAccounts: Sendable {
        public var profiles: [String: TokenSpendAccountProfile]
        public var aliases: [String: String]
        public var activeByClient: [TokenSpendClient: String]

        public init(
            profiles: [String: TokenSpendAccountProfile] = [:],
            aliases: [String: String] = [:],
            activeByClient: [TokenSpendClient: String] = [:]
        ) {
            self.profiles = profiles
            self.aliases = aliases
            self.activeByClient = activeByClient
        }
    }

    /// Discovers current & historical accounts from local client stores under `home` and merges with persisted registry.
    /// Safe for isolated tests: when `registry == nil`, does not mutate `TokenSpendAccountRegistry.shared`.
    public static func discoverLocalAccounts(
        home: URL,
        environment: [String: String] = [:],
        registry: TokenSpendAccountRegistry? = TokenSpendAccountRegistry.shared
    ) -> DiscoveredAccounts {
        let stdHomePath = home.standardizedFileURL.path
        let isRealHome = stdHomePath == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let currentAuthFP = combinedAuthFingerprint(home: home, environment: environment)
        let currentProfRev = isRealHome ? CodexProfileActivityStore.shared.revision : 0

        if let registry {
            registry.lock.lock()
            if let hit = registry.cachedDiscovery,
               hit.homePath == stdHomePath,
               hit.authFP == currentAuthFP,
               hit.profileRev == currentProfRev {
                let val = hit.value
                registry.lock.unlock()
                return val
            }
            registry.lock.unlock()
            registry.beginBatch()
        }
        defer {
            registry?.endBatchAndPersistIfNeeded()
        }

        var result = DiscoveredAccounts()
        if let registry {
            result.profiles = registry.allProfiles()
            result.aliases = registry.allAliases()
            for client in TokenSpendClient.allCases {
                if let active = registry.activeAccountKey(for: client) {
                    result.activeByClient[client] = active
                }
            }
        }

        var authoritativeActiveByClient: [TokenSpendClient: Set<String>] = [:]

        func register(
            client: TokenSpendClient,
            identifier: String,
            label: String? = nil,
            planTier: String? = nil,
            aliasRawIDs: [String] = [],
            isActive: Bool = false,
            exclusiveActive: Bool = true,
            firstSeenAt: Date? = nil,
            lastSeenAt: Date = Date()
        ) {
            let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let normalizedPlan = normalizePlanTier(planTier)
            let earliest = firstSeenAt.map { min($0, lastSeenAt) } ?? lastSeenAt
            let key: String
            if let registry {
                key = registry.upsertProfile(
                    client: client,
                    identifier: trimmed,
                    displayLabel: label,
                    planTier: normalizedPlan,
                    aliasRawIDs: aliasRawIDs,
                    markActive: isActive,
                    exclusiveActiveForClient: exclusiveActive,
                    firstSeenAt: earliest,
                    observedAt: lastSeenAt
                )
            } else {
                key = canonicalAccountKey(client: client, identifier: trimmed)
            }
            let disp = (label?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? trimmed
            if var existing = result.profiles[key] {
                if disp != existing.displayLabel && (!disp.hasPrefix("acct_") || existing.displayLabel.hasPrefix("acct_")) {
                    existing.displayLabel = disp
                }
                if let mergedPlan = mergePlanTier(existing: existing.planTier, incoming: normalizedPlan) {
                    existing.planTier = mergedPlan
                }
                if earliest < existing.firstSeenAt { existing.firstSeenAt = earliest }
                if lastSeenAt > existing.lastSeenAt { existing.lastSeenAt = lastSeenAt }
                if isActive { existing.isActive = true }
                result.profiles[key] = existing
            } else {
                result.profiles[key] = TokenSpendAccountProfile(
                    accountKey: key,
                    client: client,
                    displayLabel: disp,
                    planTier: normalizedPlan,
                    firstSeenAt: earliest,
                    lastSeenAt: lastSeenAt,
                    isActive: isActive
                )
            }
            for raw in aliasRawIDs {
                let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                if !cleaned.isEmpty {
                    result.aliases["\(client.rawValue):\(cleaned.lowercased())"] = key
                }
            }
            if isActive {
                if exclusiveActive {
                    authoritativeActiveByClient[client] = [key]
                } else {
                    authoritativeActiveByClient[client, default: []].insert(key)
                }
                result.activeByClient[client] = key
            } else if client != .codex, result.activeByClient[client] == nil {
                result.activeByClient[client] = key
            }
        }

        let codexHome: URL = {
            if let custom = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return URL(fileURLWithPath: custom)
            }
            return home.appendingPathComponent(".codex", isDirectory: true)
        }()
        let cockpitDir = home.appendingPathComponent(".antigravity_cockpit", isDirectory: true)

        // 1. Multi-platform Cockpit `account_store.sqlite` (`account_records` + `account_platform_state`)
        //    Discovers ALL saved/switched Codex (ChatGPT), Claude, Antigravity, Cursor/Grok, WorkBuddy accounts + UUID aliases!
        let accountStoreDB = cockpitDir.appendingPathComponent("account_store.sqlite")
        if let db = openReadOnlySQLite(accountStoreDB) {
            defer { sqlite3_close(db) }
            var currentByPlatform: [String: String] = [:]
            var stateStmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT platform, current_account_id FROM account_platform_state", -1, &stateStmt, nil) == SQLITE_OK,
               let ss = stateStmt {
                defer { sqlite3_finalize(ss) }
                while sqlite3_step(ss) == SQLITE_ROW {
                    if let plat = sqlite3_column_text(ss, 0).map({ String(cString: $0).lowercased() }),
                       let cur = sqlite3_column_text(ss, 1).map({ String(cString: $0) }),
                       !cur.isEmpty {
                        currentByPlatform[plat] = cur
                    }
                }
            }

            var recStmt: OpaquePointer?
            if sqlite3_prepare_v2(
                db,
                "SELECT platform, id, account_json, email, display_name, plan_type, created_at, last_used FROM account_records",
                -1,
                &recStmt,
                nil
            ) == SQLITE_OK, let rs = recStmt {
                defer { sqlite3_finalize(rs) }
                while sqlite3_step(rs) == SQLITE_ROW {
                    let platform = sqlite3_column_text(rs, 0).map { String(cString: $0).lowercased() } ?? ""
                    let rowID = sqlite3_column_text(rs, 1).map { String(cString: $0) }
                    let rawJSON = sqlite3_column_text(rs, 2).map { String(cString: $0) }
                    let colEmail = sqlite3_column_text(rs, 3).map { String(cString: $0) }
                    let dispName = sqlite3_column_text(rs, 4).map { String(cString: $0) }
                    let colPlan = sqlite3_column_text(rs, 5).map { String(cString: $0) }
                    let createdAt = normalizeEpoch(sqlite3_column_double(rs, 6))
                    let lastUsed = normalizeEpoch(sqlite3_column_double(rs, 7)) ?? createdAt ?? Date()

                    let clients = clientsForCockpitPlatform(platform)
                    guard !clients.isEmpty else { continue }

                    let extracted = extractNonSecretAccountMetadata(fromJSON: rawJSON)
                    let email = nonEmpty(colEmail) ?? extracted.email
                    let primaryID = email ?? extracted.primaryAccountID ?? nonEmpty(rowID)
                    guard let ident = primaryID else { continue }
                    let label = email ?? nonEmpty(dispName) ?? shortCodexLabel(ident)
                    let plan = nonEmpty(colPlan) ?? extracted.planTier
                    var aliases = extracted.aliases
                    if let rowID, !rowID.isEmpty { aliases.append(rowID) }
                    let isCurrentInStore = (rowID != nil && currentByPlatform[platform] == rowID)

                    for client in clients {
                        register(
                            client: client,
                            identifier: ident,
                            label: label,
                            planTier: plan,
                            aliasRawIDs: aliases,
                            isActive: client != .codex && isCurrentInStore,
                            exclusiveActive: false,
                            firstSeenAt: createdAt,
                            lastSeenAt: lastUsed
                        )
                    }
                }
            }
        }

        // 2. Per-tool Cockpit `*_accounts.sqlite` summary databases (Antigravity, Codex, Claude, Cursor, WorkBuddy, CodeBuddy)
        var activeAntigravityEmails: Set<String> = []
        if let rtData = try? Data(contentsOf: cockpitDir.appendingPathComponent("antigravity_runtime_current_accounts.json")),
           let rtObj = (try? JSONSerialization.jsonObject(with: rtData)) as? [String: Any] {
            extractEmails(from: rtObj, into: &activeAntigravityEmails)
        }

        let summaryDBSpecs: [(filename: String, clients: [TokenSpendClient], activeEmails: Set<String>)] = [
            ("antigravity_accounts.sqlite", [.antigravityIDE, .antigravityCLI], activeAntigravityEmails),
            ("codex_accounts.sqlite", [.codex], []),
            ("claude_accounts.sqlite", [.claudeCode], []),
            ("cursor_accounts.sqlite", [.grok], []),
            ("workbuddy_accounts.sqlite", [.workBuddy], []),
            ("codebuddy_accounts.sqlite", [.workBuddy], []),
            ("codebuddy_cn_accounts.sqlite", [.workBuddy], []),
        ]

        for spec in summaryDBSpecs {
            let dbURL = cockpitDir.appendingPathComponent(spec.filename)
            guard let db = openReadOnlySQLite(dbURL) else { continue }
            defer { sqlite3_close(db) }

            let cols = sqliteTableColumns(db, table: "summaries")
            guard cols.contains("account_id"), cols.contains("email") else { continue }
            let selectCols = [
                "account_id",
                "email",
                cols.contains("name") ? "name" : "NULL",
                cols.contains("plan_type") ? "plan_type" : "NULL",
                cols.contains("created_at") ? "created_at" : "0",
                cols.contains("last_used") ? "last_used" : "0",
                cols.contains("provider_user_id") ? "provider_user_id" : "NULL",
                cols.contains("payload") ? "payload" : "NULL",
            ].joined(separator: ", ")

            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT \(selectCols) FROM summaries", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                defer { sqlite3_finalize(s) }
                while sqlite3_step(s) == SQLITE_ROW {
                    let aid = sqlite3_column_text(s, 0).map { String(cString: $0) }
                    let colEmail = sqlite3_column_text(s, 1).map { String(cString: $0) }
                    let name = sqlite3_column_text(s, 2).map { String(cString: $0) }
                    let colPlan = sqlite3_column_text(s, 3).map { String(cString: $0) }
                    let createdAt = normalizeEpoch(sqlite3_column_double(s, 4))
                    let lastUsed = normalizeEpoch(sqlite3_column_double(s, 5)) ?? createdAt ?? Date()
                    let providerUID = sqlite3_column_text(s, 6).map { String(cString: $0) }
                    let payloadJSON = sqlite3_column_text(s, 7).map { String(cString: $0) }

                    let extracted = extractNonSecretAccountMetadata(fromJSON: payloadJSON)
                    let email = nonEmpty(colEmail) ?? extracted.email
                    guard let ident = email ?? extracted.primaryAccountID ?? nonEmpty(aid) else { continue }
                    let display = email ?? nonEmpty(name) ?? shortCodexLabel(ident)
                    let plan = nonEmpty(colPlan) ?? extracted.planTier
                    var aliases = extracted.aliases
                    if let aid, !aid.isEmpty { aliases.append(aid) }
                    if let providerUID, !providerUID.isEmpty { aliases.append(providerUID) }
                    let isAct = email.map { spec.activeEmails.contains($0.lowercased()) } ?? false

                    for client in spec.clients {
                        register(
                            client: client,
                            identifier: ident,
                            label: display,
                            planTier: plan,
                            aliasRawIDs: aliases,
                            isActive: isAct,
                            exclusiveActive: false,
                            firstSeenAt: createdAt,
                            lastSeenAt: lastUsed
                        )
                    }
                }
            }
        }

        // 3. Codex / ChatGPT switcher metadata (`.cockpit_codex_auth.json.bak` historical + `.cockpit_codex_auth.json` + live `auth.json`)
        for (metaFile, isCurrentHint) in [(".cockpit_codex_auth.json.bak", false), (".cockpit_codex_auth.json", false)] {
            let metaURL = codexHome.appendingPathComponent(metaFile)
            if let data = try? Data(contentsOf: metaURL),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                let email = nonEmpty(obj["email"] as? String) ?? nonEmpty(obj["credential_email"] as? String)
                let credAccID = nonEmpty(obj["credential_account_id"] as? String)
                let boxAccID = nonEmpty(obj["account_id"] as? String)
                let writtenAt = (obj["written_at"] as? Double).flatMap(normalizeEpoch) ?? Date()
                if let ident = email ?? credAccID ?? boxAccID {
                    var aliases: [String] = []
                    if let credAccID { aliases.append(credAccID) }
                    if let boxAccID { aliases.append(boxAccID) }
                    register(
                        client: .codex,
                        identifier: ident,
                        label: email ?? shortCodexLabel(ident),
                        aliasRawIDs: aliases,
                        isActive: isCurrentHint,
                        lastSeenAt: writtenAt
                    )
                }
            }
        }

        // 3b. Historical Codex backup (`~/.codex/auth.json.bak`) & local CodexBar snapshots (`managed-codex-homes` + `codex-account-snapshots.json`)
        var historicalAuthCandidates: [URL] = [codexHome.appendingPathComponent("auth.json.bak")]
        let managedHomesDir = home.appendingPathComponent("Library/Application Support/CodexBar/managed-codex-homes", isDirectory: true)
        if let dirs = try? FileManager.default.contentsOfDirectory(at: managedHomesDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for dir in dirs {
                historicalAuthCandidates.append(dir.appendingPathComponent("auth.json"))
            }
        }
        for candURL in historicalAuthCandidates {
            if let data = try? Data(contentsOf: candURL),
               let rawStr = String(data: data, encoding: .utf8) {
                let extracted = extractNonSecretAccountMetadata(fromJSON: rawStr)
                if let ident = extracted.email ?? extracted.primaryAccountID {
                    let mtime = (try? candURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                    register(
                        client: .codex,
                        identifier: ident,
                        label: extracted.email ?? shortCodexLabel(ident),
                        planTier: extracted.planTier,
                        aliasRawIDs: extracted.aliases,
                        isActive: false,
                        lastSeenAt: mtime
                    )
                }
            }
        }
        let codexBarSnapsURL = home.appendingPathComponent("Library/Application Support/CodexBar/codex-account-snapshots.json")
        if let snapData = try? Data(contentsOf: codexBarSnapsURL),
           let snapRoot = (try? JSONSerialization.jsonObject(with: snapData)) as? [String: Any],
           let records = snapRoot["records"] as? [[String: Any]] {
            let snapMtime = fileMtime(codexBarSnapsURL) ?? Date(timeIntervalSince1970: 1_767_225_600)
            for rec in records {
                let identObj = rec["accountIdentity"] as? [String: Any]
                let snapObj = rec["snapshot"] as? [String: Any]
                let email = nonEmpty(identObj?["normalizedEmail"] as? String) ?? nonEmpty(snapObj?["accountEmail"] as? String)
                let wsAccID = nonEmpty(identObj?["workspaceAccountID"] as? String)
                let loginMethod = nonEmpty(snapObj?["loginMethod"] as? String)
                if let ident = email ?? wsAccID {
                    var aliases: [String] = []
                    if let wsAccID { aliases.append(wsAccID) }
                    register(
                        client: .codex,
                        identifier: ident,
                        label: email ?? shortCodexLabel(ident),
                        planTier: loginMethod,
                        aliasRawIDs: aliases,
                        isActive: false,
                        lastSeenAt: snapMtime
                    )
                }
            }
        }

        // Authoritative live Codex / ChatGPT (`~/.codex/auth.json`)
        // Missing, unreadable and incomplete auth files are all signed-out states
        // for attribution. Preserve profiles and pinned history, never a stale active flag.
        authoritativeActiveByClient[.codex] = []
        let codexAuthURL = codexHome.appendingPathComponent("auth.json")
        if let authData = try? Data(contentsOf: codexAuthURL),
           let authJSON = (try? JSONSerialization.jsonObject(with: authData)) as? [String: Any] {
            let tokens = authJSON["tokens"] as? [String: Any]
            let accountID = nonEmpty(tokens?["account_id"] as? String) ?? nonEmpty(authJSON["account_id"] as? String)
            let identity = codexClaims(id: (tokens?["id_token"] as? String).flatMap(decodeJWTPayload),
                                       access: (tokens?["access_token"] as? String).flatMap(decodeJWTPayload))
            let jwtEmail = identity?.email
            let claimAccID = identity?.accountID ?? accountID
            let claimUserID = identity?.userID
            let plan = normalizePlanTier(identity?.plan)

            // Fallback email from `.cockpit_codex_auth.json` if `auth.json` lacks email claim for the same `account_id`
            var fallbackEmail: String? = nil
            if jwtEmail == nil,
               let metaData = try? Data(contentsOf: codexHome.appendingPathComponent(".cockpit_codex_auth.json")),
               let metaObj = (try? JSONSerialization.jsonObject(with: metaData)) as? [String: Any] {
                let metaCredID = nonEmpty(metaObj["credential_account_id"] as? String)
                if let claimAccID, let metaCredID,
                   metaCredID.lowercased() == claimAccID.lowercased(),
                   accountID == nil || accountID?.lowercased() == claimAccID.lowercased() {
                    fallbackEmail = nonEmpty(metaObj["email"] as? String) ?? nonEmpty(metaObj["credential_email"] as? String)
                }
            }
            let email = jwtEmail ?? fallbackEmail

            if identity != nil, let primaryID = email ?? claimAccID {
                var aliases: [String] = []
                if let claimAccID { aliases.append(claimAccID) }
                if let claimUserID { aliases.append(claimUserID) }
                let authMtime = (try? codexAuthURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? Date()
                register(
                    client: .codex,
                    identifier: primaryID,
                    label: email ?? shortCodexLabel(primaryID),
                    planTier: plan,
                    aliasRawIDs: aliases,
                    isActive: true,
                    exclusiveActive: true,
                    lastSeenAt: authMtime
                )
            }
        }

        // 4. Authoritative live Claude Code (`~/.claude.json` -> `oauthAccount.emailAddress`)
        let claudeConfigURL = home.appendingPathComponent(".claude.json")
        if let claudeData = try? Data(contentsOf: claudeConfigURL),
           let obj = (try? JSONSerialization.jsonObject(with: claudeData)) as? [String: Any],
           let oauth = obj["oauthAccount"] as? [String: Any],
           let email = nonEmpty(oauth["emailAddress"] as? String) {
            let org = nonEmpty(oauth["organizationName"] as? String)
            var aliases: [String] = []
            if let uuid = nonEmpty(oauth["accountUuid"] as? String) { aliases.append(uuid) }
            let mtime = fileMtime(claudeConfigURL) ?? Date()
            register(client: .claudeCode, identifier: email, label: email, planTier: org, aliasRawIDs: aliases, isActive: true, exclusiveActive: true, lastSeenAt: mtime)
        }

        // 5. Authoritative live Gemini CLI (`~/.gemini/google_accounts.json` -> `active` + `old` historical list!)
        let geminiRoot: URL = {
            if let custom = environment["GEMINI_CLI_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return URL(fileURLWithPath: custom)
            }
            return home.appendingPathComponent(".gemini", isDirectory: true)
        }()
        let geminiAccountsURL = geminiRoot.appendingPathComponent("google_accounts.json")
        if let gaData = try? Data(contentsOf: geminiAccountsURL),
           let obj = (try? JSONSerialization.jsonObject(with: gaData)) as? [String: Any] {
            let mtime = fileMtime(geminiAccountsURL) ?? Date()
            if let oldList = obj["old"] as? [String] {
                for oldEmail in oldList {
                    if let cleaned = nonEmpty(oldEmail) {
                        register(client: .geminiCLI, identifier: cleaned, label: cleaned, isActive: false, lastSeenAt: mtime)
                    }
                }
            }
            if let active = nonEmpty(obj["active"] as? String) {
                register(client: .geminiCLI, identifier: active, label: active, isActive: true, exclusiveActive: true, lastSeenAt: mtime)
            }
        }

        // 6. Authoritative live Grok CLI / Build (`~/.grok/auth.json` -> non-secret email / handle)
        let grokAuthURL = home.appendingPathComponent(".grok/auth.json")
        if let grokData = try? Data(contentsOf: grokAuthURL),
           let obj = (try? JSONSerialization.jsonObject(with: grokData)) as? [String: Any] {
            let mtime = fileMtime(grokAuthURL) ?? Date()
            var emails: Set<String> = []
            extractEmails(from: obj, into: &emails)
            if let email = emails.sorted().first {
                register(client: .grok, identifier: email, label: email, isActive: true, exclusiveActive: true, lastSeenAt: mtime)
            } else if let handle = nonEmpty(obj["handle"] as? String) ?? nonEmpty(obj["username"] as? String) {
                register(client: .grok, identifier: handle, label: handle, isActive: true, exclusiveActive: true, lastSeenAt: mtime)
            }
        }

        // 7. Enforce clean active-account flags across `result.profiles`, `result.activeByClient`, and persistent `registry`
        for (client, activeSet) in authoritativeActiveByClient {
            for (k, var prof) in result.profiles where prof.client == client {
                let shouldBeActive = activeSet.contains(k)
                if prof.isActive != shouldBeActive {
                    prof.isActive = shouldBeActive
                    result.profiles[k] = prof
                }
            }
            if let bestActive = activeSet
                .compactMap({ result.profiles[$0] })
                .max(by: { $0.lastSeenAt < $1.lastSeenAt }) {
                result.activeByClient[client] = bestActive.accountKey
            } else {
                result.activeByClient[client] = nil
            }
            registry?.setActiveAccountKeys(activeSet, for: client)
        }

        // 8. Enrich Codex accounts with official `@username` handle from `CodexProfileActivityStore` when available
        if isRealHome {
            let activities = CodexProfileActivityStore.shared.allActivities()
            for (k, var prof) in result.profiles where prof.client == .codex {
                if let username = nonEmpty(activities[k]?.username) {
                    let handleTag = "@\(username)"
                    let basePlan = prof.planTier.flatMap { raw -> String? in
                        let cleaned = raw
                            .components(separatedBy: " · @").first?
                            .trimmingCharacters(in: .whitespacesAndNewlines) ?? raw
                        if cleaned.isEmpty || cleaned.lowercased() == "free" || cleaned.hasPrefix("@") {
                            return nil
                        }
                        return cleaned
                    }
                    prof.planTier = basePlan.map { "\($0) · \(handleTag)" } ?? handleTag
                    result.profiles[k] = prof
                }
            }
        }

        if let registry {
            registry.lock.lock()
            registry.cachedDiscovery = (stdHomePath, currentAuthFP, currentProfRev, result)
            registry.lock.unlock()
        }

        return result
    }

    public static func shortCodexLabel(_ rawID: String) -> String {
        let t = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.contains("@") { return t }
        if t.count > 10 { return "Codex · \(t.prefix(8))" }
        return "Codex · \(t)"
    }

    // MARK: - Helpers

    private static func fileMtime(_ url: URL) -> Date? {
        var st = stat()
        guard stat(url.path, &st) == 0 else { return nil }
        return Date(timeIntervalSince1970: Double(st.st_mtimespec.tv_sec) + Double(st.st_mtimespec.tv_nsec) / 1_000_000_000.0)
    }

    private static func nonEmpty(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func normalizePlanTier(_ raw: String?) -> String? {
        guard let trimmed = nonEmpty(raw) else { return nil }
        switch trimmed.lowercased() {
        case "free": return "Free"
        case "plus": return "Plus"
        case "pro", "pro20x", "pro_20x", "pro-20x": return "Pro"
        case "prolite", "pro_lite", "pro-lite", "pro5x", "pro_5x", "pro-5x": return "Pro Lite"
        case "max": return "Max"
        case "team", "business", "self_serve_business_usage_based": return "Team"
        case "enterprise": return "Enterprise"
        case "edu": return "Edu"
        default: return trimmed
        }
    }

    /// Never downgrades an already-observed paid plan tier (e.g. `Pro Lite`, `Plus`, `Max`) to `"Free"` in the historical spend ledger.
    private static func mergePlanTier(existing: String?, incoming: String?) -> String? {
        guard let inc = nonEmpty(incoming) else { return existing }
        guard let cur = nonEmpty(existing) else { return inc }
        let incIsFree = inc.lowercased() == "free"
        let curIsFree = cur.lowercased() == "free"
        if incIsFree && !curIsFree {
            return cur
        }
        return inc
    }

    /// Normalizes Unix epoch timestamps stored in either seconds or milliseconds.
    private static func normalizeEpoch(_ raw: Double) -> Date? {
        guard raw > 0 else { return nil }
        let sec = raw > 10_000_000_000 ? (raw / 1000.0) : raw
        guard sec > 946_684_800 && sec < 4_102_444_800 else { return nil }
        return Date(timeIntervalSince1970: sec)
    }

    private static func clientsForCockpitPlatform(_ platform: String) -> [TokenSpendClient] {
        switch platform {
        case "codex", "openai", "chatgpt": return [.codex]
        case "claude", "anthropic": return [.claudeCode]
        case "antigravity": return [.antigravityIDE, .antigravityCLI]
        case "cursor", "grok": return [.grok]
        case "workbuddy", "codebuddy", "codebuddy_cn": return [.workBuddy]
        case "gemini": return [.geminiCLI]
        default: return []
        }
    }

    private static func openReadOnlySQLite(_ url: URL) -> OpaquePointer? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return nil }
        var handle: OpaquePointer?
        let hasSidecar = fm.fileExists(atPath: url.path + "-wal") || fm.fileExists(atPath: url.path + "-shm")
        let openRC: Int32
        if !hasSidecar {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "?#")
            let encoded = url.path.addingPercentEncoding(withAllowedCharacters: allowed) ?? url.path
            openRC = sqlite3_open_v2(
                "file:\(encoded)?mode=ro&immutable=1",
                &handle,
                SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX,
                nil
            )
        } else {
            openRC = sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        }
        guard openRC == SQLITE_OK, let db = handle else {
            sqlite3_close(handle)
            return nil
        }
        sqlite3_busy_timeout(db, 150)
        return db
    }

    private static func sqliteTableColumns(_ db: OpaquePointer, table: String) -> Set<String> {
        var cols: Set<String> = []
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
            defer { sqlite3_finalize(s) }
            while sqlite3_step(s) == SQLITE_ROW {
                if let name = sqlite3_column_text(s, 1).map({ String(cString: $0) }) {
                    cols.insert(name)
                }
            }
        }
        return cols
    }

    /// Extracts ONLY non-secret identifiers (`email`, `account_id`, `user_id`, `account_uuid`, `plan_type`) from a stored JSON blob.
    /// Raw tokens are never copied or persisted.
    private static func extractNonSecretAccountMetadata(
        fromJSON rawJSON: String?
    ) -> (email: String?, primaryAccountID: String?, planTier: String?, aliases: [String]) {
        guard let rawJSON,
              let data = rawJSON.data(using: .utf8),
              let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return (nil, nil, nil, [])
        }
        var aliases: [String] = []
        let directAccID = nonEmpty(obj["account_id"] as? String)
            ?? nonEmpty(obj["account_uuid"] as? String)
            ?? nonEmpty(obj["credential_account_id"] as? String)
        let directUserID = nonEmpty(obj["user_id"] as? String)
        let rowID = nonEmpty(obj["id"] as? String)
        if let directAccID { aliases.append(directAccID) }
        if let directUserID { aliases.append(directUserID) }
        if let rowID { aliases.append(rowID) }

        var jwtEmail: String? = nil
        var jwtPlan: String? = nil
        if let tokens = obj["tokens"] as? [String: Any],
           let jwt = (tokens["id_token"] as? String) ?? (tokens["access_token"] as? String),
           let claims = decodeJWTPayload(jwt) {
            jwtEmail = nonEmpty(claims["email"] as? String)
                ?? nonEmpty((claims["https://api.openai.com/profile"] as? [String: Any])?["email"] as? String)
            if let authClaim = claims["https://api.openai.com/auth"] as? [String: Any] {
                if let caid = nonEmpty(authClaim["chatgpt_account_id"] as? String) { aliases.append(caid) }
                if let cuid = nonEmpty(authClaim["chatgpt_user_id"] as? String) { aliases.append(cuid) }
                jwtPlan = nonEmpty(authClaim["chatgpt_plan_type"] as? String)
            }
        }

        let email = nonEmpty(obj["email"] as? String)
            ?? nonEmpty(obj["credential_email"] as? String)
            ?? jwtEmail
        let plan = nonEmpty(obj["plan_type"] as? String) ?? jwtPlan
        return (email, directAccID ?? directUserID, plan, aliases)
    }

    /// A partial token refresh must never pair one account's email with
    /// another account's usage. Only combine mutually consistent claims.
    static func codexClaims(id: [String: Any]?, access: [String: Any]?)
        -> (email: String?, accountID: String?, userID: String?, plan: String?)? {
        let claims = [id, access].compactMap { $0 }
        let emails = claims.compactMap {
            nonEmpty($0["email"] as? String) ??
                nonEmpty(($0["https://api.openai.com/profile"] as? [String: Any])?["email"] as? String)
        }
        let auth = claims.compactMap { $0["https://api.openai.com/auth"] as? [String: Any] }
        let ids = auth.compactMap { nonEmpty($0["chatgpt_account_id"] as? String) }
        let users = auth.compactMap { nonEmpty($0["chatgpt_user_id"] as? String) }
        for values in [emails, ids, users] where Set(values.map { $0.lowercased() }).count > 1 { return nil }
        return (emails.first, ids.first, users.first, auth.compactMap { nonEmpty($0["chatgpt_plan_type"] as? String) }.first)
    }

    private static func decodeJWTPayload(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var b64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let data = Data(base64Encoded: b64) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func extractEmails(from value: Any, into out: inout Set<String>, depth: Int = 0) {
        guard depth < 6 else { return }
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if trimmed.contains("@"), trimmed.contains("."), !trimmed.contains(" "), trimmed.count <= 120 {
                // Reject documentation/placeholder example domains (e.g. a@example.com)
                let placeholderSuffixes = ["@example.com", "@example.org", "@example.net", "@example.invalid", "@test.com", "@localhost"]
                if !placeholderSuffixes.contains(where: { trimmed.hasSuffix($0) }) {
                    out.insert(trimmed)
                }
            }
        } else if let dict = value as? [String: Any] {
            for (_, v) in dict { extractEmails(from: v, into: &out, depth: depth + 1) }
        } else if let arr = value as? [Any] {
            for v in arr { extractEmails(from: v, into: &out, depth: depth + 1) }
        }
    }

    private func persistLatest() {
        guard let fileURL else { return }
        // Mutators can reach this point out of order. Take the latest state only
        // after acquiring the writer slot; never hold the state lock during I/O.
        persistenceLock.lock()
        defer { persistenceLock.unlock() }
        let snapshot = lock.withLock { payload }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        TokenSpendDisk.write(data, to: fileURL)
    }
}
