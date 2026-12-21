import Foundation

// MARK: - Self-Hosted Gateways (sub2api, New API, LiteLLM, Bifrost, LLM Proxy) & V2EX AI

/// Helper shared by all 5 self-hosted gateways to validate base URL + API Key strictly.
private enum SelfHostedGatewayHelper {
    struct ResolvedGateway: Sendable {
        let baseURL: URL
        let apiKey: String
    }

    static func resolve(
        agentID: AgentID,
        stripSuffixes: [String] = ["/v1"]
    ) -> ProviderOutcome<ResolvedGateway> {
        guard let key = ProviderCredentialStore.shared.apiKey(for: agentID) else {
            return .failure(ProviderHTTPClient.unavailable(
                agentID,
                message: "请在详情页配置 \(agentID.shortName) 网关地址与 API Key",
                source: agentID.shortName
            ))
        }
        guard let rawAddr = ProviderCredentialStore.shared.gatewayURL(for: agentID) else {
            return .failure(ProviderHTTPClient.unavailable(
                agentID,
                message: "请在详情页填写 \(agentID.shortName) 服务器地址",
                source: agentID.shortName
            ))
        }
        switch GatewayURLValidator.normalize(rawAddr, stripSuffixes: stripSuffixes) {
        case .failure(let err):
            return .failure(ProviderHTTPClient.unavailable(
                agentID,
                message: err.localizedDescription,
                source: agentID.shortName
            ))
        case .success(let base):
            return .success(ResolvedGateway(baseURL: base, apiKey: key))
        }
    }

    static func endpoint(base: URL, path: String, query: [String: String] = [:]) -> URL? {
        var comps = URLComponents(url: base, resolvingAgainstBaseURL: false)
        let existing = comps?.path ?? ""
        let suffix = path.hasPrefix("/") ? path : "/\(path)"
        comps?.path = existing + suffix
        if !query.isEmpty {
            comps?.queryItems = query.sorted(by: { $0.key < $1.key }).map { URLQueryItem(name: $0.key, value: $0.value) }
        }
        return comps?.url
    }
}

// MARK: - 1. sub2api (`.sub2api`)

