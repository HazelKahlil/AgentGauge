import Foundation

// MARK: - 1. Qoder Dual-Site Direct Cookie HTTP Provider (`.qoder`: qoder.com / qoder.com.cn)

public struct QoderProvider: LocalQuotaSource {
    public let agentID: AgentID = .qoder

    public init() {}

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(.qoder)
        let site = ProviderCredentialStore.shared.selectedSite(for: .qoder)
        let siteID = site?.id ?? "intl"
        let baseURL = site?.baseURL ?? "https://qoder.com"
        let suffix = (siteID == "china") ? "qoder.com.cn" : "qoder.com"
        let sourceLabel = (siteID == "china") ? "Qoder 中国站 API" : "Qoder 国际站 API"

        guard let url = URL(string: "\(baseURL)/api/v2/me/usages/big_model_credits") else { return nil }
        guard let cookieInfo = await ProviderHTTPClient.resolveCookieHeader(
            for: .qoder,
            url: url,
            domainSuffixes: [suffix],
            requestHosts: [url.host ?? suffix],
            siteID: siteID
        ) else {
            return nil // Allow WebSessionQuota fallback
        }

        let req = ProviderHTTPClient.makeRequest(
            url: url,
            cookie: cookieInfo.header,
            extraHeaders: [
                "User-Agent": ProviderHTTPClient.standardBrowserUserAgent,
                "Referer": "\(baseURL)/account",
                "Origin": baseURL
            ]
        )

        switch await ProviderHTTPClient.send(req, requestSecrets: [cookieInfo.header]) {
        case .failure:
            return nil
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.qoder, isAPIKey: false, statusCode: resp.statusCode)
            }
            guard (200..<300).contains(resp.statusCode) else { return nil }
            return Self.parseCreditsResponse(resp.data, sourceDescription: sourceLabel, isWorking: isWorking)
        }
    }

    public static func parseCreditsResponse(
        _ data: Data,
        sourceDescription: String = "Qoder API",
        isWorking: Bool = false
    ) -> QuotaSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let body = (root["data"] as? [String: Any]) ?? (root["result"] as? [String: Any]) ?? root

        var windows: [QuotaWindow] = []
        var creditsRem: Int?
        var creditsTot: Int?
        var subtitleParts: [String] = []
        let planName = ProviderHTTPClient.firstString(body, keys: ["planName", "plan_name", "subscriptionPlan", "tier"])

        func parsePool(_ obj: [String: Any], title: String) {
            let limit = ProviderHTTPClient.firstDouble(obj, keys: ["totalCredits", "total_credits", "total", "limit", "quota"]) ?? 0
            let used = ProviderHTTPClient.firstDouble(obj, keys: ["usedCredits", "used_credits", "used", "consumed"])
            let remExplicit = ProviderHTTPClient.firstDouble(obj, keys: ["remainingCredits", "remaining_credits", "remaining", "available", "balance"])
            guard limit > 0 else { return }
            let rem = max(0, min(limit, remExplicit ?? (used.map { limit - $0 } ?? 0)))
            let pct = ProviderHTTPClient.remainingPercent(remaining: rem, limit: limit)
            let reset = QuotaSnapshot.parseValidResetDate(from: obj["resetAt"] ?? obj["reset_at"] ?? obj["nextResetTime"] ?? obj["expiresAt"] ?? obj["expires_at"])
            if creditsRem == nil {
                creditsRem = Int(rem.rounded())
                creditsTot = Int(limit.rounded())
            }
            windows.append(QuotaWindow(
                label: title,
                remainingPercent: pct,
                resetsAt: reset,
                isPrimary: windows.isEmpty,
                isExhausted: rem <= 0
            ))
            subtitleParts.append("\(title) 剩 \(ProviderHTTPClient.formatCompactNumber(rem))/\(ProviderHTTPClient.formatCompactNumber(limit))")
        }

        // Personal & Team pools kept strictly separate (never combined)
        if let personal = (body["personal"] as? [String: Any]) ?? (body["personalCredits"] as? [String: Any]) ?? (body["personal_credits"] as? [String: Any]) {
            parsePool(personal, title: "个人积分")
        }
        if let team = (body["team"] as? [String: Any]) ?? (body["shared"] as? [String: Any]) ?? (body["teamCredits"] as? [String: Any]) ?? (body["team_credits"] as? [String: Any]) {
            parsePool(team, title: "团队共享积分")
        }
        if windows.isEmpty {
            parsePool(body, title: "Qoder 模型积分")
        }

        guard let primary = windows.first else { return nil }
        return QuotaSnapshot(
            agentID: .qoder,
            remainingPercent: primary.remainingPercent,
            creditsRemaining: creditsRem,
            creditsTotal: creditsTot,
            planTier: planName ?? "Qoder",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: sourceDescription
        )
    }
}

