import AppKit
import CommonCrypto
import Foundation
import LocalAuthentication
import Security
import SQLite3

public struct CursorLocalAuth: Sendable {
    public let accessToken: String?
    public let refreshToken: String?
    public let email: String?
    public let membershipType: String?
    public let signUpType: String?
    public let authId: String?
    public let displayName: String?
    public var identityKey: String {
        if let aid = authId?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().nilIfEmpty {
            return "id:\(aid)"
        }
        if let em = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().nilIfEmpty {
            return "email:\(em)"
        }
        if let tok = accessToken?.nilIfEmpty {
            return "tok:\(tok.prefix(16))"
        }
        return "none"
    }
}

private final class CursorSnapshotCache: @unchecked Sendable {
    static let shared = CursorSnapshotCache()
    private let lock = NSLock()
    private var cached: QuotaSnapshot?
    private var cachedIdentity: String?
    private var cachedAt: Date = .distantPast

    func invalidate() {
        lock.lock()
        cached = nil
        cachedIdentity = nil
        cachedAt = .distantPast
        lock.unlock()
    }

    func get(identityKey: String, isAppRunning: Bool, isWorking: Bool) -> QuotaSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let snap = cached, cachedIdentity == identityKey else { return nil }
        let now = Date()
        if let r = snap.resetsAt, now >= r {
            return nil
        }
        let maxAge: TimeInterval = (isAppRunning || isWorking) ? 60.0 : 180.0
        guard now.timeIntervalSince(cachedAt) <= maxAge else {
            return nil
        }
        return snap
    }

    func set(_ snap: QuotaSnapshot, identityKey: String) {
        lock.lock()
        cached = snap
        cachedIdentity = identityKey
        cachedAt = Date()
        lock.unlock()
    }
}

private actor CursorAPISingleFlight {
    static let shared = CursorAPISingleFlight()
    private var inFlightByIdentity: [String: Task<QuotaSnapshot?, Never>] = [:]

    func run(identityKey: String, operation: @Sendable @escaping () async -> QuotaSnapshot?) async -> QuotaSnapshot? {
        if let existing = inFlightByIdentity[identityKey] {
            return await existing.value
        }
        let task = Task {
            await operation()
        }
        inFlightByIdentity[identityKey] = task
        let res = await task.value
        inFlightByIdentity.removeValue(forKey: identityKey)
        return res
    }
}

public struct CursorProvider: LocalQuotaSource {
    public let agentID: AgentID = .cursor

    public init() {}

    public static func invalidateCache() {
        CursorSnapshotCache.shared.invalidate()
    }

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = Self.checkIsWorking()
        let isAppRunning = await MainActor.run {
            !AgentID.cursor.runningApplications().isEmpty
        }
        let brandName = AgentID.cursor.shortName
        // Always read current local auth identity BEFORE checking cache so account switches bust stale snapshots immediately!
        let localAuth = Self.readLocalAuthState()
        let identityKey = localAuth.identityKey

        if localAuth.accessToken != nil,
           let recent = CursorSnapshotCache.shared.get(identityKey: identityKey, isAppRunning: isAppRunning, isWorking: isWorking) {
            return QuotaSnapshot(
                agentID: .cursor,
                remainingPercent: recent.remainingPercent,
                accountEmail: recent.accountEmail,
                planTier: recent.planTier,
                primaryLabel: recent.primaryLabel,
                resetsAt: recent.resetsAt,
                resetText: recent.resetText,
                windows: recent.windows,
                subtitle: recent.subtitle,
                isWorking: isWorking,
                sourceDescription: recent.sourceDescription,
                updatedAt: recent.updatedAt
            )
        }

        // 1. Primary path: Direct Desktop API (zero WebView, deduplicated per account identity!)
        if let token = localAuth.accessToken, !token.hasPrefix(Self.safeStoragePrefix) {
            if let snapshot = await CursorAPISingleFlight.shared.run(identityKey: identityKey, operation: {
                if let s = await fetchFromDesktopAPI(auth: localAuth, accessToken: token, isWorking: isWorking) {
                    return s
                }
                if let rt = localAuth.refreshToken,
                   !rt.hasPrefix(Self.safeStoragePrefix),
                   let refreshed = await Self.refreshCursorAccessToken(refreshToken: rt),
                   let s = await fetchFromDesktopAPI(auth: localAuth, accessToken: refreshed, isWorking: isWorking) {
                    return s
                }
                try? await Task.sleep(nanoseconds: 300_000_000)
                return await fetchFromDesktopAPI(auth: localAuth, accessToken: token, isWorking: isWorking)
            }) {
                CursorSnapshotCache.shared.set(snapshot, identityKey: identityKey)
                return snapshot
            }
        }

