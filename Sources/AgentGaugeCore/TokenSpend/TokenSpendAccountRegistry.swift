import Foundation
import SQLite3

// MARK: - Persistent Multi-Account Registry (Remembers Every Observed Account Across Switches)

/// Thread-safe, disk-backed directory of all accounts ever observed on this Mac across local AI clients.
///
/// Design invariants:
/// - Never stores secrets, tokens, cookies, or refresh tokens — only canonical `accountKey`, display label,
///   optional `planTier`, and `firstSeenAt`/`lastSeenAt` timestamps.
/// - Persisted atomically with `0600` POSIX permissions at `~/Library/Application Support/AgentGauge/token-spend-accounts-v1.json`.
/// - When a user switches accounts in Antigravity, Codex, Claude Code, Grok, Gemini, or WorkBuddy, previous
///   accounts remain remembered and classified rather than overwritten.
public final class TokenSpendAccountRegistry: @unchecked Sendable {
    public static let shared = TokenSpendAccountRegistry()

    private struct DiskPayload: Codable {
        var schemaVersion: Int = 1
        var profiles: [String: TokenSpendAccountProfile] = [:]
        /// Maps client-scoped raw IDs (e.g. Codex `creator_account_id` UUID) to canonical `accountKey` or display label.
        var aliases: [String: String] = [:]
    }

    private let lock = NSLock()
    private let fileURL: URL?
    private var payload: DiskPayload