public struct Sub2APIProvider: UsageProvider {
    public let agentID: AgentID = .sub2api
    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let cfg: SelfHostedGatewayHelper.ResolvedGateway
        switch SelfHostedGatewayHelper.resolve(agentID: .sub2api, stripSuffixes: ["/v1/usage", "/v1"]) {
        case .failure(let snap): return snap
        case .success(let c): cfg = c
        }
        guard let url = SelfHostedGatewayHelper.endpoint(base: cfg.baseURL, path: "/v1/usage") else {
            return ProviderHTTPClient.unavailable(.sub2api, message: "sub2api 地址拼接失败")
        }
        let req = ProviderHTTPClient.makeRequest(url: url, bearer: cfg.apiKey)
        switch await ProviderHTTPClient.send(req, requestSecrets: [cfg.apiKey]) {
        case .failure(let err):
            return ProviderHTTPClient.unavailable(.sub2api, message: "无法连接 sub2api：\(err.localizedDescription)")
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.sub2api, isAPIKey: true, statusCode: resp.statusCode)
            }
            guard (200..<300).contains(resp.statusCode) else {
                return ProviderHTTPClient.unavailable(.sub2api, message: "sub2api 返回 HTTP \(resp.statusCode)")
            }
            return Self.parseUsageResponse(resp.data)
        }
    }

    public static func parseUsageResponse(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.sub2api, message: "sub2api 响应 JSON 无法解析")
        }
        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []
        let planName = ProviderHTTPClient.firstString(root, keys: ["planName", "plan_name", "plan", "subscriptionName"]) ?? "sub2api"

        // Rate-limit windows (5h, 1d, 7d)
        let rateLimits = (root["rate_limits"] as? [[String: Any]]) ?? (root["rateLimits"] as? [[String: Any]]) ?? []
        for rl in rateLimits {
            guard let lim = ProviderHTTPClient.doubleValue(rl["limit"]), lim > 0 else { continue }
            let rem = ProviderHTTPClient.doubleValue(rl["remaining"])
            let used = ProviderHTTPClient.doubleValue(rl["used"])
            let pct = rem.map { ProviderHTTPClient.remainingPercent(remaining: $0, limit: lim) }
                ?? used.map { ProviderHTTPClient.remainingPercent(used: $0, limit: lim) }
                ?? 0
            let rawWin = (rl["window"] as? String)?.lowercased() ?? ""
            let (label, secs, reports): (String, Int?, Bool) = switch rawWin {
            case "5h": ("5 小时限额", 5 * 3600, true)
            case "1d", "24h": ("每日限额", 86_400, true)
            case "7d", "1w": ("每周限额", 7 * 86_400, true)
            default: (rawWin.isEmpty ? "速率窗口" : rawWin, nil, false)
            }
            windows.append(QuotaWindow(
                label: label,
                remainingPercent: pct,
                resetsAt: QuotaSnapshot.parseValidResetDate(from: rl["reset_at"] ?? rl["resetAt"]),
                isPrimary: windows.isEmpty,
                windowSeconds: secs,
                reportsLength: reports,
                isExhausted: pct <= 0.05
            ))
        }

        // Daily / weekly / monthly subscription budgets
        if let sub = root["subscription"] as? [String: Any] {
            let subDefs: [(String, String, Int, Bool)] = [
                ("daily", "日预算", 86_400, true),
                ("weekly", "周预算", 7 * 86_400, true),
                ("monthly", "月预算", 30 * 86_400, false)
            ]
            for (k, label, secs, reports) in subDefs {
                guard let obj = sub[k] as? [String: Any],
                      let lim = ProviderHTTPClient.doubleValue(obj["limit"]), lim > 0 else { continue }
                let used = ProviderHTTPClient.doubleValue(obj["used"]) ?? 0
                let rem = ProviderHTTPClient.doubleValue(obj["remaining"]) ?? max(0, lim - used)
                windows.append(QuotaWindow(
                    label: label,
                    remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: lim),
                    resetsAt: QuotaSnapshot.parseValidResetDate(from: obj["reset_at"] ?? sub["expires_at"]),
                    isPrimary: windows.isEmpty,
                    windowSeconds: secs,
                    reportsLength: reports,
                    isExhausted: rem <= 0
                ))
            }
        }

        // Balance / quota object
        let balance = ProviderHTTPClient.doubleValue(root["remaining"])
            ?? ProviderHTTPClient.dict(root, "quota").flatMap { ProviderHTTPClient.doubleValue($0["remaining"]) }
            ?? ProviderHTTPClient.doubleValue(root["balance"])
        let currency = ProviderHTTPClient.firstString(root, keys: ["currency", "unit"]) ?? "USD"

        if let balance {
            if windows.isEmpty {
                return ProviderHTTPClient.currencySnapshot(
                    agentID: .sub2api,
                    planTier: planName,
                    windowLabel: "sub2api 剩余余额",
                    currency: currency,
                    balance: balance,
                    sourceDescription: "sub2api 网关"
                )
            } else {
                subtitleParts.append("余额 \(ProviderHTTPClient.formatMoney(balance, currency: currency))")
            }
        }

        guard let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows.first else {
            return ProviderHTTPClient.unavailable(.sub2api, message: "sub2api 未返回限额或余额字段")
        }
        return QuotaSnapshot(
            agentID: .sub2api,
            remainingPercent: primary.remainingPercent,
            planTier: planName,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            sourceDescription: "sub2api 网关"
        )
    }
}

// MARK: - 2. New API / One API (`.newapi`)

public struct NewAPIProvider: UsageProvider {
    public let agentID: AgentID = .newapi
    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let cfg: SelfHostedGatewayHelper.ResolvedGateway
        switch SelfHostedGatewayHelper.resolve(agentID: .newapi, stripSuffixes: ["/v1"]) {
        case .failure(let snap): return snap
        case .success(let c): cfg = c
        }

