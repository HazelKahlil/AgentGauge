import Foundation

// MARK: - 1. Gemini CLI Provider (`.geminicli` — Strictly Isolated from Consumer `.gemini` & `.antigravity`!)

public struct GeminiCLIProvider: UsageProvider {
    public let agentID: AgentID = .geminicli
    private static let loadCodeAssistURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!
    private static let retrieveQuotaURL = URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return await Self.fetch(homeDirectory: home)
    }

    public static func fetch(homeDirectory: URL, now: Date = Date()) async -> QuotaSnapshot {
        let geminiDir = homeDirectory.appendingPathComponent(".gemini", isDirectory: true)

        // Respect Gemini CLI auth mode: API-key or Vertex AI users do not have a Google OAuth quota.
        if let settingsData = try? Data(contentsOf: geminiDir.appendingPathComponent("settings.json")),
           !usesGoogleLogin(settingsData) {
            return ProviderHTTPClient.unavailable(
                .geminicli,
                message: "Gemini CLI 当前使用 API Key / Vertex 模式，无 Google 订阅限额",
                source: "Gemini CLI"
            )
        }

        guard let credsData = try? Data(contentsOf: geminiDir.appendingPathComponent("oauth_creds.json")) else {
            return ProviderHTTPClient.unavailable(
                .geminicli,
                message: "未找到 ~/.gemini/oauth_creds.json，请在终端运行 `gemini` 登录 Google 账号",
                source: "Gemini CLI"
            )
        }

        let token: String
        switch extractAccessToken(from: credsData, now: now) {
        case .success(let t): token = t
        case .failure(let err):
            return ProviderHTTPClient.unavailable(.geminicli, message: err.message, source: "Gemini CLI")
        }

        // 1) Best-effort `loadCodeAssist` for project ID & tier name
        var projectID: String?
        var planTier: String?
        let assistReq = ProviderHTTPClient.makeRequest(
            url: loadCodeAssistURL,
            method: "POST",
            bearer: token,
            jsonBody: ["metadata": ["ideType": "GEMINI_CLI", "pluginType": "GEMINI"]]
        )
        if case .success(let resp) = await ProviderHTTPClient.send(assistReq, requestSecrets: [token]) {
            if resp.statusCode == 401 {
                return ProviderHTTPClient.unavailable(.geminicli, message: "Gemini CLI OAuth 令牌已过期，请运行一次 `gemini` 自动续期", source: "Gemini CLI")
            }
            if (200..<300).contains(resp.statusCode), let obj = resp.jsonObject {
                if let p = obj["cloudaicompanionProject"] as? String, !p.isEmpty {
                    projectID = p
                } else if let pDict = obj["cloudaicompanionProject"] as? [String: Any] {
                    projectID = ProviderHTTPClient.firstString(pDict, keys: ["id", "projectId"])
                }
                planTier = ProviderHTTPClient.dict(obj, "paidTier").flatMap { ProviderHTTPClient.stringValue($0["name"]) }
                    ?? ProviderHTTPClient.dict(obj, "currentTier").flatMap { ProviderHTTPClient.stringValue($0["name"]) }
            }
        }

        // 2) `retrieveUserQuota`
        let body: [String: Any] = projectID.map { ["project": $0] } ?? [:]
        let quotaReq = ProviderHTTPClient.makeRequest(url: retrieveQuotaURL, method: "POST", bearer: token, jsonBody: body)
        switch await ProviderHTTPClient.send(quotaReq, requestSecrets: [token]) {
        case .failure(let err):
            return ProviderHTTPClient.unavailable(.geminicli, message: "连接 Gemini CLI 配额接口失败：\(err.localizedDescription)", source: "Gemini CLI")
        case .success(let resp):
            if resp.statusCode == 401 {
                return ProviderHTTPClient.unavailable(.geminicli, message: "Gemini CLI 登录已过期，请重新运行 `gemini`", source: "Gemini CLI")
            }
            if resp.statusCode == 403 {
                let text = resp.utf8Text.lowercased()
                if text.contains("unsupported_client") || text.contains("ineligibletiererror") {
                    return ProviderHTTPClient.unavailable(.geminicli, message: "该 Google 账号套餐暂不支持 Gemini CLI 额度查询", source: "Gemini CLI")
                }
                return ProviderHTTPClient.authRejected(.geminicli, isAPIKey: false, statusCode: 403)
            }
            guard (200..<300).contains(resp.statusCode) else {
                return ProviderHTTPClient.unavailable(.geminicli, message: "Gemini CLI 接口返回 HTTP \(resp.statusCode)", source: "Gemini CLI")
            }
            return Self.parseQuotaResponse(resp.data, planTier: planTier)
        }
    }

    public static func usesGoogleLogin(_ settingsData: Data) -> Bool {
        guard let json = (try? JSONSerialization.jsonObject(with: settingsData)) as? [String: Any] else { return true }
        let selected = ProviderHTTPClient.dict(json, "security", "auth")?["selectedType"] as? String
            ?? json["selectedAuthType"] as? String
        return !["gemini-api-key", "api-key", "vertex-ai"].contains(selected ?? "")
    }

    public struct TokenError: Error, Equatable, Sendable {
        public let message: String
        public init(_ message: String) { self.message = message }
    }

    public static func extractAccessToken(from data: Data, now: Date = Date()) -> Result<String, TokenError> {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = ProviderHTTPClient.stringValue(json["access_token"]) else {
            return .failure(TokenError("~/.gemini/oauth_creds.json 缺少 access_token，请运行 `gemini` 重新登录"))
        }
        if let expMs = ProviderHTTPClient.doubleValue(json["expiry_date"]),
           Date(timeIntervalSince1970: expMs / 1000.0) <= now {
            return .failure(TokenError("Gemini CLI OAuth 令牌已过期，请运行一次 `gemini` 刷新会话"))
        }
        return .success(token)
    }

    public static func parseQuotaResponse(_ data: Data, planTier: String? = nil) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let buckets = root["buckets"] as? [[String: Any]] else {
            return ProviderHTTPClient.unavailable(.geminicli, message: "Gemini CLI 配额响应无法解析", source: "Gemini CLI")
        }

        // Keep lowest remaining fraction per model ID
        var leastByModel: [String: (remaining: Double, reset: Date?)] = [:]
        for b in buckets {
            guard let model = ProviderHTTPClient.stringValue(b["modelId"]),
                  let frac = ProviderHTTPClient.doubleValue(b["remainingFraction"]),
                  (0...1).contains(frac) else { continue }
            let reset = QuotaSnapshot.parseValidResetDate(from: b["resetTime"])
            if let existing = leastByModel[model], existing.remaining <= frac { continue }
            leastByModel[model] = (frac, reset)
        }

        let windows = leastByModel.keys.sorted().compactMap { model -> QuotaWindow? in
            guard let entry = leastByModel[model] else { return nil }
            let pct = entry.remaining * 100.0
            return QuotaWindow(
                label: model,
                remainingPercent: pct,
                resetsAt: entry.reset,
                isPrimary: false,
                windowSeconds: 86_400,
                reportsLength: false,
                isExhausted: pct <= 0.05
            )
        }

        guard !windows.isEmpty else {
            return ProviderHTTPClient.unavailable(.geminicli, message: "Gemini CLI 未返回模型限额桶", source: "Gemini CLI")
        }
        let bottleneck = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .geminicli,
            remainingPercent: bottleneck.remainingPercent,
            planTier: planTier ?? "Gemini CLI",
            primaryLabel: bottleneck.label,
            resetsAt: bottleneck.resetsAt,
            windows: windows,
            sourceDescription: "Gemini CLI (cloudcode-pa)"
        )
    }
}

