import Foundation
import SQLite3

// MARK: - Official Codex Multi-Account Profile Activity Ledger (`/wham/profiles/me`)

/// Snapshot of an OpenAI / Codex account's official server-verified daily & lifetime token activity.
///
/// Design invariants:
/// - **Zero secrets persisted**: never stores OAuth `access_token`, `refresh_token`, or `id_token`.
/// - **Monotonic retention**: daily token buckets (`YYYY-MM-DD`) and `lifetimeTokens` merge via `max(existing, fresh)`
///   so switching accounts, rotating local `.jsonl` files, or letting an OAuth session expire never drops historical usage.
public struct CodexAccountProfileActivity: Codable, Sendable, Equatable {
    public var accountKey: String
    public var accountID: String?
    public var username: String?
    public var displayName: String?
    public var lifetimeTokens: Int
    public var totalThreads: Int
    public var dailyTokensByDate: [String: Int]
    public var fetchedAt: Date

    public init(
        accountKey: String,
        accountID: String? = nil,
        username: String? = nil,
        displayName: String? = nil,
        lifetimeTokens: Int = 0,
        totalThreads: Int = 0,
        dailyTokensByDate: [String: Int] = [:],
        fetchedAt: Date = Date()
    ) {
        self.accountKey = accountKey
        self.accountID = accountID
        self.username = username
        self.displayName = displayName
        self.lifetimeTokens = lifetimeTokens
        self.totalThreads = totalThreads
        self.dailyTokensByDate = dailyTokensByDate
        self.fetchedAt = fetchedAt
    }
}

/// Thread-safe, disk-backed store (`~/Library/Application Support/AgentGauge/codex-profile-activity-v1.json`)
/// that syncs read-only `/backend-api/wham/profiles/me` token buckets for every valid local Codex session
/// (`~/.codex/auth.json`, `auth.json.bak`, Cockpit stores, and CodexBar managed homes).
public final class CodexProfileActivityStore: @unchecked Sendable {
    public static let shared = CodexProfileActivityStore()

    private struct DiskPayload: Codable {
        var schemaVersion: Int = 1
        var accounts: [String: CodexAccountProfileActivity] = [:]
    }

    private struct EphemeralCredential: Sendable {
        let accountKey: String
        let email: String?
        let accountID: String?
        let accessToken: String
        let expiresAt: TimeInterval
    }

    private let lock = NSLock()
    private let fileURL: URL?
    private var payload: DiskPayload
    private var revisionCounter: UInt64 = 1

    public var revision: UInt64 {
        lock.lock()
        defer { lock.unlock() }
        return revisionCounter
    }
    private static let refreshTTL: TimeInterval = 15 * 60