        guard let subURL = SelfHostedGatewayHelper.endpoint(base: cfg.baseURL, path: "/v1/dashboard/billing/subscription"),
              let useURL = SelfHostedGatewayHelper.endpoint(base: cfg.baseURL, path: "/v1/dashboard/billing/usage") else {
            return ProviderHTTPClient.unavailable(.newapi, message: "New API 地址无效")
        }

        async let subRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: subURL, bearer: cfg.apiKey), requestSecrets: [cfg.apiKey])
        async let useRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: useURL, bearer: cfg.apiKey), requestSecrets: [cfg.apiKey])
        let (s, u) = await (subRes, useRes)

        guard case .success(let sResp) = s else {
            return ProviderHTTPClient.unavailable(.newapi, message: "无法连接 New API 服务器")
        }
        if sResp.statusCode == 401 || sResp.statusCode == 403 {
            return ProviderHTTPClient.authRejected(.newapi, isAPIKey: true, statusCode: sResp.statusCode)
        }
        guard (200..<300).contains(sResp.statusCode) else {
            return ProviderHTTPClient.unavailable(.newapi, message: "New API 返回 HTTP \(sResp.statusCode)")
        }
        let uData = (try? u.get()).flatMap { (200..<300).contains($0.statusCode) ? $0.data : nil }
        return Self.parseBilling(subscriptionData: sResp.data, usageData: uData)
    }

    public static func parseBilling(subscriptionData: Data, usageData: Data?) -> QuotaSnapshot {
        guard let subObj = (try? JSONSerialization.jsonObject(with: subscriptionData)) as? [String: Any],
              let limitUSD = ProviderHTTPClient.firstDouble(subObj, keys: ["hard_limit_usd", "system_hard_limit_usd"]) else {
            return ProviderHTTPClient.unavailable(.newapi, message: "New API 账单响应缺少 hard_limit_usd")
        }
        // `total_usage` is returned in US cents (hundredths of a dollar)
        let usedCents: Double = {
            guard let usageData,
                  let uObj = (try? JSONSerialization.jsonObject(with: usageData)) as? [String: Any],
                  let total = ProviderHTTPClient.doubleValue(uObj["total_usage"]) else { return 0 }
            return total
        }()
        let usedUSD = usedCents / 100.0
        let remainingUSD = max(0, limitUSD - usedUSD)
        let expiresAt = QuotaSnapshot.parseValidResetDate(from: subObj["access_until"])

        // If limit is huge (unlimited marker >= 100M) show balance; otherwise show real percentage + money subtitle
        if limitUSD >= 50_000_000 {
            return ProviderHTTPClient.currencySnapshot(
                agentID: .newapi,
                planTier: "New API (不限额)",
                windowLabel: "已用消费",
                currency: "USD",
                balance: remainingUSD,
                subtitleExtra: String(format: "已用 $%.2f", usedUSD),
                sourceDescription: "New API 网关"
            )
        }
        let pct = limitUSD > 0 ? ProviderHTTPClient.remainingPercent(remaining: remainingUSD, limit: limitUSD) : 0
        let win = QuotaWindow(
            label: "令牌可用额度",
            remainingPercent: pct,
            resetsAt: expiresAt,
            isPrimary: true,
            isExhausted: remainingUSD <= 0.0001
        )
        return QuotaSnapshot(
            agentID: .newapi,
            remainingPercent: pct,
            balanceDisplay: String(format: "$%.2f", remainingUSD),
            dockBalanceShort: remainingUSD >= 10 ? String(format: "$%.0f", remainingUSD) : String(format: "$%.1f", remainingUSD),
            planTier: "New API",
            primaryLabel: win.label,
            resetsAt: expiresAt,
            windows: [win],
            subtitle: String(format: "剩 $%.2f / 总额 $%.2f", remainingUSD, limitUSD),
            sourceDescription: "New API 网关"
        )
    }
}