// MARK: - 2. Grok CLI Provider (`.grokcli` — Strictly Isolated from `.grok` & `.grokbot`!)

public struct GrokCLIProvider: UsageProvider {
    public let agentID: AgentID = .grokcli
    private static let billingURL = URL(string: "https://cli-chat-proxy.grok.com/v1/billing?format=credits")!
    private static let settingsURL = URL(string: "https://cli-chat-proxy.grok.com/v1/settings")!

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let authURL = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok/auth.json")
        guard let data = try? Data(contentsOf: authURL),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let token = ProviderHTTPClient.firstString(json, keys: ["access_token", "accessToken", "token", "bearer_token"]) else {
            return ProviderHTTPClient.unavailable(
                .grokcli,
                message: "未找到 ~/.grok/auth.json，请在终端运行 `grok` 完成 CLI 登录",
                source: "Grok CLI"
            )
        }

        async let bRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: Self.billingURL, bearer: token), requestSecrets: [token])
        async let sRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: Self.settingsURL, bearer: token), requestSecrets: [token])
        let (billing, settings) = await (bRes, sRes)

        guard case .success(let bResp) = billing else {
            return ProviderHTTPClient.unavailable(.grokcli, message: "无法连接 cli-chat-proxy.grok.com", source: "Grok CLI")
        }
        if bResp.statusCode == 401 || bResp.statusCode == 403 {
            return ProviderHTTPClient.unavailable(.grokcli, message: "Grok CLI 会话已过期，请重新运行 `grok` 登录", source: "Grok CLI")
        }
        guard (200..<300).contains(bResp.statusCode) else {
            return ProviderHTTPClient.unavailable(.grokcli, message: "Grok CLI 返回 HTTP \(bResp.statusCode)", source: "Grok CLI")
        }

        let tier: String? = {
            if case .success(let sResp) = settings, (200..<300).contains(sResp.statusCode),
               let obj = sResp.jsonObject {
                return ProviderHTTPClient.firstString(obj, keys: ["subscription_tier_display", "subscriptionTierDisplay", "tier"])
            }
            return nil
        }()

        return Self.parseBillingResponse(bResp.data, tierDisplay: tier)
    }

    public static func parseBillingResponse(_ data: Data, tierDisplay: String? = nil) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.grokcli, message: "Grok CLI 账单响应无法解析", source: "Grok CLI")
        }
        let cfg = (root["config"] as? [String: Any]) ?? root
        let period = cfg["currentPeriod"] as? [String: Any]
        let reset = QuotaSnapshot.parseValidResetDate(from: period?["end"] ?? cfg["billingPeriodEnd"])
        let start = QuotaSnapshot.parseValidResetDate(from: period?["start"] ?? cfg["billingPeriodStart"])

        // `creditUsagePercent` is 0...100 USED (omitted when 0!)
        let usedPct = ProviderHTTPClient.firstDouble(cfg, keys: ["creditUsagePercent", "credit_usage_percent"]) ?? 0.0
        let remainingPct = max(0, min(100, 100.0 - usedPct))
        let windowSecs: Int? = (start != nil && reset != nil) ? Int(max(0, reset!.timeIntervalSince(start!))) : nil

        let win = QuotaWindow(
            label: "Grok CLI 周期积分",
            remainingPercent: remainingPct,
            resetsAt: reset,
            isPrimary: true,
            windowSeconds: windowSecs,
            reportsLength: (windowSecs ?? 0) > 0,
            isExhausted: remainingPct <= 0.05
        )
        return QuotaSnapshot(
            agentID: .grokcli,
            remainingPercent: remainingPct,
            planTier: tierDisplay ?? "Grok CLI",
            primaryLabel: win.label,
            resetsAt: reset,
            windows: [win],
            sourceDescription: "Grok CLI Proxy"
        )
    }
}