        // 2. Grok Build (v3.32+) local `sand-client-persistence` reading (after Cursor's official rebrand to Grok Build)
        if let sandSnap = Self.readGrokBuildSandSnapshot(localAuth: localAuth, isWorking: isWorking) {
            return sandSnap
        }

        if localAuth.accessToken != nil {
            let isEncryptedUnreadable = localAuth.accessToken?.hasPrefix(Self.safeStoragePrefix) == true
            return QuotaSnapshot(
                agentID: .cursor,
                remainingPercent: nil,
                accountEmail: localAuth.email,
                planTier: Self.formatCursorPlan(rawPlan: localAuth.membershipType, isMergedGrok: localAuth.signUpType?.lowercased() == "grok"),
                isWorking: isWorking,
                sourceDescription: "\(brandName) 本地账号",
                requiresWebLogin: false,
                errorMessage: isEncryptedUnreadable
                    ? "请允许访问钥匙串「Cursor Safe Storage」以解密 \(brandName) 凭据"
                    : "\(brandName) 接口网络波动（已保留同账号上次额度）"
            )
        }

        return nil
    }

    func fetchWebQuota(isWorking: Bool, readPage: QuotaPageReader) async -> QuotaSnapshot {
        guard let url = agentID.webLoginURL else {
            return QuotaSnapshot(agentID: .cursor, remainingPercent: nil, isWorking: isWorking, sourceDescription: "Cursor")
        }

        let script = """
        (function() {
          const text = document.body ? document.body.innerText : '';
          const href = location.href || '';
          const isLogin = href.includes('authenticator') || href.includes('login') || href.includes('sign-in');
          if (isLogin) return JSON.stringify({ loggedIn: false, isLoginRedirect: true, href });

          if (!['https://cursor.com','https://www.cursor.com'].includes(location.origin) || !/^\\/dashboard(?:\\/|$)/.test(location.pathname)) return JSON.stringify({loggedIn:false});

          const windows = [];
          const patterns = [
            { label: 'Cursor Models', re: /Cursor Models[\\s\\S]{0,120}?(\\d+(?:\\.\\d+)?)%\\s*used/i },
            { label: 'Other Models', re: /Other Models[\\s\\S]{0,120}?(\\d+(?:\\.\\d+)?)%\\s*used/i },
            { label: 'Weekly usage', re: /Weekly usage\\s+(\\d+(?:\\.\\d+)?)%\\s*used/i }
          ];
          for (const p of patterns) {
            const m = text.match(p.re);
            if (m) {
              windows.push({ label: p.label, remaining: Math.max(0, Math.min(100, 100 - parseFloat(m[1]))) });
            }
          }
          if (windows.length === 0) {
            const generic = text.match(/(\\d+(?:\\.\\d+)?)%\\s*used/i);
            if (generic) {
              windows.push({ label: 'Plan usage', remaining: Math.max(0, Math.min(100, 100 - parseFloat(generic[1]))) });
            }
          }
          const emailMatch = text.match(/[\\w.+-]+@[\\w-]+\\.[\\w.-]+/);
          const planMatch = text.match(/\\b(Ultra|Pro\\+|Pro Plus|Super|Premium|Pro|Business)\\b/i);
          const resetMatch = text.match(/resets?\\s+(?:in\\s+)?([^\\n.]{2,28})/i);
          return JSON.stringify({
            loggedIn: windows.length > 0,
            isLoginRedirect: false,
            windows,
            email: emailMatch ? emailMatch[0] : null,
            plan: planMatch ? planMatch[1] : null,
            resetText: resetMatch ? resetMatch[1].trim() : null,
            href
          });
        })()
        """

        let outcome = await readPage(url, script, ["cursor.com"])
        switch outcome {
        case .missingCookies:
            return QuotaSnapshot(
                agentID: .cursor,
                remainingPercent: nil,
                isWorking: isWorking,
                sourceDescription: "Cursor 未登录",
                requiresWebLogin: true,
                errorMessage: "请在 Cursor 客户端或点击「登录同步」连接账号"
            )
        case .transientFailure:
            return QuotaSnapshot(
                agentID: .cursor,
                remainingPercent: nil,
                isWorking: isWorking,
                sourceDescription: "Cursor Dashboard",
                requiresWebLogin: false,
                errorMessage: "网页响应超时，请重试"
            )
        case .payload(let resultData):
            guard let result = try? JSONSerialization.jsonObject(with: resultData) as? [String: Any],
                  (result["loggedIn"] as? Bool) == true,
                  let rawWindows = result["windows"] as? [[String: Any]], !rawWindows.isEmpty else {
                let redirected = ((try? JSONSerialization.jsonObject(with: resultData) as? [String: Any])?["isLoginRedirect"] as? Bool) ?? false
                return QuotaSnapshot(
                    agentID: .cursor,
                    remainingPercent: nil,
                    isWorking: isWorking,
                    sourceDescription: "Cursor 未登录",
                    requiresWebLogin: redirected,
                    errorMessage: redirected ? "请点击「登录同步」在默认浏览器登录 Cursor" : "Cursor 页面尚未显示用量"
                )
            }

            let resetText = result["resetText"] as? String
            let email = (result["email"] as? String)
            let plan = Self.formatCursorPlan(rawPlan: result["plan"] as? String, isMergedGrok: false)
            let windows: [QuotaWindow] = rawWindows.compactMap { item in
                guard let label = item["label"] as? String,
                      let rem = item["remaining"] as? Double else { return nil }
                return QuotaWindow(label: label, remainingPercent: rem, resetText: resetText)
            }

            let primary = windows.first
            return QuotaSnapshot(
                agentID: .cursor,
                remainingPercent: primary?.remainingPercent,
                accountEmail: email,
                planTier: plan,
                resetText: resetText,
                windows: windows,
                isWorking: isWorking,
                sourceDescription: "Cursor Dashboard"
            )
        }
    }

    // MARK: - Direct Cursor Desktop API (api2.cursor.sh)

    private func fetchFromDesktopAPI(auth: CursorLocalAuth, accessToken: String, isWorking: Bool) async -> QuotaSnapshot? {
        async let usageResp = Self.postCursorRPC(endpoint: "aiserver.v1.DashboardService/GetCurrentPeriodUsage", accessToken: accessToken)
        async let planResp = Self.postCursorRPC(endpoint: "aiserver.v1.DashboardService/GetPlanInfo", accessToken: accessToken)

        let (jsonOpt, planRoot) = await (usageResp, planResp)
        guard let json = jsonOpt,
              let planUsage = json["planUsage"] as? [String: Any] else {
            return nil
        }

        let planInfoDict = planRoot?["planInfo"] as? [String: Any]
        let periodKind = ((planInfoDict?["includedUsagePeriod"] as? String) ?? "").uppercased()
        let isWeeklyPeriod = periodKind.contains("WEEK")

        let totalUsed = Self.parseDouble(planUsage["totalPercentUsed"])
            ?? Self.parseDouble(planUsage["autoPercentUsed"])
        guard let usedPct = totalUsed else { return nil }
        let totalRem = max(0, min(100, 100.0 - usedPct))

        // Prefer exact quota reset timestamp (`includedUsageResetsAt`) over monthly billing date (`billingCycleEnd`)
        let resetsAt = QuotaSnapshot.parseValidResetDate(from: planInfoDict?["includedUsageResetsAt"])
            ?? QuotaSnapshot.parseValidResetDate(from: json["billingCycleEnd"])

        let mainTitle = isWeeklyPeriod ? "周总额度" : "周期总额度"
        var windows: [QuotaWindow] = [
            QuotaWindow(
                label: mainTitle,
                remainingPercent: totalRem,
                resetsAt: resetsAt,
                isPrimary: true
            )
        ]

        let autoUsedOpt = Self.parseDouble(planUsage["autoPercentUsed"])
        let apiUsedOpt = Self.parseDouble(planUsage["apiPercentUsed"])
        // Only emit separate Auto / API pool rows when Cursor actually splits pools (avoids duplicate identical bars!)
        if let autoUsed = autoUsedOpt, (apiUsedOpt != nil || abs(autoUsed - usedPct) >= 0.25) {
            windows.append(QuotaWindow(
                label: "Auto / 主力模型池",
                remainingPercent: max(0, min(100, 100.0 - autoUsed)),
                resetsAt: resetsAt
            ))
        }
        if let apiUsed = apiUsedOpt {
            windows.append(QuotaWindow(
                label: "API / 独立模型池",
                remainingPercent: max(0, min(100, 100.0 - apiUsed)),
                resetsAt: resetsAt
            ))
        }

        let apiPlanName = planInfoDict?["planName"] as? String
        let isMerged = (planRoot?["isMerged"] as? Bool) ?? (auth.signUpType?.lowercased() == "grok")
        let resolvedPlan = Self.formatCursorPlan(rawPlan: apiPlanName ?? auth.membershipType, isMergedGrok: isMerged)
        let remaining = totalRem

        var subtitleParts: [String] = []
        if let msg = (json["displayMessage"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !msg.isEmpty {
            subtitleParts.append(msg)
        }
        if let spend = json["spendLimitUsage"] as? [String: Any] {
            let usedCents = Self.parseDouble(spend["individualUsed"]) ?? Self.parseDouble(spend["pooledUsed"])
            let limitCents = Self.parseDouble(spend["individualLimit"]) ?? Self.parseDouble(spend["pooledLimit"])
            if let u = usedCents, let l = limitCents, l > 0 {
                subtitleParts.append(String(format: "按量支出 $%.2f / $%.0f", u / 100.0, l / 100.0))
            }
        }
        if let bonus = Self.parseDouble(planUsage["remainingBonus"]), bonus > 0.5 {
            subtitleParts.append(String(format: "赠送额度剩 %.0f", bonus))
        }

        let brandName = AgentID.cursor.shortName
        return QuotaSnapshot(
            agentID: .cursor,
            remainingPercent: remaining,
            accountEmail: auth.email,
            planTier: resolvedPlan,
            primaryLabel: brandName,
            resetsAt: resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: "\(brandName) 本地账号"
        )
    }

    private static func refreshCursorAccessToken(refreshToken: String) async -> String? {
        guard let url = URL(string: "https://api2.cursor.sh/aiserver.v1.AuthService/RefreshToken") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5.5)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["refreshToken": refreshToken])

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = (json["accessToken"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return nil
        }
        return token
    }

    private static func postCursorRPC(endpoint: String, accessToken: String) async -> [String: Any]? {
        guard let url = URL(string: "https://api2.cursor.sh/\(endpoint)") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 6.5)
        req.httpMethod = "POST"
        req.httpBody = Data("{}".utf8)
        req.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("1", forHTTPHeaderField: "Connect-Protocol-Version")

        guard let (data, response) = try? await URLSession.shared.data(for: req),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }

    public static func formatCursorPlan(rawPlan: String?, isMergedGrok: Bool) -> String? {
        guard let raw = rawPlan?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let lower = raw.lowercased()
        if lower.contains("ultra") || lower.contains("heavy") || lower.contains("20x") {
            return "Ultra · 20x"
        }
        if lower.contains("pro_plus") || lower.contains("pro+") || lower.contains("proplus") || lower.contains("pro plus") || lower.contains("3x") {
            return "Pro+ · 3x"
        }
        if lower.contains("5x") {
            return "Pro · 5x"
        }
        if lower == "super" {
            return "Super"
        }
        if lower == "premium" {
            return isMergedGrok ? "Premium (xAI 互通)" : "Premium"
        }
        if lower == "pro" {
            return "Pro"
        }
        if lower.contains("business") || lower.contains("team") {
            return "Business"
        }
        if lower.contains("trial") {
            return "Pro Trial"
        }
        if lower == "free" || lower == "hobby" {
            return "Free"
        }
        return raw
    }

    private static func parseDouble(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }

    /// Returns ordered Electron `userData` folder names (`"Grok Build"` / `"Cursor"`) owned by the installed `.cursor` app.
    static func preferredUserDataFolderNames(
        installedAppURL: URL? = AgentID.cursor.installedAppURL
    ) -> [String] {
        var folderNames: [String] = []
        if let appURL = installedAppURL {
            let pkgURL = appURL.appendingPathComponent("Contents/Resources/app/package.json")
            if let data = try? Data(contentsOf: pkgURL),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let raw = (json["productName"] as? String) ?? (json["name"] as? String)
                if let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines),
                   ["Grok Build", "Cursor"].contains(trimmed) {
                    // Exact Electron userData directory declared by the installed app bundle
                    return [trimmed]
                }
            }
            let stem = appURL.deletingPathExtension().lastPathComponent.lowercased()
            if stem == "cursor" {
                folderNames = ["Cursor"]
            } else {
                folderNames = ["Grok Build", "Cursor"]
            }
        } else {
            folderNames = ["Grok Build", "Cursor"]
        }
        var seen = Set<String>()
        return folderNames.filter { seen.insert($0).inserted }
    }

    static func preferredGrokBuildSandDirectories(
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        installedAppURL: URL? = AgentID.cursor.installedAppURL
    ) -> [String] {
        let appSupport = "\(homePath)/Library/Application Support"
        return preferredUserDataFolderNames(installedAppURL: installedAppURL)
            .map { "\(appSupport)/\($0)/sand-client-persistence" }
    }

    static func readGrokBuildSandSnapshot(
        localAuth: CursorLocalAuth,
        isWorking: Bool,
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        installedAppURL: URL? = AgentID.cursor.installedAppURL,
        now: Date = Date()
    ) -> QuotaSnapshot? {
        let brandName = AgentID.cursorResolvedName(installedAppURL: installedAppURL)
        let ownDirs = preferredGrokBuildSandDirectories(homePath: homePath, installedAppURL: installedAppURL)
        guard let cache = GrokBotProvider.readSandPersistenceUsage(inDirectories: ownDirs, matchingEmailFrom: localAuth) else {
            return nil
        }

        // Reject expired weekly caches whose reset timestamp has already elapsed
        if let resetsAt = cache.resetsAt, resetsAt <= now {
            return nil
        }

        // Strict account continuity: if `state.vscdb` holds an active login, never return a `sand-client-persistence` blob from a different account!
        if localAuth.accessToken != nil {
            if let authSlot = localAuth.authId?.nilIfEmpty,
               let sandSlot = cache.activeSlot?.nilIfEmpty,
               authSlot != sandSlot {
                return nil
            }
            if let authEmail = localAuth.email?.lowercased().nilIfEmpty,
               let sandEmail = cache.email?.lowercased().nilIfEmpty,
               authEmail != sandEmail {
                return nil
            }
        }

        let updatedAt: Date = {
            if cache.readAtMs > 946_684_800_000 {
                return Date(timeIntervalSince1970: cache.readAtMs / 1000.0)
            }
            return now
        }()

        return QuotaSnapshot(
            agentID: .cursor,
            remainingPercent: cache.remainingPercent,
            accountEmail: cache.email ?? ((cache.activeSlot != nil && cache.activeSlot == localAuth.authId) ? localAuth.email : nil),
            planTier: cache.planTier,
            primaryLabel: "\(brandName) 周额度",
            resetsAt: cache.resetsAt,
            windows: [
                QuotaWindow(
                    label: "\(brandName) 周额度",
                    remainingPercent: cache.remainingPercent,
                    resetsAt: cache.resetsAt,
                    isPrimary: true
                )
            ],
            subtitle: String(format: "本周已用 %.1f%%", cache.usedPercent),
            isWorking: isWorking,
            sourceDescription: "\(brandName) 本地缓存",
            updatedAt: updatedAt
        )
    }

    public static func readLocalAuthState(
        homePath: String = FileManager.default.homeDirectoryForCurrentUser.path,
        installedAppURL: URL? = AgentID.cursor.installedAppURL
    ) -> CursorLocalAuth {
        let empty = CursorLocalAuth(accessToken: nil, refreshToken: nil, email: nil, membershipType: nil, signUpType: nil, authId: nil, displayName: nil)
        let folderOrder = preferredUserDataFolderNames(installedAppURL: installedAppURL)
        let dbCandidates = folderOrder.map { "\(homePath)/Library/Application Support/\($0)/User/globalStorage/state.vscdb" }

        // Strictly respect installed app ownership order first (never let an older sibling app's DB mtime override the active app's token)
        var fallbackParsed: CursorLocalAuth? = nil
        for dbPath in dbCandidates where FileManager.default.fileExists(atPath: dbPath) {
            if let parsed = readSingleStateDB(dbPath: dbPath) {
                if parsed.accessToken != nil {
                    return parsed
                }
                if fallbackParsed == nil {
                    fallbackParsed = parsed
                }
            }
        }
        return fallbackParsed ?? empty
    }

    private static func readSingleStateDB(dbPath: String) -> CursorLocalAuth? {
        let sql = """
        SELECT key, value FROM ItemTable WHERE key IN (
            'cursorAuth/accessToken',
            'cursorAuth/refreshToken',
            'cursorAuth/cachedEmail',
            'cursorAuth/stripeMembershipType',
            'cursorAuth/cachedSignUpType',
            'cursorAuth/stripeMembershipAuthId',
            'cursorAuth/cachedScopedProfile'
        );
        """

        // Standard read-only open first; fallback to immutable URI if Cursor/Grok Build closed leaving an unindexed -wal file!
        let map = querySQLiteKeyValues(dbPath: dbPath, sql: sql, immutable: false)
            ?? querySQLiteKeyValues(dbPath: dbPath, sql: sql, immutable: true)
        guard let map, !map.isEmpty else {
            return nil
        }

        var displayName: String? = nil
        var profileAuthId: String? = nil
        if let profStr = map["cursorAuth/cachedScopedProfile"],
           let profData = profStr.data(using: .utf8),
           let profJson = try? JSONSerialization.jsonObject(with: profData) as? [String: Any] {
            displayName = profJson["displayName"] as? String
            profileAuthId = profJson["authId"] as? String
        }

        let rawAccess = map["cursorAuth/accessToken"]?.nilIfEmpty
        let rawRefresh = map["cursorAuth/refreshToken"]?.nilIfEmpty
        let allowInteractive = ProviderRefreshContext.allowInteractiveKeychain

        return CursorLocalAuth(
            accessToken: rawAccess.map { Self.decryptSafeStorageTokenIfNeeded($0, allowInteractiveKeychain: allowInteractive) ?? $0 },
            refreshToken: rawRefresh.map { Self.decryptSafeStorageTokenIfNeeded($0, allowInteractiveKeychain: allowInteractive) ?? $0 },
            email: map["cursorAuth/cachedEmail"]?.nilIfEmpty,
            membershipType: map["cursorAuth/stripeMembershipType"]?.nilIfEmpty,
            signUpType: map["cursorAuth/cachedSignUpType"]?.nilIfEmpty,
            authId: map["cursorAuth/stripeMembershipAuthId"]?.nilIfEmpty ?? profileAuthId,
            displayName: displayName?.nilIfEmpty
        )
    }

    // MARK: - Cursor / Grok Build v3.33+ `cursor-safe-storage:v1:` Decryption

    static let safeStoragePrefix = "cursor-safe-storage:v1:"

    private final class SafeStorageKeyCache: @unchecked Sendable {
        static let shared = SafeStorageKeyCache()
        private let lock = NSLock()
        private let keychainQueue = DispatchQueue(label: "com.agentgauge.cursor.safestorage.keychain")
        private var cachedKey: Data?
        private var deniedAt: Date?

        func derivedKey(allowInteractive: Bool) -> Data? {
            lock.lock()
            if let key = cachedKey {
                lock.unlock()
                return key
            }
            if !allowInteractive, let deniedAt, Date().timeIntervalSince(deniedAt) < 120.0 {
                lock.unlock()
                return nil
            }
            lock.unlock()

            return keychainQueue.sync {
                lock.lock()
                if let key = cachedKey {
                    lock.unlock()
                    return key
                }
                if !allowInteractive, let deniedAt, Date().timeIntervalSince(deniedAt) < 120.0 {
                    lock.unlock()
                    return nil
                }
                lock.unlock()

                for service in ["Cursor Safe Storage", "Grok Build Safe Storage"] {
                    if let password = Self.queryKeychainPassword(service: service, allowInteractive: allowInteractive),
                       let key = BrowserCookieImporter.deriveChromiumKey(safeStoragePassword: password) {
                        lock.lock()
                        cachedKey = key
                        deniedAt = nil
                        lock.unlock()
                        return key
                    }
                }

                lock.lock()
                deniedAt = Date()
                lock.unlock()
                return nil
            }
        }

        private static func queryKeychainPassword(service: String, allowInteractive: Bool) -> String? {
            var query: [CFString: Any] = [
                kSecClass: kSecClassGenericPassword,
                kSecAttrService: service,
                kSecMatchLimit: kSecMatchLimitOne,
                kSecReturnData: true
            ]
            if !allowInteractive {
                let ctx = LAContext()
                ctx.interactionNotAllowed = true
                query[kSecUseAuthenticationContext] = ctx
            }
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            guard status == errSecSuccess,
                  let data = item as? Data,
                  let raw = String(data: data, encoding: .utf8) else {
                return nil
            }
            let cleaned = raw.trimmingCharacters(in: .newlines)
            return cleaned.isEmpty ? nil : cleaned
        }
    }

    /// Decrypts Cursor / Grok Build `cursor-safe-storage:v1:<base64>` Electron `safeStorage` tokens.
    /// Plaintext JWTs (without the prefix) pass through unchanged.
    static func decryptSafeStorageTokenIfNeeded(_ rawValue: String, allowInteractiveKeychain: Bool = false) -> String? {
        guard rawValue.hasPrefix(safeStoragePrefix) else {
            return rawValue
        }
        guard let derivedKey = SafeStorageKeyCache.shared.derivedKey(allowInteractive: allowInteractiveKeychain) else {
            return nil
        }
        return decryptSafeStorageToken(rawValue, derivedKey: derivedKey)
    }

    /// Pure decryption helper (testable without touching Keychain).
    static func decryptSafeStorageToken(_ rawValue: String, derivedKey: Data) -> String? {
        guard rawValue.hasPrefix(safeStoragePrefix) else {
            return rawValue
        }
        let b64 = String(rawValue.dropFirst(safeStoragePrefix.count))
        guard let payload = Data(base64Encoded: b64),
              derivedKey.count == kCCKeySizeAES128,
              payload.count > 3,
              payload.prefix(3) == Data([0x76, 0x31, 0x30]) else { // "v10"
            return nil
        }

        let ciphertext = Data(payload.dropFirst(3))
        guard !ciphertext.isEmpty, ciphertext.count % kCCBlockSizeAES128 == 0 else {
            return nil
        }

        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128) // 16 ASCII spaces
        var outBuffer = [UInt8](repeating: 0, count: ciphertext.count + kCCBlockSizeAES128)
        var decryptedCount: size_t = 0

        let status = derivedKey.withUnsafeBytes { keyPtr in
            ciphertext.withUnsafeBytes { cipherPtr in
                CCCrypt(
                    CCOperation(kCCDecrypt),
                    CCAlgorithm(kCCAlgorithmAES128),
                    CCOptions(kCCOptionPKCS7Padding),
                    keyPtr.baseAddress,
                    kCCKeySizeAES128,
                    iv,
                    cipherPtr.baseAddress,
                    ciphertext.count,
                    &outBuffer,
                    outBuffer.count,
                    &decryptedCount
                )
            }
        }
        guard status == kCCSuccess else { return nil }
        let plaintext = String(data: Data(outBuffer.prefix(decryptedCount)), encoding: .utf8)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return plaintext?.nilIfEmpty
    }

    static func querySQLiteKeyValues(dbPath: String, sql: String, immutable: Bool) -> [String: String]? {
        var db: OpaquePointer?
        let openRC: Int32
        if immutable {
            var allowed = CharacterSet.urlPathAllowed
            allowed.remove(charactersIn: "?#")
            guard let encoded = dbPath.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            let uri = "file:\(encoded)?immutable=1"
            openRC = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI | SQLITE_OPEN_NOMUTEX, nil)
        } else {
            openRC = sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil)
        }
        guard openRC == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        sqlite3_busy_timeout(db, 1500)
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        var map: [String: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let kPtr = sqlite3_column_text(stmt, 0),
               let vPtr = sqlite3_column_text(stmt, 1) {
                map[String(cString: kPtr)] = String(cString: vPtr).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return map
    }

    static func checkIsWorking() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = [
            "\(home)/Library/Application Support/Grok Build/User/globalStorage/conversation-search.db",
            "\(home)/Library/Application Support/Grok Build/DIPS-wal",
            "\(home)/Library/Application Support/Cursor/User/globalStorage/conversation-search.db"
        ]
        let now = Date()
        for path in paths {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: path),
               let mtime = attrs[.modificationDate] as? Date,
               now.timeIntervalSince(mtime) < 8.0 {
                return true
            }
        }
        return false
    }
}
