import AppKit
import Foundation

private struct KimiCodeEndpoints: Sendable {
    let oauthHost: String
    let baseURL: String
}

private struct KimiCodeCredentials: Sendable {
    let accessToken: String
    let refreshToken: String?
    let expiresAt: TimeInterval?
    let scope: String
    let tokenType: String
    let expiresIn: Int
    let sourcePath: String
}

private struct KimiCodeProfile: Sendable {
    let accountHandle: String?
    let planTier: String?
}

private actor KimiCodeAuthCoordinator {
    static let shared = KimiCodeAuthCoordinator()

    private static let clientID = "17e5f671-d194-4dfb-9706-5516cb48c098"
    private var cachedProfile: KimiCodeProfile?
    private var profileFetchedAt: Date = .distantPast

    func invalidateCache() {
        cachedProfile = nil
        profileFetchedAt = .distantPast
    }

    func resolveHomeDir() -> String {
        if let custom = ProcessInfo.processInfo.environment["KIMI_CODE_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return FileManager.default.homeDirectoryForCurrentUser.path + "/.kimi-code"
    }

    func resolveEndpoints(homeDir: String) -> KimiCodeEndpoints {
        let env = ProcessInfo.processInfo.environment
        let region = (try? String(contentsOfFile: "\(homeDir)/region", encoding: .utf8))?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        let isGlobal = (region == "global")

        let defaultOAuth = isGlobal ? "https://auth.kimi.ai" : "https://auth.kimi.com"
        let defaultBase = isGlobal ? "https://api.kimi.ai/coding/v1" : "https://api.kimi.com/coding/v1"

        let oauthHost = (env["KIMI_CODE_OAUTH_HOST"] ?? env["KIMI_OAUTH_HOST"] ?? defaultOAuth)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let baseURL = (env["KIMI_CODE_BASE_URL"] ?? defaultBase)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        return KimiCodeEndpoints(oauthHost: oauthHost, baseURL: baseURL)
    }

    func readCredentials(homeDir: String) -> KimiCodeCredentials? {
        let candidates = [
            "\(homeDir)/credentials/kimi-code.json",
            "\(homeDir)/oauth/kimi-code"
        ]
        for path in candidates {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  !data.isEmpty,
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let accessToken = (root["access_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !accessToken.isEmpty else {
                continue
            }
            let refreshToken = (root["refresh_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let expiresAt = (root["expires_at"] as? NSNumber)?.doubleValue
            let scope = (root["scope"] as? String) ?? "kimi-code"
            let tokenType = (root["token_type"] as? String) ?? "Bearer"
            let expiresIn = (root["expires_in"] as? NSNumber)?.intValue ?? 900
            return KimiCodeCredentials(
                accessToken: accessToken,
                refreshToken: (refreshToken?.isEmpty == false) ? refreshToken : nil,
                expiresAt: expiresAt,
                scope: scope,
                tokenType: tokenType,
                expiresIn: expiresIn,
                sourcePath: path
            )
        }
        return nil
    }

    func accessToken(failedToken: String? = nil) async -> (token: String, endpoints: KimiCodeEndpoints)? {
        let homeDir = resolveHomeDir()
        let endpoints = resolveEndpoints(homeDir: homeDir)
        guard let cred = readCredentials(homeDir: homeDir) else {
            return nil
        }

        // If caller hit 401 with an older token, check whether Kimi Code already rotated credentials on disk.
        if let failedToken, cred.accessToken != failedToken {
            return (cred.accessToken, endpoints)
        }

        let now = Date().timeIntervalSince1970
        let isExpiring = (cred.expiresAt != nil) && (cred.expiresAt! <= now + 60.0)
        if failedToken == nil && !isExpiring {
            return (cred.accessToken, endpoints)
        }

        // Refresh OAuth token and persist rotated refresh_token atomically back to disk.
        if let refreshToken = cred.refreshToken,
           let refreshed = await refreshOAuthToken(cred: cred, refreshToken: refreshToken, endpoints: endpoints) {
            return (refreshed.accessToken, endpoints)
        }

        // If we haven't failed with 401 yet, still attempt the existing token once in case expires_at skewed.
        if failedToken == nil {
            return (cred.accessToken, endpoints)
        }
        return nil
    }

    private func refreshOAuthToken(
        cred: KimiCodeCredentials,
        refreshToken: String,
        endpoints: KimiCodeEndpoints
    ) async -> KimiCodeCredentials? {
        guard let url = URL(string: "\(endpoints.oauthHost)/api/oauth/token") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 8.0)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        var comps = URLComponents()
        comps.queryItems = [
            URLQueryItem(name: "client_id", value: Self.clientID),
            URLQueryItem(name: "grant_type", value: "refresh_token"),
            URLQueryItem(name: "refresh_token", value: refreshToken)
        ]
        req.httpBody = comps.percentEncodedQuery?.data(using: .utf8)

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let newAccess = (root["access_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !newAccess.isEmpty else {
            return nil
        }

        let newRefresh = (root["refresh_token"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedRefresh = (newRefresh?.isEmpty == false) ? newRefresh! : refreshToken
        let expiresIn = (root["expires_in"] as? NSNumber)?.intValue ?? cred.expiresIn
        let expiresAt = Int(Date().timeIntervalSince1970) + expiresIn
        let scope = (root["scope"] as? String) ?? cred.scope
        let tokenType = (root["token_type"] as? String) ?? cred.tokenType

        let payload: [String: Any] = [
            "access_token": newAccess,
            "refresh_token": resolvedRefresh,
            "expires_at": expiresAt,
            "scope": scope,
            "token_type": tokenType,
            "expires_in": expiresIn
        ]

        // Atomic write with 0600 permissions so Kimi Code Desktop / CLI keeps the rotated refresh_token.
        if let serialized = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) {
            let targetURL = URL(fileURLWithPath: cred.sourcePath)
            let tmpURL = URL(fileURLWithPath: "\(cred.sourcePath).agentgauge.tmp")
            do {
                try serialized.write(to: tmpURL, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmpURL.path)
                _ = try FileManager.default.replaceItemAt(targetURL, withItemAt: tmpURL)
            } catch {
                try? FileManager.default.removeItem(at: tmpURL)
            }
        }

        return KimiCodeCredentials(
            accessToken: newAccess,
            refreshToken: resolvedRefresh,
            expiresAt: TimeInterval(expiresAt),
            scope: scope,
            tokenType: tokenType,
            expiresIn: expiresIn,
            sourcePath: cred.sourcePath
        )
    }

    func fetchProfileIfNeeded(token: String, endpoints: KimiCodeEndpoints) async -> KimiCodeProfile? {
        if let cached = cachedProfile, Date().timeIntervalSince(profileFetchedAt) < 1800 {
            return cached
        }
        guard let url = URL(string: "\(endpoints.baseURL)/me") else { return cachedProfile }
        var req = URLRequest(url: url, timeoutInterval: 5.0)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return cachedProfile
        }

        let nickname = (root["nickname"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = (root["email"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let levelName = (root["user_level_name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        let handle = (email?.isEmpty == false) ? email : ((nickname?.isEmpty == false) ? nickname : nil)
        let tier = (levelName?.isEmpty == false) ? levelName : "Kimi Code"
        let profile = KimiCodeProfile(accountHandle: handle, planTier: tier)
        cachedProfile = profile
        profileFetchedAt = Date()
        return profile
    }
}

/// Native Kimi Code (`com.kimi.code.desktop`) coding agent provider.
/// Strictly isolated from consumer `Kimi` chat / Moonshot Open Platform API balance pools.
public struct KimiCodeProvider: UsageProvider {
    public let agentID: AgentID = .kimicode

    public init() {}

    public static func invalidateCache() {
        Task {
            await KimiCodeAuthCoordinator.shared.invalidateCache()
        }
    }

    public func fetchSnapshot() async -> QuotaSnapshot {
        let isRunning = await MainActor.run {
            AgentID.kimicode.bundleIdentifiers.contains { bid in
                !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty
            }
        }
        let isWorking = isRunning || Self.hasRecentKimiCodeActivity()

        guard var auth = await KimiCodeAuthCoordinator.shared.accessToken() else {
            return QuotaSnapshot(
                agentID: .kimicode,
                remainingPercent: nil,
                isWorking: isWorking,
                sourceDescription: "Kimi Code 未连接",
                errorMessage: AgentID.kimicode.localAuthGuidance
            )
        }

        var usageResult = await Self.requestUsages(token: auth.token, endpoints: auth.endpoints)
        if usageResult.statusCode == 401 {
            guard let refreshed = await KimiCodeAuthCoordinator.shared.accessToken(failedToken: auth.token) else {
                return QuotaSnapshot(
                    agentID: .kimicode,
                    remainingPercent: nil,
                    isWorking: isWorking,
                    sourceDescription: "Kimi Code 本地凭证",
                    errorMessage: "Kimi Code 登录凭证已过期，请打开 Kimi Code 重新登录"
                )
            }
            auth = refreshed
            usageResult = await Self.requestUsages(token: auth.token, endpoints: auth.endpoints)
        }

        guard usageResult.statusCode == 200, let data = usageResult.data else {
            let statusDesc = usageResult.statusCode > 0 ? "HTTP \(usageResult.statusCode)" : "网络请求失败"
            return QuotaSnapshot(
                agentID: .kimicode,
                remainingPercent: nil,
                isWorking: isWorking,
                sourceDescription: "Kimi Code 本地凭证",
                errorMessage: "Kimi Code 额度查询失败（\(statusDesc)），请稍后刷新"
            )
        }

        let profile = await KimiCodeAuthCoordinator.shared.fetchProfileIfNeeded(
            token: auth.token,
            endpoints: auth.endpoints
        )

        if let snap = Self.parseUsageJSON(
            data,
            accountEmail: profile?.accountHandle,
            planTier: profile?.planTier ?? "Kimi Code",
            isWorking: isWorking
        ) {
            return snap
        }

        return QuotaSnapshot(
            agentID: .kimicode,
            remainingPercent: nil,
            accountEmail: profile?.accountHandle,
            planTier: profile?.planTier,
            isWorking: isWorking,
            sourceDescription: "Kimi Code 本地凭证",
            errorMessage: "未能解析 Kimi Code 额度数据"
        )
    }

    private static func hasRecentKimiCodeActivity() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = "\(home)/.kimi-code/session_index.jsonl"
        if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
           let modDate = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(modDate) < 120 {
            return true
        }
        return false
    }

    private static func requestUsages(
        token: String,
        endpoints: KimiCodeEndpoints
    ) async -> (statusCode: Int, data: Data?) {
        guard let url = URL(string: "\(endpoints.baseURL)/usages") else { return (0, nil) }
        var req = URLRequest(url: url, timeoutInterval: 6.5)
        req.httpMethod = "GET"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Accept")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              let http = resp as? HTTPURLResponse else {
            return (0, nil)
        }
        return (http.statusCode, data)
    }

    /// Parses `GET /coding/v1/usages` JSON into a dual-window (5h + 7d) QuotaSnapshot obeying the series-gate bottleneck law.
    public static func parseUsageJSON(
        _ data: Data,
        accountEmail: String? = nil,
        planTier: String? = "Kimi Code",
        isWorking: Bool = false
    ) -> QuotaSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        struct RawBucket {
            let key: String
            let label: String
            let remaining: Double
            let resetsAt: Date?
        }

        func parseDouble(_ raw: Any?) -> Double? {
            if let n = raw as? NSNumber { return n.doubleValue }
            if let s = raw as? String { return Double(s.trimmingCharacters(in: .whitespacesAndNewlines)) }
            return nil
        }

        func remainingFromDetail(_ obj: [String: Any]) -> Double? {
            guard let limit = parseDouble(obj["limit"]), limit > 0 else { return nil }
            if let rem = parseDouble(obj["remaining"]) {
                return max(0, min(100, (rem / limit) * 100.0))
            }
            if let used = parseDouble(obj["used"]) {
                return max(0, min(100, (1.0 - used / limit) * 100.0))
            }
            return nil
        }

        var bucket5h: RawBucket?
        var bucket7d: RawBucket?

        // Primary precision source: `usages.limit_5h` and `usages.limit_7d` (used_ratio in 0...1)
        if let usagesObj = root["usages"] as? [String: Any] {
            if let obj5h = usagesObj["limit_5h"] as? [String: Any],
               let ratio = parseDouble(obj5h["used_ratio"]) {
                let rem = max(0, min(100, (1.0 - max(0, min(1, ratio))) * 100.0))
                let reset = QuotaSnapshot.parseValidResetDate(from: obj5h["reset_time"])
                bucket5h = RawBucket(key: "limit_5h", label: "5h 滚动额度", remaining: rem, resetsAt: reset)
            }
            if let obj7d = usagesObj["limit_7d"] as? [String: Any],
               let ratio = parseDouble(obj7d["used_ratio"]) {
                let rem = max(0, min(100, (1.0 - max(0, min(1, ratio))) * 100.0))
                let reset = QuotaSnapshot.parseValidResetDate(from: obj7d["reset_time"])
                bucket7d = RawBucket(key: "limit_7d", label: "7d 周总额度", remaining: rem, resetsAt: reset)
            }
        }

        // Fallback source: `limits[]` (300 MINUTE window) and top-level `usage` (7d window)
        if bucket5h == nil, let limits = root["limits"] as? [[String: Any]] {
            for item in limits {
                guard let win = item["window"] as? [String: Any],
                      let duration = parseDouble(win["duration"]), Int(duration) == 300,
                      let unit = (win["timeUnit"] as? String)?.uppercased(), unit.contains("MINUTE"),
                      let detail = item["detail"] as? [String: Any],
                      let rem = remainingFromDetail(detail) else {
                    continue
                }
                let reset = QuotaSnapshot.parseValidResetDate(from: detail["resetTime"])
                bucket5h = RawBucket(key: "limit_5h", label: "5h 滚动额度", remaining: rem, resetsAt: reset)
                break
            }
        }

        if bucket7d == nil, let usageObj = root["usage"] as? [String: Any],
           let rem = remainingFromDetail(usageObj) {
            let reset = QuotaSnapshot.parseValidResetDate(from: usageObj["resetTime"])
            bucket7d = RawBucket(key: "limit_7d", label: "7d 周总额度", remaining: rem, resetsAt: reset)
        }

        let parsed = [bucket5h, bucket7d].compactMap { $0 }
        guard !parsed.isEmpty else { return nil }

        // Series-gate bottleneck law: effective remaining = min(5h, 7d)
        let limiting = parsed.min(by: { $0.remaining < $1.remaining }) ?? parsed[0]
        let ordered = [limiting] + parsed.filter { $0.key != limiting.key }
        let windows: [QuotaWindow] = ordered.enumerated().map { idx, b in
            let resetText: String? = (b.resetsAt == nil && b.remaining >= 99.95) ? "未消耗" : nil
            return QuotaWindow(
                label: b.label,
                remainingPercent: b.remaining,
                resetsAt: b.resetsAt,
                resetText: resetText,
                isPrimary: idx == 0
            )
        }

        let primaryResetText: String? = (limiting.resetsAt == nil && limiting.remaining >= 99.95) ? "未消耗" : nil
        return QuotaSnapshot(
            agentID: .kimicode,
            remainingPercent: limiting.remaining,
            accountEmail: accountEmail,
            planTier: planTier,
            primaryLabel: limiting.label,
            resetsAt: limiting.resetsAt,
            resetText: primaryResetText,
            windows: windows,
            isWorking: isWorking,
            sourceDescription: "Kimi Code 本地凭证"
        )
    }
}