// MARK: - 2. StepFun Dual-Site Provider (`.stepfun`: platform.stepfun.com / platform.stepfun.ai)

public struct StepFunProvider: UsageProvider {
    public let agentID: AgentID = .stepfun

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        let isWorking = await CopilotProvider.isAppRunning(.stepfun)
        let site = ProviderCredentialStore.shared.selectedSite(for: .stepfun)
        let siteID = site?.id ?? "china"
        let baseURL = site?.baseURL ?? "https://platform.stepfun.com"
        let suffix = (siteID == "intl") ? "stepfun.ai" : "stepfun.com"
        let sourceLabel = (siteID == "intl") ? "StepFun 国际站" : "StepFun 中国站"

        guard let rateLimitURL = URL(string: "\(baseURL)/api/step.openapi.devcenter.Dashboard/QueryStepPlanRateLimit"),
              let statusURL = URL(string: "\(baseURL)/api/step.openapi.devcenter.Dashboard/GetStepPlanStatus") else {
            return ProviderHTTPClient.unavailable(.stepfun, message: "StepFun 地址配置无效", source: sourceLabel)
        }

        guard let cookieInfo = await ProviderHTTPClient.resolveCookieHeader(
            for: .stepfun,
            url: rateLimitURL,
            domainSuffixes: [suffix],
            requestHosts: [rateLimitURL.host ?? suffix],
            siteID: siteID
        ) else {
            return ProviderHTTPClient.unavailable(
                .stepfun,
                message: "请在默认浏览器登录 \(suffix) 后点击「登录同步」或粘贴 Cookie",
                source: sourceLabel,
                requiresWebLogin: true,
                isWorking: isWorking
            )
        }

        // Extract `Oasis-Token` and `oasis-webid` JWT device_id when present
        var extraHeaders: [String: String] = [
            "User-Agent": ProviderHTTPClient.standardBrowserUserAgent,
            "Origin": baseURL,
            "Referer": "\(baseURL)/account",
            "Content-Type": "application/json"
        ]
        if let oasisToken = cookieInfo.cookies.first(where: { $0.name == "Oasis-Token" || $0.name == "oasis_token" })?.value {
            extraHeaders["Oasis-Token"] = oasisToken
        }
        if let webID = cookieInfo.cookies.first(where: { $0.name == "oasis-webid" })?.value,
           let payload = webID.decodeJWTPayload(),
           let deviceID = payload["device_id"] as? String {
            extraHeaders["X-Device-Id"] = deviceID
        }

        let rateReq = ProviderHTTPClient.makeRequest(url: rateLimitURL, method: "POST", cookie: cookieInfo.header, extraHeaders: extraHeaders, jsonBody: [:])
        let statusReq = ProviderHTTPClient.makeRequest(url: statusURL, method: "POST", cookie: cookieInfo.header, extraHeaders: extraHeaders, jsonBody: [:])

        async let rateResult = ProviderHTTPClient.send(rateReq, requestSecrets: [cookieInfo.header])
        async let statusResult = ProviderHTTPClient.send(statusReq, requestSecrets: [cookieInfo.header])
        let (rRes, sRes) = await (rateResult, statusResult)

        var rateObj: [String: Any]?
        var statusObj: [String: Any]?