// MARK: - 3. LiteLLM Proxy (`.litellm`)

public struct LiteLLMProvider: UsageProvider {
    public let agentID: AgentID = .litellm
    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let cfg: SelfHostedGatewayHelper.ResolvedGateway
        switch SelfHostedGatewayHelper.resolve(agentID: .litellm, stripSuffixes: ["/v1"]) {
        case .failure(let snap): return snap
        case .success(let c): cfg = c
        }

        guard let keyInfoURL = SelfHostedGatewayHelper.endpoint(base: cfg.baseURL, path: "/key/info") else {
            return ProviderHTTPClient.unavailable(.litellm, message: "LiteLLM 地址无效")
        }

        let keyRes = await ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: keyInfoURL, bearer: cfg.apiKey), requestSecrets: [cfg.apiKey])
        guard case .success(let kResp) = keyRes else {
            return ProviderHTTPClient.unavailable(.litellm, message: "无法连接 LiteLLM Proxy")
        }
        if kResp.statusCode == 401 {
            return ProviderHTTPClient.authRejected(.litellm, isAPIKey: true, statusCode: 401)
        }
        if kResp.statusCode == 403 || kResp.statusCode == 404 {
            return ProviderHTTPClient.unavailable(.litellm, message: "该 LiteLLM 实例未开放 /key/info 预算查询")
        }
        guard (200..<300).contains(kResp.statusCode), let kObj = kResp.jsonObject else {
            return ProviderHTTPClient.unavailable(.litellm, message: "LiteLLM /key/info 返回 HTTP \(kResp.statusCode)")
        }

        let info = (kObj["info"] as? [String: Any]) ?? kObj
        let userID = ProviderHTTPClient.firstString(info, keys: ["user_id", "userId"])
        let teamID = ProviderHTTPClient.firstString(info, keys: ["team_id", "teamId"])

        // Direct key-level budget fallback if present right on `/key/info`
        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []

        if let userID, let userURL = SelfHostedGatewayHelper.endpoint(base: cfg.baseURL, path: "/user/info", query: ["user_id": userID]),
           case .success(let uResp) = await ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: userURL, bearer: cfg.apiKey), requestSecrets: [cfg.apiKey]),
           (200..<300).contains(uResp.statusCode), let uObj = uResp.jsonObject {
            let parsed = Self.extractBudgets(fromUserInfo: uObj, expectedUserID: userID, expectedTeamID: teamID)
            windows.append(contentsOf: parsed.windows)
            subtitleParts.append(contentsOf: parsed.subtitles)
        } else if let teamID, let teamURL = SelfHostedGatewayHelper.endpoint(base: cfg.baseURL, path: "/team/info", query: ["team_id": teamID]),
                  case .success(let tResp) = await ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: teamURL, bearer: cfg.apiKey), requestSecrets: [cfg.apiKey]),
                  (200..<300).contains(tResp.statusCode), let tObj = tResp.jsonObject {
            if let teamInfo = tObj["team_info"] as? [String: Any],
               let w = Self.makeBudgetWindow(teamInfo, label: "团队预算") {
                windows.append(w.window)
                subtitleParts.append(w.subtitle)
            }
        }

        if windows.isEmpty, let keyWin = Self.makeBudgetWindow(info, label: "Key 预算") {
            windows.append(keyWin.window)
            subtitleParts.append(keyWin.subtitle)
        }

        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.litellm, message: "当前 Virtual Key 未设置 max_budget 预算上限")
        }
        return QuotaSnapshot(
            agentID: .litellm,
            remainingPercent: primary.remainingPercent,
            planTier: "LiteLLM Proxy",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            sourceDescription: "LiteLLM Proxy"
        )
    }

    public static func extractBudgets(
        fromUserInfo obj: [String: Any],
        expectedUserID: String?,
        expectedTeamID: String?
    ) -> (windows: [QuotaWindow], subtitles: [String]) {
        var windows: [QuotaWindow] = []
        var subtitles: [String] = []
        if let expectedTeamID, let teams = obj["teams"] as? [[String: Any]],
           let match = teams.first(where: { ($0["team_id"] as? String) == expectedTeamID }),
           let res = makeBudgetWindow(match, label: "团队预算") {
            windows.append(res.window)
            subtitles.append(res.subtitle)
        }
        if let userInfo = obj["user_info"] as? [String: Any] {
            let answered = ProviderHTTPClient.firstString(userInfo, keys: ["user_id", "userId"]) ?? ProviderHTTPClient.stringValue(obj["user_id"])
            if answered == nil || expectedUserID == nil || answered == expectedUserID,
               let res = makeBudgetWindow(userInfo, label: "用户预算") {
                windows.append(res.window)
                subtitles.append(res.subtitle)
            }
        }
        return (windows, subtitles)
    }

    private static func makeBudgetWindow(_ dict: [String: Any], label: String) -> (window: QuotaWindow, subtitle: String)? {
        guard let limit = ProviderHTTPClient.firstDouble(dict, keys: ["max_budget", "maxBudget"]), limit > 0,
              let spend = ProviderHTTPClient.firstDouble(dict, keys: ["spend"]), spend >= 0 else { return nil }
        let rem = max(0, limit - spend)
        let pct = ProviderHTTPClient.remainingPercent(used: spend, limit: limit)
        let reset = QuotaSnapshot.parseValidResetDate(from: dict["budget_reset_at"] ?? dict["budgetResetAt"])
        let (secs, reports) = parseLiteLLMDuration(ProviderHTTPClient.firstString(dict, keys: ["budget_duration", "budgetDuration"]))
        let win = QuotaWindow(
            label: label,
            remainingPercent: pct,
            resetsAt: reset,
            isPrimary: false,
            windowSeconds: secs,
            reportsLength: reports,
            isExhausted: spend >= limit
        )
        return (win, String(format: "%@ 剩 $%.2f/$%.2f", label, rem, limit))
    }

    public static func parseLiteLLMDuration(_ raw: String?) -> (seconds: Int?, reportsLength: Bool) {
        guard let s = raw?.trimmingCharacters(in: .whitespaces).lowercased(), !s.isEmpty else { return (nil, false) }
        let digits = s.prefix(while: \.isNumber)
        guard let count = Int(digits), count > 0 else { return (nil, false) }
        switch s.dropFirst(digits.count) {
        case "s": return (count, true)
        case "m": return (count * 60, true)
        case "h": return (count * 3600, true)
        case "d": return (count * 86_400, true)
        case "w": return (count * 7 * 86_400, true)
        case "mo": return (count * 30 * 86_400, false)
        default: return (nil, false)
        }
    }
}