// MARK: - 3. JetBrains AI Local XML Provider (`.jetbrainsai`, `.intellij`, `.pycharm`, `.webstorm`)

public struct JetBrainsAIProvider: LocalQuotaSource {
    public let agentID: AgentID

    public init(agentID: AgentID) {
        self.agentID = agentID
    }

    private var preferredFolderPrefixes: [String] {
        switch agentID {
        case .intellij: return ["IntelliJIdea", "IdeaIC"]
        case .pycharm: return ["PyCharm", "PyCharmCE"]
        case .webstorm: return ["WebStorm"]
        default: return []
        }
    }

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(agentID)
        let home = FileManager.default.homeDirectoryForCurrentUser
        let snap = await Task.detached(priority: .utility) {
            Self.readNewestQuotaXML(
                for: agentID,
                preferredPrefixes: preferredFolderPrefixes,
                homeDirectory: home,
                isWorking: isWorking
            )
        }.value

        if let snap { return snap }
        if agentID == .jetbrainsai {
            return ProviderHTTPClient.unavailable(
                .jetbrainsai,
                message: "未找到 JetBrains AI 本地配额文件（请先在 IDE 内登录 JetBrains AI Assistant）",
                source: "JetBrains AI XML",
                isWorking: isWorking
            )
        }
        return nil // Existing IDEA/PyCharm/WebStorm can still fall back to WebSessionQuota
    }

    public static func readNewestQuotaXML(
        for agentID: AgentID,
        preferredPrefixes: [String] = [],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        isWorking: Bool = false
    ) -> QuotaSnapshot? {
        let fm = FileManager.default
        let appSupport = homeDirectory.appendingPathComponent("Library/Application Support", isDirectory: true)
        var candidates: [(url: URL, mtime: Date, isPreferred: Bool, ideName: String)] = []

        for vendor in ["JetBrains", "Google"] {
            let vendorDir = appSupport.appendingPathComponent(vendor, isDirectory: true)
            guard let children = try? fm.contentsOfDirectory(at: vendorDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for ideDir in children {
                let xmlURL = ideDir.appendingPathComponent("options/AIAssistantQuotaManager2.xml")
                guard fm.fileExists(atPath: xmlURL.path),
                      let attrs = try? fm.attributesOfItem(atPath: xmlURL.path),
                      let mtime = attrs[.modificationDate] as? Date else { continue }
                let folderName = ideDir.lastPathComponent
                let preferred = !preferredPrefixes.isEmpty && preferredPrefixes.contains(where: { folderName.hasPrefix($0) })
                candidates.append((xmlURL, mtime, preferred, folderName))
            }
        }

        candidates.sort { lhs, rhs in
            if lhs.isPreferred != rhs.isPreferred { return lhs.isPreferred }
            return lhs.mtime > rhs.mtime
        }

        for item in candidates {
            if let data = try? Data(contentsOf: item.url),
               let snap = parseQuotaXML(data, agentID: agentID, ideFolderName: item.ideName, isWorking: isWorking) {
                return snap
            }
        }
        return nil
    }

    public static func parseQuotaXML(
        _ data: Data,
        agentID: AgentID,
        ideFolderName: String = "JetBrains IDE",
        isWorking: Bool = false
    ) -> QuotaSnapshot? {
        guard let doc = try? XMLDocument(data: data, options: []) else { return nil }
        guard let options = try? doc.nodes(forXPath: "//option") as? [XMLElement] else { return nil }

        var quotaInfoRaw: String?
        var nextRefillRaw: String?
        for opt in options {
            let name = opt.attribute(forName: "name")?.stringValue
            let val = opt.attribute(forName: "value")?.stringValue
            if name == "quotaInfo" { quotaInfoRaw = val }
            if name == "nextRefill" { nextRefillRaw = val }
        }

        guard let quotaInfoRaw,
              let quotaObj = (try? JSONSerialization.jsonObject(with: Data(quotaInfoRaw.utf8))) as? [String: Any] else {
            return nil
        }

        let planType = ProviderHTTPClient.firstString(quotaObj, keys: ["type", "planType"]) ?? "JetBrains AI"
        let current = ProviderHTTPClient.doubleValue(quotaObj["current"]) ?? 0
        let maximum = ProviderHTTPClient.doubleValue(quotaObj["maximum"]) ?? 0

        var resetDate: Date?
        var durationSeconds: Int?
        if let nextRefillRaw,
           let refillObj = (try? JSONSerialization.jsonObject(with: Data(nextRefillRaw.utf8))) as? [String: Any] {
            resetDate = QuotaSnapshot.parseValidResetDate(from: refillObj["next"])
            if let dur = ProviderHTTPClient.dict(refillObj, "tariff")?["duration"] as? String {
                durationSeconds = parseISO8601DurationSeconds(dur)
            }
        }
        if resetDate == nil {
            resetDate = QuotaSnapshot.parseValidResetDate(from: quotaObj["until"])
        }

        var windows: [QuotaWindow] = []
        var creditsRem: Int?
        var creditsTot: Int?
        var subtitleParts: [String] = []

        if maximum > 0 {
            let rem = max(0, maximum - current)
            let pct = ProviderHTTPClient.remainingPercent(used: current, limit: maximum)
            creditsRem = Int(rem.rounded())
            creditsTot = Int(maximum.rounded())
            windows.append(QuotaWindow(
                label: "AI Credits",
                remainingPercent: pct,
                resetsAt: resetDate,
                isPrimary: true,
                windowSeconds: durationSeconds,
                reportsLength: (durationSeconds ?? 0) > 0 && (durationSeconds ?? 0) <= 14 * 86_400,
                isExhausted: rem <= 0
            ))
            subtitleParts.append("剩 \(ProviderHTTPClient.formatCompactNumber(rem))/\(ProviderHTTPClient.formatCompactNumber(maximum))")
        }

        if let topUp = quotaObj["topUpQuota"] as? [String: Any],
           let tMax = ProviderHTTPClient.doubleValue(topUp["maximum"]), tMax > 0 {
            let tCur = ProviderHTTPClient.doubleValue(topUp["current"]) ?? 0
            let pct = ProviderHTTPClient.remainingPercent(used: tCur, limit: tMax)
            windows.append(QuotaWindow(
                label: "加量包 Credits",
                remainingPercent: pct,
                resetsAt: QuotaSnapshot.parseValidResetDate(from: topUp["until"]),
                isPrimary: windows.isEmpty,
                isExhausted: tCur >= tMax
            ))
        }

        guard let primary = windows.first else { return nil }
        return QuotaSnapshot(
            agentID: agentID,
            remainingPercent: primary.remainingPercent,
            creditsRemaining: creditsRem,
            creditsTotal: creditsTot,
            planTier: planType,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? ideFolderName : subtitleParts.joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: "\(ideFolderName) 本地配额"
        )
    }

    public static func parseISO8601DurationSeconds(_ raw: String) -> Int? {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard s.hasPrefix("PT") || s.hasPrefix("P") else { return nil }
        let pattern = #"P(?:(\d+)D)?(?:T(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        func num(_ idx: Int) -> Int {
            guard match.range(at: idx).location != NSNotFound,
                  let r = Range(match.range(at: idx), in: s) else { return 0 }
            return Int(s[r]) ?? 0
        }
        let total = num(1) * 86_400 + num(2) * 3600 + num(3) * 60 + num(4)
        return total > 0 ? total : nil
    }
}