        if case .success(let resp) = rRes {
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.stepfun, isAPIKey: false, statusCode: resp.statusCode)
            }
            if (200..<300).contains(resp.statusCode) {
                rateObj = resp.jsonObject
            }
        }
        if case .success(let resp) = sRes {
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.stepfun, isAPIKey: false, statusCode: resp.statusCode)
            }
            if (200..<300).contains(resp.statusCode) {
                statusObj = resp.jsonObject
            }
        }

        if let snap = Self.parseStepPlanResponses(rateLimit: rateObj, status: statusObj, sourceLabel: sourceLabel, isWorking: isWorking) {
            return snap
        }
        return ProviderHTTPClient.unavailable(
            .stepfun,
            message: "未在 \(sourceLabel) 读取到有效 Step Plan 额度（请确认已登录并开通套餐）",
            source: sourceLabel,
            requiresWebLogin: true,
            isWorking: isWorking
        )
    }

    public static func parseStepPlanResponses(
        rateLimit: [String: Any]?,
        status: [String: Any]?,
        sourceLabel: String = "StepFun API",
        isWorking: Bool = false
    ) -> QuotaSnapshot? {
        var windows: [QuotaWindow] = []
        var planName: String?
        var subtitleParts: [String] = []

        if let status {
            let body = (status["data"] as? [String: Any]) ?? status
            planName = ProviderHTTPClient.firstString(body, keys: ["planName", "plan_name", "packageName", "tier"])
            if let total = ProviderHTTPClient.firstDouble(body, keys: ["totalQuota", "total_quota", "totalCredits", "total_credits", "limit"]), total > 0 {
                let rem = ProviderHTTPClient.firstDouble(body, keys: ["remainingQuota", "remaining_quota", "remainingCredits", "remaining"])
                let used = ProviderHTTPClient.firstDouble(body, keys: ["usedQuota", "used_quota", "usedCredits", "used"])
                let pct = rem.map { ProviderHTTPClient.remainingPercent(remaining: $0, limit: total) }
                    ?? used.map { ProviderHTTPClient.remainingPercent(used: $0, limit: total) }
                if let pct {
                    let reset = QuotaSnapshot.parseValidResetDate(from: body["expireTime"] ?? body["expire_time"] ?? body["resetTime"])
                    windows.append(QuotaWindow(label: "Token Plan 积分", remainingPercent: pct, resetsAt: reset, isPrimary: windows.isEmpty, isExhausted: pct <= 0.05))
                    if let rem {
                        subtitleParts.append("剩 \(ProviderHTTPClient.formatCompactNumber(rem))/\(ProviderHTTPClient.formatCompactNumber(total))")
                    }
                }
            }
        }

        if let rateLimit {
            let body = (rateLimit["data"] as? [String: Any]) ?? rateLimit
            let items = (body["rateLimits"] as? [[String: Any]])
                ?? (body["rate_limits"] as? [[String: Any]])
                ?? (body["windows"] as? [[String: Any]])
                ?? []
            for item in items {
                let rawType = ProviderHTTPClient.firstString(item, keys: ["windowType", "window_type", "period", "name"]) ?? "限额窗口"
                let reset = QuotaSnapshot.parseValidResetDate(from: item["resetAt"] ?? item["reset_at"] ?? item["nextResetTime"])
                let remFrac = ProviderHTTPClient.firstDouble(item, keys: ["remainingFraction", "remaining_fraction", "remainingRatio"])
                let usedFrac = ProviderHTTPClient.firstDouble(item, keys: ["usedFraction", "used_fraction", "usedRatio", "usedPercentage"])
                let pct: Double?
                if let remFrac {
                    pct = remFrac <= 1.0 ? remFrac * 100.0 : remFrac
                } else if let usedFrac {
                    let usedPct = usedFrac <= 1.0 ? usedFrac * 100.0 : usedFrac
                    pct = max(0, min(100, 100.0 - usedPct))
                } else if let lim = ProviderHTTPClient.firstDouble(item, keys: ["limit", "total"]), lim > 0,
                          let used = ProviderHTTPClient.firstDouble(item, keys: ["used", "current"]) {
                    pct = ProviderHTTPClient.remainingPercent(used: used, limit: lim)
                } else {
                    pct = nil
                }
                guard let pct else { continue }
                let low = rawType.lowercased()
                let (label, secs, reports): (String, Int?, Bool) = low.contains("5h") || low.contains("five")
                    ? ("5 小时额度", 5 * 3600, true)
                    : (low.contains("week") || low.contains("7d") ? ("每周额度", 7 * 86_400, true) : (rawType, nil, false))
                windows.append(QuotaWindow(label: label, remainingPercent: pct, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: reports, isExhausted: pct <= 0.05))
            }
        }

        guard !windows.isEmpty else { return nil }
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .stepfun,
            remainingPercent: primary.remainingPercent,
            planTier: planName ?? "Step Plan",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: sourceLabel
        )
    }
}

// MARK: - 3. Xiaomi MiMo Provider (`.xiaomimimo`: platform.xiaomimimo.com)

public struct XiaomiMiMoProvider: UsageProvider {
    public let agentID: AgentID = .xiaomimimo
    private static let base = "https://platform.xiaomimimo.com/api/v1"

    public init() {}