    public static func defaultFileURL() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return base.appendingPathComponent("AgentGauge/codex-profile-activity-v1.json")
    }

    public init(fileURL: URL? = CodexProfileActivityStore.defaultFileURL()) {
        self.fileURL = fileURL
        if let fileURL,
           let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(DiskPayload.self, from: data) {
            self.payload = decoded
        } else {
            self.payload = DiskPayload()
        }
    }

    public func allActivities() -> [String: CodexAccountProfileActivity] {
        lock.lock()
        defer { lock.unlock() }
        return payload.accounts
    }

    public func activity(for accountKey: String) -> CodexAccountProfileActivity? {
        lock.lock()
        defer { lock.unlock() }
        return payload.accounts[accountKey]
    }

    /// Monotonically merges `incoming` into the persistent ledger and saves atomically (`0600`).
    public func upsert(_ incoming: CodexAccountProfileActivity) {
        var snapshot: DiskPayload? = nil
        lock.lock()
        if var existing = payload.accounts[incoming.accountKey] {
            var mergedDays = existing.dailyTokensByDate
            for (day, tok) in incoming.dailyTokensByDate where tok > (mergedDays[day] ?? 0) {
                mergedDays[day] = tok
            }
            let sumDays = mergedDays.values.reduce(0, +)
            existing.accountID = incoming.accountID ?? existing.accountID
            existing.username = nonEmpty(incoming.username) ?? existing.username
            existing.displayName = nonEmpty(incoming.displayName) ?? existing.displayName
            existing.lifetimeTokens = max(max(existing.lifetimeTokens, incoming.lifetimeTokens), sumDays)
            existing.totalThreads = max(existing.totalThreads, incoming.totalThreads)
            existing.dailyTokensByDate = mergedDays
            existing.fetchedAt = max(existing.fetchedAt, incoming.fetchedAt)
            payload.accounts[incoming.accountKey] = existing
            revisionCounter &+= 1
            snapshot = payload
        } else {
            var clean = incoming
            let sumDays = clean.dailyTokensByDate.values.reduce(0, +)
            clean.lifetimeTokens = max(clean.lifetimeTokens, sumDays)
            payload.accounts[incoming.accountKey] = clean
            revisionCounter &+= 1
            snapshot = payload
        }
        lock.unlock()

        if let snapshot {
            persist(snapshot)
        }
    }

    /// Syncs `/backend-api/wham/profiles/me` for any locally available, non-expired Codex OAuth token
    /// whose cached snapshot is missing or older than 15 minutes (or immediately when `force == true`).
    @discardableResult
    public func refreshIfStale(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        force: Bool = false
    ) async -> [String: CodexAccountProfileActivity] {
        // Never hit live network during isolated unit tests using a temporary `home` directory.
        let isRealHome = home.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        guard isRealHome else { return allActivities() }

        let now = Date()
        let creds = Self.discoverValidCredentials(home: home, environment: environment, now: now)
        guard !creds.isEmpty else { return allActivities() }

        let current = allActivities()
        let targets = creds.filter { cred in
            if force { return true }
            guard let existing = current[cred.accountKey] else { return true }
            return now.timeIntervalSince(existing.fetchedAt) >= Self.refreshTTL
        }
        guard !targets.isEmpty else { return current }

        await withTaskGroup(of: CodexAccountProfileActivity?.self) { group in
            for cred in targets {
                group.addTask {
                    await Self.fetchProfileActivity(using: cred)
                }
            }
            for await item in group {
                if let item {
                    self.upsert(item)
                }
            }
        }
        return allActivities()
    }

    /// Synchronous convenience wrapper for CLI `--audit-token-spend` (call off `@MainActor`).
    public func refreshIfStaleSync(
        home: URL = FileManager.default.homeDirectoryForCurrentUser,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        timeoutSeconds: TimeInterval = 8.0
    ) -> [String: CodexAccountProfileActivity] {
        let isRealHome = home.standardizedFileURL.path == FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        guard isRealHome else { return allActivities() }

        let sem = DispatchSemaphore(value: 0)
        Task.detached(priority: .utility) {
            _ = await self.refreshIfStale(home: home, environment: environment, force: false)
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + timeoutSeconds)
        return allActivities()
    }

    // MARK: - Ephemeral Credential Discovery & Read-Only `/wham/profiles/me` Fetch

    private static func discoverValidCredentials(
        home: URL,
        environment: [String: String],
        now: Date
    ) -> [EphemeralCredential] {
        let nowEpoch = now.timeIntervalSince1970
        var bestByAccountKey: [String: EphemeralCredential] = [:]

        func considerJSONObject(_ obj: [String: Any]) {
            let tokens = (obj["tokens"] as? [String: Any]) ?? obj
            guard let accessToken = nonEmptyStatic(tokens["access_token"] as? String) else { return }
            let idToken = nonEmptyStatic(tokens["id_token"] as? String)
            let atClaims = decodeJWTPayload(accessToken)
            let idClaims = idToken.flatMap(decodeJWTPayload)

            let exp = (atClaims?["exp"] as? Double)
                ?? ((atClaims?["exp"] as? Int).map(Double.init))
                ?? 0
            // Skip already-expired tokens immediately without making any HTTP request!
            if exp > 0 && exp <= nowEpoch + 15 {
                return
            }

            let email = nonEmptyStatic(obj["email"] as? String)
                ?? nonEmptyStatic(idClaims?["email"] as? String)
                ?? nonEmptyStatic((idClaims?["https://api.openai.com/profile"] as? [String: Any])?["email"] as? String)
                ?? nonEmptyStatic((atClaims?["https://api.openai.com/profile"] as? [String: Any])?["email"] as? String)
            let aid = nonEmptyStatic(tokens["account_id"] as? String)
                ?? nonEmptyStatic(obj["account_id"] as? String)
                ?? nonEmptyStatic((idClaims?["https://api.openai.com/auth"] as? [String: Any])?["chatgpt_account_id"] as? String)
                ?? nonEmptyStatic((atClaims?["https://api.openai.com/auth"] as? [String: Any])?["chatgpt_account_id"] as? String)

            guard let primaryID = email ?? aid else { return }
            let key = TokenSpendAccountRegistry.canonicalAccountKey(client: .codex, identifier: primaryID)
            if let existing = bestByAccountKey[key], existing.expiresAt >= exp {
                return
            }
            bestByAccountKey[key] = EphemeralCredential(
                accountKey: key,
                email: email,
                accountID: aid,
                accessToken: accessToken,
                expiresAt: exp
            )
        }

        let codexHome: URL = {
            if let custom = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty {
                return URL(fileURLWithPath: custom)
            }
            return home.appendingPathComponent(".codex", isDirectory: true)
        }()

        // 1. `~/.codex/auth.json` (active) & `~/.codex/auth.json.bak` (just-switched previous account!)
        for name in ["auth.json", "auth.json.bak"] {
            let url = codexHome.appendingPathComponent(name)
            if let data = try? Data(contentsOf: url),
               let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                considerJSONObject(obj)
            }
        }

        // 2. `~/.antigravity_cockpit/codex_accounts.sqlite` & `account_store.sqlite`
        let cockpit = home.appendingPathComponent(".antigravity_cockpit", isDirectory: true)
        if let db = openReadOnlySQLite(cockpit.appendingPathComponent("codex_accounts.sqlite")) {
            defer { sqlite3_close(db) }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT payload FROM summaries WHERE payload IS NOT NULL", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                defer { sqlite3_finalize(s) }
                while sqlite3_step(s) == SQLITE_ROW {
                    if let txt = sqlite3_column_text(s, 0).map({ String(cString: $0) }),
                       let data = txt.data(using: .utf8),
                       let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                        considerJSONObject(obj)
                    }
                }
            }
        }
        if let db = openReadOnlySQLite(cockpit.appendingPathComponent("account_store.sqlite")) {
            defer { sqlite3_close(db) }
            var stmt: OpaquePointer?
            if sqlite3_prepare_v2(db, "SELECT account_json FROM account_records WHERE platform = 'codex' AND account_json IS NOT NULL", -1, &stmt, nil) == SQLITE_OK, let s = stmt {
                defer { sqlite3_finalize(s) }
                while sqlite3_step(s) == SQLITE_ROW {
                    if let txt = sqlite3_column_text(s, 0).map({ String(cString: $0) }),
                       let data = txt.data(using: .utf8),
                       let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                        considerJSONObject(obj)
                    }
                }
            }
        }

        // 3. `~/Library/Application Support/CodexBar/managed-codex-homes/*/auth.json`
        let managedHomes = home.appendingPathComponent("Library/Application Support/CodexBar/managed-codex-homes", isDirectory: true)
        if let dirs = try? FileManager.default.contentsOfDirectory(at: managedHomes, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for dir in dirs {
                let authURL = dir.appendingPathComponent("auth.json")
                if let data = try? Data(contentsOf: authURL),
                   let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                    considerJSONObject(obj)
                }
            }
        }

        return Array(bestByAccountKey.values)
    }

    private static func fetchProfileActivity(using cred: EphemeralCredential) async -> CodexAccountProfileActivity? {
        guard let url = URL(string: "https://chatgpt.com/backend-api/wham/profiles/me") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 6.0
        req.setValue("Bearer \(cred.accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Codex/26.1204", forHTTPHeaderField: "User-Agent")
        if let aid = cred.accountID, !aid.isEmpty {
            req.setValue(aid, forHTTPHeaderField: "ChatGPT-Account-ID")
        }

        guard let (data, resp) = try? await ProviderHTTPClient.noRedirectSession.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200 else {
            return nil
        }
        return parseProfilesMeJSON(data, accountKey: cred.accountKey, accountID: cred.accountID)
    }

    public static func parseProfilesMeJSON(
        _ data: Data,
        accountKey: String,
        accountID: String? = nil,
        fetchedAt: Date = Date()
    ) -> CodexAccountProfileActivity? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let stats = root["stats"] as? [String: Any] else {
            return nil
        }
        let profile = root["profile"] as? [String: Any]
        let username = nonEmptyStatic(profile?["username"] as? String)
        let displayName = nonEmptyStatic(profile?["display_name"] as? String)

        let lifetime = intValue(stats["lifetime_tokens"])
        let totalThreads = intValue(stats["total_threads"])
        var daily: [String: Int] = [:]
        if let buckets = stats["daily_usage_buckets"] as? [[String: Any]] {
            for b in buckets {
                guard let day = nonEmptyStatic(b["start_date"] as? String),
                      day.count == 10 else { continue }
                let tok = intValue(b["tokens"])
                if tok > 0 {
                    daily[day] = max(daily[day] ?? 0, tok)
                }
            }
        }
        let effectiveLifetime = max(lifetime, daily.values.reduce(0, +))
        guard effectiveLifetime > 0 || username != nil else { return nil }

        return CodexAccountProfileActivity(
            accountKey: accountKey,
            accountID: accountID,
            username: username,
            displayName: displayName,
            lifetimeTokens: effectiveLifetime,
            totalThreads: totalThreads,
            dailyTokensByDate: daily,
            fetchedAt: fetchedAt
        )
    }

    // MARK: - Helpers

    private func nonEmpty(_ s: String?) -> String? { Self.nonEmptyStatic(s) }

    private static func nonEmptyStatic(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let i = raw as? Int { return max(0, i) }
        if let n = raw as? NSNumber { return max(0, n.intValue) }
        if let d = raw as? Double, d.isFinite { return max(0, Int(d.rounded())) }
        return 0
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
            openRC = sqlite3_open_v2("file:\(encoded)?mode=ro&immutable=1", &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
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