// MARK: - 4. OpenCode Go Provider (`.opencodego`)

public struct OpenCodeGoProvider: UsageProvider {
    public let agentID: AgentID = .opencodego
    private static let apiUsageURL = URL(string: "https://opencode.ai/zen/go/v1/usage")!
    private static let consoleStatusURL = URL(string: "https://opencode.ai/console/api/go/status")!

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let isWorking = await CopilotProvider.isAppRunning(.opencodego)

        if let key = resolveAPIKey() {
            let req = ProviderHTTPClient.makeRequest(url: Self.apiUsageURL, bearer: key)
            switch await ProviderHTTPClient.send(req, requestSecrets: [key]) {
            case .success(let resp) where (200..<300).contains(resp.statusCode):
                if let snap = Self.parseUsageResponse(resp.data, source: "OpenCode Go API", isWorking: isWorking) {
                    return snap
                }
            case .success(let resp) where resp.statusCode == 401 || resp.statusCode == 403:
                return ProviderHTTPClient.authRejected(.opencodego, isAPIKey: true, statusCode: resp.statusCode)
            default:
                break
            }
        }

        // Console browser-session fallback
        if let cookieInfo = await ProviderHTTPClient.resolveCookieHeader(
            for: .opencodego,
            url: Self.consoleStatusURL,
            domainSuffixes: ["opencode.ai"],
            requestHosts: ["opencode.ai"]
        ) {
            let req = ProviderHTTPClient.makeRequest(url: Self.consoleStatusURL, cookie: cookieInfo.header)
            if case .success(let resp) = await ProviderHTTPClient.send(req, requestSecrets: [cookieInfo.header]),
               (200..<300).contains(resp.statusCode),
               let snap = Self.parseUsageResponse(resp.data, source: "OpenCode Console", isWorking: isWorking) {
                return snap
            }
        }