// MARK: - 4. Bifrost Gateway (`.bifrost`)

public struct BifrostProvider: UsageProvider {
    public let agentID: AgentID = .bifrost
    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let cfg: SelfHostedGatewayHelper.ResolvedGateway
        switch SelfHostedGatewayHelper.resolve(agentID: .bifrost, stripSuffixes: ["/v1"]) {
        case .failure(let snap): return snap
        case .success(let c): cfg = c
        }
        guard let url = SelfHostedGatewayHelper.endpoint(base: cfg.baseURL, path: "/api/governance/virtual-keys/quota") else {
            return ProviderHTTPClient.unavailable(.bifrost, message: "Bifrost 地址无效")
        }
        let req = ProviderHTTPClient.makeRequest(url: url, extraHeaders: ["x-bf-vk": cfg.apiKey])
        switch await ProviderHTTPClient.send(req, requestSecrets: [cfg.apiKey]) {
        case .failure(let err):
            return ProviderHTTPClient.unavailable(.bifrost, message: "无法连接 Bifrost：\(err.localizedDescription)")
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.bifrost, isAPIKey: true, statusCode: resp.statusCode)
            }
            guard (200..<300).contains(resp.statusCode) else {
                return ProviderHTTPClient.unavailable(.bifrost, message: "Bifrost 返回 HTTP \(resp.statusCode)")
            }
            return Self.parseQuotaResponse(resp.data)
        }
    }

    public static func parseQuotaResponse(_ data: Data, now: Date = Date()) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.bifrost, message: "Bifrost 响应无法解析")
        }

        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []

        func appendBudgets(_ list: [[String: Any]], scope: String?) {
            for b in list {
                guard let used = ProviderHTTPClient.doubleValue(b["current_usage"]), used >= 0,
                      var limit = ProviderHTTPClient.doubleValue(b["max_limit"]) else { continue }
                if let extra = ProviderHTTPClient.doubleValue(b["override_amount"]), extra > 0 {
                    let mode = b["override_mode"] as? String
                    let cycles = ProviderHTTPClient.doubleValue(b["override_cycles_remaining"]) ?? 0
                    if mode == "forever" || (mode == "cycles" && cycles > 0) {
                        limit += extra
                    }
                }
                guard limit > 0 else { continue }
                let durRaw = b["reset_duration"] as? String ?? ""
                let (secs, reports) = parseBifrostPeriod(durRaw)
                let lastReset = QuotaSnapshot.parseValidResetDate(from: b["last_reset"])
                let nextReset: Date? = (lastReset != nil && secs != nil && secs! <= 86_400)
                    ? lastReset!.addingTimeInterval(TimeInterval(secs!)).flatMapFuture(now: now)
                    : nil
                let label = [scope, durRaw.isEmpty ? "预算" : "\(durRaw) 预算"].compactMap { $0 }.joined(separator: " · ")
                let pct = ProviderHTTPClient.remainingPercent(used: used, limit: limit)
                windows.append(QuotaWindow(
                    label: label,
                    remainingPercent: pct,
                    resetsAt: nextReset,
                    isPrimary: windows.isEmpty,
                    windowSeconds: secs,
                    reportsLength: reports,
                    isExhausted: used >= limit
                ))
                if subtitleParts.count < 2 {
                    subtitleParts.append(String(format: "剩 $%.2f/$%.2f", max(0, limit - used), limit))
                }
            }
        }

        appendBudgets((root["budgets"] as? [[String: Any]]) ?? [], scope: nil)
        for cfg in (root["provider_configs"] as? [[String: Any]]) ?? [] {
            appendBudgets((cfg["budgets"] as? [[String: Any]]) ?? [], scope: ProviderHTTPClient.stringValue(cfg["provider"]))
        }
        for cfg in (root["model_configs"] as? [[String: Any]]) ?? [] {
            appendBudgets((cfg["budgets"] as? [[String: Any]]) ?? [], scope: ProviderHTTPClient.firstString(cfg, keys: ["model_name", "provider"]))
        }

        guard !windows.isEmpty else {
            if ProviderHTTPClient.boolValue(root["is_active"]) == false {
                return ProviderHTTPClient.authRejected(.bifrost, isAPIKey: true, detail: "Bifrost Virtual Key 已停用")
            }
            return ProviderHTTPClient.unavailable(.bifrost, message: "Bifrost Key 未配置预算限额")
        }
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .bifrost,
            remainingPercent: primary.remainingPercent,
            planTier: "Bifrost Gateway",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            sourceDescription: "Bifrost Gateway"
        )
    }

    private static func parseBifrostPeriod(_ raw: String) -> (Int?, Bool) {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, let last = s.last, let n = Int(s.dropLast()), n > 0 else { return (nil, false) }
        switch last {
        case "h": return (n * 3600, true)
        case "d": return (n * 86_400, true)
        case "w": return (n * 7 * 86_400, true)
        case "M": return (n * 30 * 86_400, false)
        case "Q": return (n * 90 * 86_400, false)
        case "Y": return (n * 365 * 86_400, false)
        default: return (nil, false)
        }
    }
}