    public func fetchSnapshot() async -> QuotaSnapshot {
        guard let detailURL = URL(string: "\(Self.base)/tokenPlan/detail"),
              let usageURL = URL(string: "\(Self.base)/tokenPlan/usage"),
              let balanceURL = URL(string: "\(Self.base)/balance") else {
            return ProviderHTTPClient.unavailable(.xiaomimimo, message: "MiMo API 地址无效")
        }

        guard let cookieInfo = await ProviderHTTPClient.resolveCookieHeader(
            for: .xiaomimimo,
            url: detailURL,
            domainSuffixes: ["xiaomimimo.com"],
            requestHosts: ["platform.xiaomimimo.com"]
        ) else {
            return ProviderHTTPClient.unavailable(
                .xiaomimimo,
                message: "请在默认浏览器登录 platform.xiaomimimo.com 后点击「登录同步」或粘贴 Cookie",
                source: "小米 MiMo",
                requiresWebLogin: true
            )
        }

        let headers = [
            "User-Agent": ProviderHTTPClient.standardBrowserUserAgent,
            "Referer": "https://platform.xiaomimimo.com/#/console/balance"
        ]
        async let dRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: detailURL, cookie: cookieInfo.header, extraHeaders: headers), requestSecrets: [cookieInfo.header])
        async let uRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: usageURL, cookie: cookieInfo.header, extraHeaders: headers), requestSecrets: [cookieInfo.header])
        async let bRes = ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: balanceURL, cookie: cookieInfo.header, extraHeaders: headers), requestSecrets: [cookieInfo.header])
        let (d, u, b) = await (dRes, uRes, bRes)

        for r in [d, u, b] {
            if case .success(let resp) = r, resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(.xiaomimimo, isAPIKey: false, statusCode: resp.statusCode)
            }
        }

        let detailObj = (try? d.get())?.jsonObject
        let usageObj = (try? u.get())?.jsonObject
        let balanceObj = (try? b.get())?.jsonObject

        if let snap = Self.parseResponses(detail: detailObj, usage: usageObj, balance: balanceObj) {
            return snap
        }
        return ProviderHTTPClient.unavailable(
            .xiaomimimo,
            message: "未检测到小米 MiMo Token 套餐或余额（请确认浏览器已登录）",
            source: "小米 MiMo API",
            requiresWebLogin: true
        )
    }

    public static func parseResponses(
        detail: [String: Any]?,
        usage: [String: Any]?,
        balance: [String: Any]?
    ) -> QuotaSnapshot? {
        var windows: [QuotaWindow] = []
        var planName: String?
        var periodEnd: Date?
        var subtitleParts: [String] = []

        if let dData = detail?["data"] as? [String: Any] {
            let expired = ProviderHTTPClient.boolValue(dData["expired"]) ?? false
            if !expired {
                planName = ProviderHTTPClient.firstString(dData, keys: ["planCode", "planName", "name"])
                periodEnd = QuotaSnapshot.parseValidResetDate(from: dData["currentPeriodEnd"])
            }
        }

        if let uData = usage?["data"] as? [String: Any],
           let month = (uData["monthUsage"] as? [String: Any]) ?? (uData["month_usage"] as? [String: Any]) {
            let limit = ProviderHTTPClient.firstDouble(month, keys: ["limit", "total", "quota", "totalTokens"]) ?? 0
            let used = ProviderHTTPClient.firstDouble(month, keys: ["used", "usedTokens", "consumed"]) ?? 0
            if limit > 0 {
                let pct = ProviderHTTPClient.remainingPercent(used: used, limit: limit)
                windows.append(QuotaWindow(
                    label: "月度 Token 套餐",
                    remainingPercent: pct,
                    resetsAt: periodEnd,
                    isPrimary: true,
                    windowSeconds: 30 * 86_400,
                    reportsLength: false,
                    isExhausted: used >= limit
                ))
                let rem = max(0, limit - used)
                subtitleParts.append("剩 \(ProviderHTTPClient.formatCompactNumber(rem))/\(ProviderHTTPClient.formatCompactNumber(limit))")
            }
        }

        var prepaidBalance: Double?
        if let bData = balance?["data"] as? [String: Any] {
            prepaidBalance = ProviderHTTPClient.firstDouble(bData, keys: ["availableBalance", "balance", "cashBalance", "totalBalance"])
        } else if let balance {
            prepaidBalance = ProviderHTTPClient.firstDouble(balance, keys: ["availableBalance", "balance"])
        }

        if let bal = prepaidBalance {
            if windows.isEmpty {
                return ProviderHTTPClient.currencySnapshot(
                    agentID: .xiaomimimo,
                    planTier: planName ?? "MiMo 余额",
                    windowLabel: "小米 MiMo 可用余额",
                    currency: "CNY",
                    balance: bal,
                    sourceDescription: "小米 MiMo API"
                )
            } else {
                subtitleParts.append(String(format: "账户余额 ¥%.2f", bal))
            }
        }

        guard let primary = windows.first else { return nil }
        return QuotaSnapshot(
            agentID: .xiaomimimo,
            remainingPercent: primary.remainingPercent,
            planTier: planName ?? "MiMo Token Plan",
            primaryLabel: primary.label,
            resetsAt: periodEnd,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            sourceDescription: "小米 MiMo API"
        )
    }
}