        return ProviderHTTPClient.unavailable(
            .opencodego,
            message: "未找到 OpenCode Go 凭据（读取 ~/.local/share/opencode/auth.json、API Key 或浏览器会话）",
            source: "OpenCode Go",
            requiresWebLogin: true,
            isWorking: isWorking
        )
    }

    private func resolveAPIKey() -> String? {
        if let saved = ProviderCredentialStore.shared.apiKey(for: .opencodego) { return saved }
        let authPath = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/opencode/auth.json")
        if let data = try? Data(contentsOf: authPath),
           let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            for k in ["opencode-go", "opencode", "zen"] {
                if let block = root[k] as? [String: Any],
                   let tok = ProviderHTTPClient.firstString(block, keys: ["key", "apiKey", "token", "access"]) {
                    return tok
                }
            }
        }
        return nil
    }

    public static func parseUsageResponse(_ data: Data, source: String, isWorking: Bool = false) -> QuotaSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let meters = (root["meters"] as? [String: Any]) ?? (ProviderHTTPClient.dict(root, "usage") ?? root)
        let defs: [(keys: [String], label: String, secs: Int, reports: Bool)] = [
            (["fiveHour", "five_hour", "5h"], "5 小时窗口", 5 * 3600, true),
            (["week", "weekly", "7d"], "每周额度", 7 * 86_400, true),
            (["month", "monthly"], "月度额度", 30 * 86_400, false)
        ]

        var windows: [QuotaWindow] = []
        for def in defs {
            for key in def.keys {
                guard let m = meters[key] as? [String: Any] else { continue }
                let reset = QuotaSnapshot.parseValidResetDate(from: m["resetsAt"] ?? m["resets_at"] ?? m["resetAt"])
                var remPct: Double?
                if let limit = ProviderHTTPClient.firstDouble(m, keys: ["limitMicroCents", "limit_micro_cents", "limit"]),
                   limit > 0,
                   let used = ProviderHTTPClient.firstDouble(m, keys: ["usedMicroCents", "used_micro_cents", "used"]) {
                    remPct = ProviderHTTPClient.remainingPercent(used: used, limit: limit)
                } else if let usedPct = ProviderHTTPClient.firstDouble(m, keys: ["usedPercent", "used_percent", "usagePercent"]) {
                    remPct = max(0, min(100, 100.0 - usedPct))
                } else if let rPct = ProviderHTTPClient.firstDouble(m, keys: ["remainingPercent", "remaining_percent"]) {
                    remPct = max(0, min(100, rPct))
                }
                if let remPct {
                    windows.append(QuotaWindow(
                        label: def.label,
                        remainingPercent: remPct,
                        resetsAt: reset,
                        isPrimary: windows.isEmpty,
                        windowSeconds: def.secs,
                        reportsLength: def.reports,
                        isExhausted: remPct <= 0.05
                    ))
                    break
                }
            }
        }
        guard !windows.isEmpty else { return nil }
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .opencodego,
            remainingPercent: primary.remainingPercent,
            planTier: ProviderHTTPClient.firstString(root, keys: ["plan", "tier"]) ?? "OpenCode Go",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            isWorking: isWorking,
            sourceDescription: source
        )
    }
}

// MARK: - 5. Command Code Provider (`.commandcode`)

public struct CommandCodeProvider: UsageProvider {
    public let agentID: AgentID = .commandcode

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        guard let token = resolveToken() else {
            return ProviderHTTPClient.unavailable(
                .commandcode,
                message: "未检测到 ~/.commandcode/auth.json，请在终端登录 Command Code 或填入 Token",
                source: "Command Code"
            )
        }

        let whoamiURL = URL(string: "https://api.commandcode.ai/alpha/whoami?limits=1")!
        let creditsURL = URL(string: "https://api.commandcode.ai/alpha/billing/credits")!
        let subsURL = URL(string: "https://api.commandcode.ai/alpha/billing/subscriptions")!

        async let wRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: whoamiURL, bearer: token), requestSecrets: [token])
        async let cRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: creditsURL, bearer: token), requestSecrets: [token])
        async let sRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: subsURL, bearer: token), requestSecrets: [token])
        let (w, c, s) = await (wRes, cRes, sRes)

        for res in [w, c, s] {
            if case .success(let resp) = res, resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.commandcode, isAPIKey: true, statusCode: resp.statusCode)
            }
        }

        let wObj = (try? w.get())?.jsonObject
        let cObj = (try? c.get())?.jsonObject
        let sObj = (try? s.get())?.jsonObject

        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []
        let planName = sObj.flatMap { ProviderHTTPClient.firstString($0, keys: ["planName", "plan", "tier", "status"]) }
        let handle = wObj.flatMap { ProviderHTTPClient.firstString($0, keys: ["email", "login", "username"]) }

        if let limits = (wObj?["spendLimits"] as? [[String: Any]]) ?? (wObj?["spend_limits"] as? [[String: Any]]) {
            for item in limits {
                guard let limit = ProviderHTTPClient.doubleValue(item["limit"]), limit > 0 else { continue }
                let spent = ProviderHTTPClient.doubleValue(item["spent"]) ?? 0
                let label = ProviderHTTPClient.firstString(item, keys: ["modelLabel", "model", "scope"]) ?? "限额"
                let reset = QuotaSnapshot.parseValidResetDate(from: item["resetAt"] ?? item["reset_at"])
                let pct = ProviderHTTPClient.remainingPercent(used: spent, limit: limit)
                windows.append(QuotaWindow(
                    label: label,
                    remainingPercent: pct,
                    resetsAt: reset,
                    isPrimary: windows.isEmpty,
                    isExhausted: (ProviderHTTPClient.boolValue(item["exceeded"]) ?? false) || spent >= limit
                ))
            }
        }

        if let cObj,
           let balance = ProviderHTTPClient.firstDouble(cObj, keys: ["balance", "remaining", "credits", "availableCredits"]) {
            if windows.isEmpty {
                return ProviderHTTPClient.currencySnapshot(
                    agentID: .commandcode,
                    planTier: planName ?? "Command Code",
                    windowLabel: "Command Code 可用余额",
                    currency: "USD",
                    balance: balance,
                    accountEmail: handle,
                    sourceDescription: "Command Code API"
                )
            } else {
                subtitleParts.append(String(format: "余额 $%.2f", balance))
            }
        }

        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.commandcode, message: "未返回有效额度或余额信息", source: "Command Code API")
        }
        return QuotaSnapshot(
            agentID: .commandcode,
            remainingPercent: primary.remainingPercent,
            accountEmail: handle,
            planTier: planName ?? "Command Code",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            sourceDescription: "Command Code API"
        )
    }

    private func resolveToken() -> String? {
        if let saved = ProviderCredentialStore.shared.apiKey(for: .commandcode) { return saved }
        let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".commandcode/auth.json")
        if let data = try? Data(contentsOf: path),
           let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
            return ProviderHTTPClient.firstString(obj, keys: ["accessToken", "access_token", "token", "apiKey"])
        }
        return nil
    }
}