private extension Date {
    func flatMapFuture(now: Date) -> Date? {
        self > now ? self : nil
    }
}

// MARK: - 5. LLM API Key Proxy (`.llmproxy`)

public struct LLMProxyProvider: UsageProvider {
    public let agentID: AgentID = .llmproxy
    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let cfg: SelfHostedGatewayHelper.ResolvedGateway
        switch SelfHostedGatewayHelper.resolve(agentID: .llmproxy, stripSuffixes: ["/v1"]) {
        case .failure(let snap): return snap
        case .success(let c): cfg = c
        }
        guard let url = SelfHostedGatewayHelper.endpoint(base: cfg.baseURL, path: "/v1/quota-stats") else {
            return ProviderHTTPClient.unavailable(.llmproxy, message: "LLM Proxy 地址无效")
        }
        let req = ProviderHTTPClient.makeRequest(url: url, bearer: cfg.apiKey)
        switch await ProviderHTTPClient.send(req, requestSecrets: [cfg.apiKey]) {
        case .failure(let err):
            return ProviderHTTPClient.unavailable(.llmproxy, message: "无法连接 LLM Proxy：\(err.localizedDescription)")
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.llmproxy, isAPIKey: true, statusCode: resp.statusCode)
            }
            guard (200..<300).contains(resp.statusCode) else {
                return ProviderHTTPClient.unavailable(.llmproxy, message: "LLM Proxy 返回 HTTP \(resp.statusCode)")
            }
            return Self.parseQuotaStats(resp.data)
        }
    }

    public static func parseQuotaStats(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let providers = root["providers"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.llmproxy, message: "LLM Proxy 响应缺少 providers 字段")
        }

        var windows: [QuotaWindow] = []
        for upstream in providers.keys.sorted() {
            guard let stats = providers[upstream] as? [String: Any] else { continue }
            let groups = stats["quota_groups"]
            var entries: [(name: String?, obj: [String: Any])] = []
            if let keyed = groups as? [String: [String: Any]] {
                for k in keyed.keys.sorted() { entries.append((k == "default" ? nil : k, keyed[k]!)) }
            } else if let arr = groups as? [[String: Any]] {
                for obj in arr { entries.append((nil, obj)) }
            }
            for e in entries {
                guard let rem = ProviderHTTPClient.doubleValue(e.obj["remaining_percent"]),
                      (0...100).contains(rem) else { continue }
                let label = [upstream, e.name].compactMap { $0 }.joined(separator: " · ")
                windows.append(QuotaWindow(
                    label: label,
                    remainingPercent: rem,
                    resetsAt: QuotaSnapshot.parseValidResetDate(from: e.obj["reset_time"]),
                    isPrimary: windows.isEmpty,
                    isExhausted: rem <= 0.05
                ))
            }
        }
        guard !windows.isEmpty else {
            return ProviderHTTPClient.unavailable(.llmproxy, message: "LLM Proxy 未返回有效配额分组")
        }
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .llmproxy,
            remainingPercent: primary.remainingPercent,
            planTier: "LLM Proxy",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            sourceDescription: "LLM API Key Proxy"
        )
    }
}