    public static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AgentGauge/token-spend-accounts-v1.json")
    }

    public init(fileURL: URL? = TokenSpendAccountRegistry.defaultFileURL()) {
        self.fileURL = fileURL
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(DiskPayload.self, from: data) {
            self.payload = decoded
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

    /// Records a live account observed from `AgentGaugeStore` quota probes so every signed-in account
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
                planTier: planTier,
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
        markActive: Bool = false,
        observedAt: Date = Date()
    ) -> String {
        let trimmedID = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedID.isEmpty else { return Self.defaultAccountKey(for: client) }

        let key = Self.canonicalAccountKey(client: client, identifier: trimmedID)
        let label = (displayLabel?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? trimmedID

        var shouldSave = false
        lock.lock()
        if markActive {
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
            if let plan = planTier?.trimmingCharacters(in: .whitespacesAndNewlines), !plan.isEmpty, existing.planTier != plan {
                existing.planTier = plan
                changed = true
            }
            if observedAt < existing.firstSeenAt {
                existing.firstSeenAt = observedAt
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
                planTier: planTier?.trimmingCharacters(in: .whitespacesAndNewlines),
                firstSeenAt: observedAt,
                lastSeenAt: observedAt,
                isActive: markActive
            )
            shouldSave = true
        }
        if let raw = aliasRawID?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let aliasKey = "\(client.rawValue):\(raw.lowercased())"
            if payload.aliases[aliasKey] != key {
                payload.aliases[aliasKey] = key
                shouldSave = true
            }
        }
        let snapshot = shouldSave ? payload : nil
        lock.unlock()

        if let snapshot {
            persist(snapshot)
        }
        return key
    }

    public func activeAccountKey(for client: TokenSpendClient) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if let active = payload.profiles.values
            .filter({ $0.client == client && $0.isActive })
            .max(by: { $0.lastSeenAt < $1.lastSeenAt }) {
            return active.accountKey
        }
        return payload.profiles.values
            .filter { $0.client == client }
            .max(by: { $0.lastSeenAt < $1.lastSeenAt })?
            .accountKey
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
    /// Safe for isolated tests: when `persistToRegistry == false`, does not mutate `TokenSpendAccountRegistry.shared`.
    public static func discoverLocalAccounts(
        home: URL,
        environment: [String: String] = [:],
        registry: TokenSpendAccountRegistry? = TokenSpendAccountRegistry.shared
    ) -> DiscoveredAccounts {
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

        func register(
            client: TokenSpendClient,
            identifier: String,
            label: String? = nil,
            planTier: String? = nil,
            aliasRawID: String? = nil,
            isActive: Bool = false,
            lastSeenAt: Date = Date()
        ) {
            let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let key: String
            if let registry {
                key = registry.upsertProfile(
                    client: client,
                    identifier: trimmed,
                    displayLabel: label,
                    planTier: planTier,
                    aliasRawID: aliasRawID,
                    markActive: isActive,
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
                if let plan = planTier, !plan.isEmpty { existing.planTier = plan }
                if lastSeenAt > existing.lastSeenAt { existing.lastSeenAt = lastSeenAt }
                if isActive { existing.isActive = true }
                result.profiles[key] = existing
            } else {
                result.profiles[key] = TokenSpendAccountProfile(
                    accountKey: key,
                    client: client,
                    displayLabel: disp,
                    planTier: planTier,
                    firstSeenAt: lastSeenAt,
                    lastSeenAt: lastSeenAt,
                    isActive: isActive
                )
            }
            if let aliasRawID, !aliasRawID.isEmpty {
                result.aliases["\(client.rawValue):\(aliasRawID.lowercased())"] = key
            }
            if isActive || result.activeByClient[client] == nil {
                result.activeByClient[client] = key
            }
        }

        // 1. Codex (`~/.codex/auth.json` JWT claims -> email + chatgpt_account_id + chatgpt_user_id)
        let codexHome: URL = {
            if let custom = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return URL(fileURLWithPath: custom)
            }
            return home.appendingPathComponent(".codex", isDirectory: true)
        }()
        if let authData = try? Data(contentsOf: codexHome.appendingPathComponent("auth.json")),
           let authJSON = (try? JSONSerialization.jsonObject(with: authData)) as? [String: Any] {
            let tokens = authJSON["tokens"] as? [String: Any]
            let accountID = (tokens?["account_id"] as? String) ?? (authJSON["account_id"] as? String)
            let idToken = (tokens?["id_token"] as? String) ?? (tokens?["access_token"] as? String)
            let claims = idToken.flatMap(decodeJWTPayload)
            let email = (claims?["email"] as? String)
                ?? ((claims?["https://api.openai.com/profile"] as? [String: Any])?["email"] as? String)
            let authClaim = claims?["https://api.openai.com/auth"] as? [String: Any]
            let claimAccID = (authClaim?["chatgpt_account_id"] as? String) ?? accountID
            let claimUserID = authClaim?["chatgpt_user_id"] as? String
            let plan = (authClaim?["chatgpt_plan_type"] as? String)?.capitalized

            if let primaryID = email ?? claimAccID {
                register(
                    client: .codex,
                    identifier: primaryID,
                    label: email ?? shortCodexLabel(primaryID),
                    planTier: plan,
                    aliasRawID: claimAccID,
                    isActive: true
                )
                if let uid = claimUserID, !uid.isEmpty {
                    let key = canonicalAccountKey(client: .codex, identifier: primaryID)
                    result.aliases["\(TokenSpendClient.codex.rawValue):\(uid.lowercased())"] = key
                }
            }
        }

        // 2. Antigravity multi-account store (`~/.antigravity_cockpit/antigravity_accounts.sqlite` + runtime current)
        let cockpitDir = home.appendingPathComponent(".antigravity_cockpit", isDirectory: true)
        var activeAntigravityEmails: Set<String> = []
        if let rtData = try? Data(contentsOf: cockpitDir.appendingPathComponent("antigravity_runtime_current_accounts.json")),
           let rtObj = (try? JSONSerialization.jsonObject(with: rtData)) as? [String: Any] {
            extractEmails(from: rtObj, into: &activeAntigravityEmails)
        }
        let agAccDB = cockpitDir.appendingPathComponent("antigravity_accounts.sqlite")
        if FileManager.default.fileExists(atPath: agAccDB.path) {
            var handle: OpaquePointer?
            let walExists = FileManager.default.fileExists(atPath: agAccDB.path + "-wal")
            let openRC: Int32
            if !walExists {
                var allowed = CharacterSet.urlPathAllowed
                allowed.remove(charactersIn: "?#")
                let encoded = agAccDB.path.addingPercentEncoding(withAllowedCharacters: allowed) ?? agAccDB.path
                openRC = sqlite3_open_v2("file:\(encoded)?mode=ro&immutable=1", &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
            } else {
                openRC = sqlite3_open_v2(agAccDB.path, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
            }
            if openRC == SQLITE_OK, let db = handle {
                defer { sqlite3_close(db) }
                sqlite3_busy_timeout(db, 150)
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, "SELECT account_id, email, name, plan_type, last_used FROM summaries", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                    defer { sqlite3_finalize(s) }
                    while sqlite3_step(s) == SQLITE_ROW {
                        let aid = sqlite3_column_text(s, 0).map { String(cString: $0) }
                        let email = sqlite3_column_text(s, 1).map { String(cString: $0) }
                        let name = sqlite3_column_text(s, 2).map { String(cString: $0) }
                        let plan = sqlite3_column_text(s, 3).map { String(cString: $0) }
                        let lastUsedSec = sqlite3_column_double(s, 4)
                        let lastUsed = lastUsedSec > 946_684_800 ? Date(timeIntervalSince1970: lastUsedSec) : Date()
                        guard let ident = email?.trimmingCharacters(in: .whitespacesAndNewlines), !ident.isEmpty else { continue }
                        let isAct = activeAntigravityEmails.contains(ident.lowercased())
                        let display = (email?.isEmpty == false) ? email! : (name ?? ident)
                        for client in [TokenSpendClient.antigravityIDE, TokenSpendClient.antigravityCLI] {
                            register(
                                client: client,
                                identifier: ident,
                                label: display,
                                planTier: plan,
                                aliasRawID: aid,
                                isActive: isAct,
                                lastSeenAt: lastUsed
                            )
                        }
                    }
                }
            } else {
                sqlite3_close(handle)
            }
        }

        // 3. Claude Code (`~/.claude.json` -> `oauthAccount.emailAddress`)
        if let claudeData = try? Data(contentsOf: home.appendingPathComponent(".claude.json")),
           let obj = (try? JSONSerialization.jsonObject(with: claudeData)) as? [String: Any],
           let oauth = obj["oauthAccount"] as? [String: Any],
           let email = (oauth["emailAddress"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !email.isEmpty {
            let org = (oauth["organizationName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            register(client: .claudeCode, identifier: email, label: email, planTier: org, isActive: true)
        }

        // 4. Gemini CLI (`~/.gemini/google_accounts.json` -> `active` + `old` historical list!)
        let geminiRoot: URL = {
            if let custom = environment["GEMINI_CLI_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return URL(fileURLWithPath: custom)
            }
            return home.appendingPathComponent(".gemini", isDirectory: true)
        }()
        if let gaData = try? Data(contentsOf: geminiRoot.appendingPathComponent("google_accounts.json")),
           let obj = (try? JSONSerialization.jsonObject(with: gaData)) as? [String: Any] {
            if let oldList = obj["old"] as? [String] {
                for oldEmail in oldList where !oldEmail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    register(client: .geminiCLI, identifier: oldEmail, label: oldEmail, isActive: false)
                }
            }
            if let active = (obj["active"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !active.isEmpty {
                register(client: .geminiCLI, identifier: active, label: active, isActive: true)
            }
        }

        // 5. Grok CLI / Build (`~/.grok/auth.json` -> non-secret email / handle)
        if let grokData = try? Data(contentsOf: home.appendingPathComponent(".grok/auth.json")),
           let obj = (try? JSONSerialization.jsonObject(with: grokData)) as? [String: Any] {
            var emails: Set<String> = []
            extractEmails(from: obj, into: &emails)
            if let email = emails.sorted().first {
                register(client: .grok, identifier: email, label: email, isActive: true)
            } else if let handle = (obj["handle"] as? String) ?? (obj["username"] as? String), !handle.isEmpty {
                register(client: .grok, identifier: handle, label: handle, isActive: true)
            }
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

    private func persist(_ snapshot: DiskPayload) {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(snapshot) else { return }
        let fm = FileManager.default
        try? fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: fileURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }
}