// MARK: - 6. Ollama Cloud Provider (`.ollamacloud`: HTML XMLDocument parser on ollama.com/settings)

public struct OllamaCloudProvider: UsageProvider {
    public let agentID: AgentID = .ollamacloud
    private static let settingsURL = URL(string: "https://ollama.com/settings")!

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let isWorking = await CopilotProvider.isAppRunning(.ollamacloud)
        guard let cookieInfo = await ProviderHTTPClient.resolveCookieHeader(
            for: .ollamacloud,
            url: Self.settingsURL,
            domainSuffixes: ["ollama.com"],
            requestHosts: ["ollama.com"]
        ) else {
            return ProviderHTTPClient.unavailable(
                .ollamacloud,
                message: "请在默认浏览器登录 ollama.com 后点击「登录同步」或粘贴 Cookie",
                source: "Ollama Cloud",
                requiresWebLogin: true,
                isWorking: isWorking
            )
        }

        let req = ProviderHTTPClient.makeRequest(
            url: Self.settingsURL,
            cookie: cookieInfo.header,
            extraHeaders: [
                "Accept": "text/html,application/xhtml+xml",
                "User-Agent": ProviderHTTPClient.standardBrowserUserAgent
            ]
        )

        switch await ProviderHTTPClient.send(req, requestSecrets: [cookieInfo.header]) {
        case .failure(let err):
            return ProviderHTTPClient.unavailable(.ollamacloud, message: "无法连接 ollama.com：\(err.localizedDescription)", source: "Ollama Cloud", isWorking: isWorking)
        case .success(let resp):
            if resp.statusCode == 301 || resp.statusCode == 302 || resp.statusCode == 303 || resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.ollamacloud, isAPIKey: false, statusCode: resp.statusCode)
            }
            guard (200..<300).contains(resp.statusCode) else {
                return ProviderHTTPClient.unavailable(.ollamacloud, message: "Ollama 返回 HTTP \(resp.statusCode)", source: "Ollama Cloud", isWorking: isWorking)
            }
            return Self.parseSettingsHTML(resp.utf8Text, isWorking: isWorking)
        }
    }

    public static func parseSettingsHTML(_ html: String, isWorking: Bool = false) -> QuotaSnapshot {
        // Strip <script>, <style>, <template> before parsing text
        var cleaned = html
        for tag in ["script", "style", "template"] {
            cleaned = cleaned.replacingOccurrences(
                of: "<\(tag)[^>]*>[\\s\\S]*?</\(tag)>",
                with: " ",
                options: [.regularExpression, .caseInsensitive]
            )
        }

        let lower = cleaned.lowercased()
        if lower.contains("action=\"/signin\"") || lower.contains("sign in to ollama") {
            return ProviderHTTPClient.authRejected(.ollamacloud, isAPIKey: false, detail: "Ollama Cloud 会话已过期，请重新登录")
        }

        // Convert HTML to compact visible text while preserving data-time attributes
        let plainText: String = {
            if let doc = try? XMLDocument(xmlString: cleaned, options: [.documentTidyHTML]) {
                return doc.stringValue ?? cleaned
            }
            return cleaned.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
        }()

        // Also capture ISO timestamps in `data-time="..."` attributes
        let dataTimes = matches(in: cleaned, pattern: #"data-time="([^"]+)""#).compactMap { QuotaSnapshot.parseValidResetDate(from: $0) }

        var windows: [QuotaWindow] = []
        let specs: [(regex: String, label: String, secs: Int, timeIdx: Int)] = [
            (#"Session\s+usage[^0-9%]{0,80}(\d{1,3}(?:\.\d+)?)\s*%\s*(?:used)?"#, "Session 窗口", 5 * 3600, 0),
            (#"Weekly\s+usage[^0-9%]{0,80}(\d{1,3}(?:\.\d+)?)\s*%\s*(?:used)?"#, "每周额度", 7 * 86_400, 1)
        ]

        for spec in specs {
            if let usedStr = matches(in: plainText, pattern: spec.regex).first,
               let usedPct = Double(usedStr), (0...100).contains(usedPct) {
                let rem = max(0, min(100, 100.0 - usedPct))
                let reset = spec.timeIdx < dataTimes.count ? dataTimes[spec.timeIdx] : nil
                windows.append(QuotaWindow(
                    label: spec.label,
                    remainingPercent: rem,
                    resetsAt: reset,
                    isPrimary: windows.isEmpty,
                    windowSeconds: spec.secs,
                    reportsLength: true,
                    isExhausted: rem <= 0.05
                ))
            }
        }

        guard !windows.isEmpty else {
            return ProviderHTTPClient.unavailable(
                .ollamacloud,
                message: "未在 ollama.com/settings 找到 Cloud 用量条（可能尚未订阅 Ollama Cloud）",
                source: "Ollama Cloud",
                isWorking: isWorking
            )
        }
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .ollamacloud,
            remainingPercent: primary.remainingPercent,
            planTier: "Ollama Cloud",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            isWorking: isWorking,
            sourceDescription: "Ollama Cloud"
        )
    }

    private static func matches(in text: String, pattern: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
    }
}

// MARK: - 7. Alibaba Token Plan (`bl` CLI) & DimAgent (`dim usage --json`)

public struct AlibabaTokenPlanProvider: UsageProvider {
    public let agentID: AgentID = .alibabatokenplan

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let sites: [(site: String, region: String, label: String)] = [
            ("international", "ap-southeast-1", "百炼国际站 (bl)"),
            ("domestic", "cn-beijing", "百炼中国站 (bl)")
        ]

        let result = await Task.detached(priority: .utility) { () -> QuotaSnapshot in
            guard let bin = ProviderHTTPClient.findExecutable(names: ["bl"]) else {
                return ProviderHTTPClient.unavailable(
                    .alibabatokenplan,
                    message: "未安装阿里云百炼 CLI（`bl`），请安装并登录 `bl` 后刷新",
                    source: "Bailian CLI"
                )
            }
            var lastErr = "未读取到百炼 Token Plan 额度"
            for s in sites {
                let args = ["usage", "token-plan", "--console-region", s.region, "--console-site", s.site, "--output", "json"]
                guard let out = ProviderHTTPClient.runExecutable(path: bin, arguments: args, timeout: 12.0) else {
                    lastErr = "`bl` 执行超时"
                    continue
                }
                if out.exitCode == 0, let snap = Self.parseCLIOutput(out.stdout, sourceLabel: s.label) {
                    return snap
                }
                let errTxt = String(decoding: out.stderr, as: UTF8.self).lowercased()
                if errTxt.contains("login") || errTxt.contains("auth") || errTxt.contains("expired") {
                    lastErr = "百炼 CLI 登录已过期，请运行 `bl login`"
                }
            }
            return ProviderHTTPClient.unavailable(.alibabatokenplan, message: lastErr, source: "Bailian CLI")
        }.value
        return result
    }

    public static func parseCLIOutput(_ data: Data, sourceLabel: String = "Bailian CLI", now: Date = Date()) -> QuotaSnapshot? {
        guard let json = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let expanded = expandJSONStrings(json)
        guard let usageObj = findFirstDict(in: expanded, containingAnyOf: ["per5HourPercentage", "per1WeekPercentage", "per1MonthPercentage"]) else {
            return nil
        }

        let defs: [(key: String, resetKey: String, label: String, secs: Int, reports: Bool)] = [
            ("per5HourPercentage", "per5HourResetTime", "5 小时额度", 5 * 3600, true),
            ("per1WeekPercentage", "per1WeekResetTime", "每周额度", 7 * 86_400, true),
            ("per1MonthPercentage", "per1MonthResetTime", "月度额度", 30 * 86_400, false)
        ]

        var windows: [QuotaWindow] = []
        for def in defs {
            guard let ratio = ProviderHTTPClient.doubleValue(usageObj[def.key]),
                  ratio >= 0, ratio <= 1.0 else { continue }
            let remPct = max(0, min(100, (1.0 - ratio) * 100.0))
            let reset = ProviderHTTPClient.doubleValue(usageObj[def.resetKey])
                .map { Date(timeIntervalSince1970: $0 > 100_000_000_000 ? $0 / 1000.0 : $0) }
                .flatMap { $0 > now ? $0 : nil }
            windows.append(QuotaWindow(
                label: def.label,
                remainingPercent: remPct,
                resetsAt: reset,
                isPrimary: windows.isEmpty,
                windowSeconds: def.secs,
                reportsLength: def.reports,
                isExhausted: ratio >= 1.0
            ))
        }
        guard !windows.isEmpty else { return nil }
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .alibabatokenplan,
            remainingPercent: primary.remainingPercent,
            planTier: "Alibaba Token Plan",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            sourceDescription: sourceLabel
        )
    }

    static func expandJSONStrings(_ value: Any, depth: Int = 0) -> Any {
        guard depth < 6 else { return value }
        if let s = value as? String {
            let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if (t.hasPrefix("{") && t.hasSuffix("}")) || (t.hasPrefix("[") && t.hasSuffix("]")),
               let inner = try? JSONSerialization.jsonObject(with: Data(t.utf8)) {
                return expandJSONStrings(inner, depth: depth + 1)
            }
            return s
        }
        if let dict = value as? [String: Any] {
            return dict.mapValues { expandJSONStrings($0, depth: depth + 1) }
        }
        if let arr = value as? [Any] {
            return arr.map { expandJSONStrings($0, depth: depth + 1) }
        }
        return value
    }

    static func findFirstDict(in tree: Any, containingAnyOf keys: Set<String>) -> [String: Any]? {
        if let dict = tree as? [String: Any] {
            if !keys.isDisjoint(with: dict.keys) { return dict }
            for v in dict.values {
                if let hit = findFirstDict(in: v, containingAnyOf: keys) { return hit }
            }
        } else if let arr = tree as? [Any] {
            for item in arr {
                if let hit = findFirstDict(in: item, containingAnyOf: keys) { return hit }
            }
        }
        return nil
    }
}