// MARK: - 6. V2EX AI (`.v2ex`)

public struct V2EXProvider: UsageProvider {
    public let agentID: AgentID = .v2ex
    private static let endpoint = URL(string: "https://edge.v2ex.com/api/v2/chat/quota")!

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        guard let token = ProviderCredentialStore.shared.apiKey(for: .v2ex) else {
            return ProviderHTTPClient.unavailable(.v2ex, message: "请在详情页填入 V2EX Personal Access Token", source: "V2EX AI")
        }
        let req = ProviderHTTPClient.makeRequest(url: Self.endpoint, bearer: token)
        switch await ProviderHTTPClient.send(req, requestSecrets: [token]) {
        case .failure(let err):
            return ProviderHTTPClient.unavailable(.v2ex, message: "无法连接 edge.v2ex.com：\(err.localizedDescription)", source: "V2EX AI")
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.v2ex, isAPIKey: true, statusCode: resp.statusCode)
            }
            guard (200..<300).contains(resp.statusCode) else {
                return ProviderHTTPClient.unavailable(.v2ex, message: "V2EX API 返回 HTTP \(resp.statusCode)", source: "V2EX AI")
            }
            return Self.parseQuotaResponse(resp.data)
        }
    }

    public static func parseQuotaResponse(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.v2ex, message: "V2EX 响应 JSON 无法解析", source: "V2EX AI")
        }
        let body = (root["result"] as? [String: Any]) ?? (root["data"] as? [String: Any]) ?? root
        let planName = ProviderHTTPClient.firstString(body, keys: ["tier", "plan", "plan_name"]) ?? "V2EX AI"
        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []

        func parseWindow(_ dict: [String: Any]?, label: String, secs: Int?, reports: Bool) {
            guard let dict else { return }
            let active = ProviderHTTPClient.boolValue(dict["active"]) ?? true
            let limit = ProviderHTTPClient.firstDouble(dict, keys: ["limit", "total", "total_tokens", "quota"]) ?? 0
            let used = ProviderHTTPClient.firstDouble(dict, keys: ["used", "used_tokens"])
            let rem = ProviderHTTPClient.firstDouble(dict, keys: ["remaining", "remaining_tokens"])
            guard limit > 0 else { return }
            // Guard inactive rolling window: if `active == false` and used == 0, window is full (100%) with no countdown
            let pct: Double
            if !active && (used ?? 0) == 0 {
                pct = 100.0
            } else if let rem {
                pct = ProviderHTTPClient.remainingPercent(remaining: rem, limit: limit)
            } else if let used {
                pct = ProviderHTTPClient.remainingPercent(used: used, limit: limit)
            } else {
                return
            }
            let reset = active ? QuotaSnapshot.parseValidResetDate(from: dict["reset_at"] ?? dict["resets_at"]) : nil
            windows.append(QuotaWindow(
                label: label,
                remainingPercent: pct,
                resetsAt: reset,
                resetText: active ? nil : "未使用",
                isPrimary: windows.isEmpty,
                windowSeconds: secs,
                reportsLength: reports && active,
                isExhausted: pct <= 0.05
            ))
        }

        parseWindow((body["window"] as? [String: Any]) ?? (body["five_hour"] as? [String: Any]), label: "5 小时窗口", secs: 5 * 3600, reports: true)
        parseWindow(body["weekly"] as? [String: Any], label: "每周额度", secs: 7 * 86_400, reports: true)
        if let extra = body["extra"] as? [String: Any],
           let total = ProviderHTTPClient.firstDouble(extra, keys: ["total_tokens", "total"]), total > 0 {
            let rem = ProviderHTTPClient.firstDouble(extra, keys: ["remaining_tokens", "remaining"])
                ?? max(0, total - (ProviderHTTPClient.firstDouble(extra, keys: ["used_tokens", "used"]) ?? 0))
            let packCount = ProviderHTTPClient.intValue(extra["pack_count"])
            let label = packCount.map { "额外加油包 ×\($0)" } ?? "额外加油包"
            windows.append(QuotaWindow(
                label: label,
                remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: total),
                isPrimary: windows.isEmpty,
                isExhausted: rem <= 0
            ))
            subtitleParts.append("额外包剩 \(ProviderHTTPClient.formatCompactNumber(rem))")
        }

        guard !windows.isEmpty else {
            return ProviderHTTPClient.unavailable(.v2ex, message: "V2EX 账号未开通 AI 额度", source: "V2EX AI")
        }
        let primary = windows.first!
        return QuotaSnapshot(
            agentID: .v2ex,
            remainingPercent: primary.remainingPercent,
            planTier: planName,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            sourceDescription: "V2EX Edge API"
        )
    }
}