public struct DimAgentProvider: UsageProvider {
    public let agentID: AgentID = .dimagent

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        await Task.detached(priority: .utility) { () -> QuotaSnapshot in
            let home = FileManager.default.homeDirectoryForCurrentUser.path
            guard let bin = ProviderHTTPClient.findExecutable(
                names: ["dim"],
                extraPaths: ["\(home)/.local/share/mise/shims"]
            ) else {
                return ProviderHTTPClient.unavailable(
                    .dimagent,
                    message: "未找到 `dim` CLI，请安装并运行 `dim auth login`",
                    source: "Dim CLI"
                )
            }
            guard let res = ProviderHTTPClient.runExecutable(path: bin, arguments: ["usage", "--json"], timeout: 15.0) else {
                return ProviderHTTPClient.unavailable(.dimagent, message: "`dim usage --json` 执行超时", source: "Dim CLI")
            }
            if res.exitCode != 0 {
                let err = String(decoding: res.stderr, as: UTF8.self).lowercased()
                if err.contains("login") || err.contains("unauthorized") || err.contains("expired") {
                    return ProviderHTTPClient.unavailable(.dimagent, message: "Dim CLI 未登录或令牌过期，请运行 `dim auth login`", source: "Dim CLI")
                }
                return ProviderHTTPClient.unavailable(.dimagent, message: "Dim CLI 返回错误（exit \(res.exitCode)）", source: "Dim CLI")
            }
            return Self.parseCLIOutput(res.stdout)
        }.value
    }

    public static func parseCLIOutput(_ data: Data, now: Date = Date()) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.dimagent, message: "Dim CLI 输出 JSON 无法解析", source: "Dim CLI")
        }
        let planName = ProviderHTTPClient.dict(root, "subscription", "product")?["name"] as? String ?? "DimAgent"
        let credits = root["credits"] as? [String: Any]
        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []

        func appendBucket(_ b: [String: Any], title: String) {
            let status = (b["status"] as? String)?.lowercased() ?? "active"
            guard status == "active" || status == "exhausted" else { return }
            guard let total = ProviderHTTPClient.doubleValue(b["total_units"]), total > 0,
                  let used = ProviderHTTPClient.doubleValue(b["used_units"]) else { return }
            let exp = QuotaSnapshot.parseValidResetDate(from: b["expires_at"])
            if let exp, exp <= now { return }
            let pct = ProviderHTTPClient.remainingPercent(used: used, limit: total)
            windows.append(QuotaWindow(label: title, remainingPercent: pct, resetsAt: exp, isPrimary: windows.isEmpty, isExhausted: status == "exhausted" || used >= total))
            let rem = max(0, total - used)
            subtitleParts.append("\(title) 剩 \(ProviderHTTPClient.formatCompactNumber(rem))/\(ProviderHTTPClient.formatCompactNumber(total))")

            if let states = b["window_states"] as? [[String: Any]] {
                for st in states {
                    guard let hours = ProviderHTTPClient.doubleValue(st["window_duration_hours"]), hours > 0,
                          let cap = ProviderHTTPClient.doubleValue(st["window_token_cap"]), cap > 0,
                          let wUsed = ProviderHTTPClient.doubleValue(st["window_token_used"]) else { continue }
                    let wReset = QuotaSnapshot.parseValidResetDate(from: st["window_expires_at"])
                    if let wReset, wReset <= now { continue }
                    let secs = Int((hours * 3600).rounded())
                    let wLabel = secs == 18_000 ? "5 小时窗口" : (secs == 86_400 ? "每日窗口" : (secs == 604_800 ? "每周窗口" : "\(Int(hours.rounded()))h 窗口"))
                    windows.append(QuotaWindow(
                        label: wLabel,
                        remainingPercent: ProviderHTTPClient.remainingPercent(used: wUsed, limit: cap),
                        resetsAt: wReset,
                        isPrimary: false,
                        windowSeconds: secs,
                        reportsLength: true,
                        isExhausted: wUsed >= cap
                    ))
                }
            }
        }

        if let sub = credits?["subscription_bucket"] as? [String: Any] {
            appendBucket(sub, title: "订阅积分")
        }
        if let addons = credits?["addon_buckets"] as? [[String: Any]] {
            for (idx, addon) in addons.enumerated() {
                appendBucket(addon, title: addons.count > 1 ? "加油包 #\(idx + 1)" : "加油包")
            }
        }
        if let meters = root["feature_meters"] as? [[String: Any]] {
            for m in meters where (m["feature_key"] as? String) == "web_search" && (m["unlimited"] as? Bool) != true {
                guard let total = ProviderHTTPClient.doubleValue(m["total_allowance"]), total > 0,
                      let used = ProviderHTTPClient.doubleValue(m["total_used"]) else { continue }
                windows.append(QuotaWindow(
                    label: "Web Search",
                    remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: total),
                    resetsAt: QuotaSnapshot.parseValidResetDate(from: m["period_end"]),
                    isPrimary: windows.isEmpty,
                    isExhausted: used >= total
                ))
            }
        }

        guard !windows.isEmpty else {
            return ProviderHTTPClient.unavailable(.dimagent, message: "Dim CLI 未返回有效订阅积分", source: "Dim CLI")
        }
        let primary = windows.first!
        return QuotaSnapshot(
            agentID: .dimagent,
            remainingPercent: primary.remainingPercent,
            planTier: planName,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.prefix(2).joined(separator: " · "),
            sourceDescription: "Dim CLI"
        )
    }
}
