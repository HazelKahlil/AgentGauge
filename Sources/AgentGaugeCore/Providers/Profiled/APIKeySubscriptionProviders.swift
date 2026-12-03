import Foundation

// MARK: - API Key & Hybrid Local-Login Subscription Providers (20 services)
// Covers: Alibaba Coding Plan (.qwen), Cline Pass, Factory, Kilo Code, Synthetic,
// ElevenLabs, Warp, Chutes, IBM Bob, Nous Portal, GitKraken, xKiro, Amp, Codebuff,
// v0, DevPass, Hugging Face, ZenMux, Poe, Aixy.

public struct APIKeySubscriptionProvider: LocalQuotaSource {
    public let agentID: AgentID

    public init(agentID: AgentID) {
        self.agentID = agentID
    }

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(agentID)
        switch agentID {
        case .qwen: return await Self.fetchAlibabaCodingPlan(isWorking: isWorking)
        case .clinepass: return await Self.fetchClinePass()
        case .factory: return await Self.fetchFactory()
        case .kilocode: return await Self.fetchKiloCode()
        case .synthetic: return await Self.fetchSynthetic()
        case .elevenlabs: return await Self.fetchElevenLabs()
        case .warp: return await Self.fetchWarp(isWorking: isWorking)
        case .chutes: return await Self.fetchChutes()
        case .ibmbob: return await Self.fetchIBMBob()
        case .nousportal: return await Self.fetchNousPortal()
        case .gitkraken: return await Self.fetchGitKraken(isWorking: isWorking)
        case .xkiro: return await Self.fetchXKiro()
        case .amp: return await Self.fetchAmp()
        case .codebuff: return await Self.fetchCodebuff()
        case .v0: return await Self.fetchV0()
        case .devpass: return await Self.fetchDevPass()
        case .huggingface: return await Self.fetchHuggingFace()
        case .zenmux: return await Self.fetchZenMux()
        case .poe: return await Self.fetchPoe(isWorking: isWorking)
        case .aixy: return await Self.fetchAixy()
        default: return nil
        }
    }

    private static func missingKeySnapshot(_ id: AgentID) -> QuotaSnapshot? {
        // For existing hybrid WebKit-capable providers (`.qwen`, `.warp`, `.poe`), return nil so WebSessionQuota fallback still works.
        if id.usesWebKitSessionForQuota { return nil }
        return ProviderHTTPClient.unavailable(
            id,
            message: id.localAuthGuidance ?? "请在详情页填入 \(id.shortName) API Key",
            source: id.shortName
        )
    }

    private static func get(
        _ id: AgentID,
        url: URL,
        bearer: String? = nil,
        method: String = "GET",
        extraHeaders: [String: String] = [:],
        jsonBody: Any? = nil,
        secrets: [String] = []
    ) async -> ProviderOutcome<ProviderHTTPClient.HTTPResponse> {
        let req = ProviderHTTPClient.makeRequest(
            url: url,
            method: method,
            bearer: bearer,
            extraHeaders: extraHeaders,
            jsonBody: jsonBody
        )
        let allSecrets = secrets + (bearer.map { [$0] } ?? [])
        switch await ProviderHTTPClient.send(req, requestSecrets: allSecrets) {
        case .failure(let err):
            return .failure(ProviderHTTPClient.unavailable(id, message: "网络请求失败：\(err.localizedDescription)"))
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return .failure(ProviderHTTPClient.authRejected(id, isAPIKey: true, statusCode: resp.statusCode))
            }
            guard (200..<300).contains(resp.statusCode) else {
                return .failure(ProviderHTTPClient.unavailable(id, message: "服务端返回 HTTP \(resp.statusCode)"))
            }
            return .success(resp)
        }
    }

    // MARK: 1. Alibaba Coding Plan (`.qwen`)
    private static func fetchAlibabaCodingPlan(isWorking: Bool) async -> QuotaSnapshot? {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .qwen)
            ?? ProcessInfo.processInfo.environment["DASHSCOPE_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else {
            return nil // Fall back to WebSessionQuota for `.qwen`
        }

        let selectedSiteID = ProviderCredentialStore.shared.selectedSiteID(for: .qwen) ?? "china"
        let sites: [(origin: String, region: String, code: String, page: String, label: String)] = {
            let cn = ("https://bailian.console.aliyun.com", "cn-beijing", "sfm_codingplan_public_cn",
                      "https://bailian.console.aliyun.com/cn-beijing/?tab=model#/efm/coding_plan", "阿里云百炼中国站")
            let intl = ("https://modelstudio.console.alibabacloud.com", "ap-southeast-1", "sfm_codingplan_public_intl",
                        "https://modelstudio.console.alibabacloud.com/ap-southeast-1/?tab=coding-plan#/efm/coding_plan", "ModelStudio 国际站")
            return selectedSiteID == "intl" ? [intl, cn] : [cn, intl]
        }()

        var lastFail: QuotaSnapshot?
        for s in sites {
            var comps = URLComponents(string: s.origin)!
            comps.path = "/data/api.json"
            comps.queryItems = [
                URLQueryItem(name: "action", value: "zeldaEasy.broadscope-bailian.codingPlan.queryCodingPlanInstanceInfoV2"),
                URLQueryItem(name: "product", value: "broadscope-bailian"),
                URLQueryItem(name: "api", value: "queryCodingPlanInstanceInfoV2"),
                URLQueryItem(name: "currentRegionId", value: s.region)
            ]
            guard let url = comps.url else { continue }
            let req = ProviderHTTPClient.makeRequest(
                url: url,
                method: "POST",
                bearer: key,
                extraHeaders: [
                    "x-api-key": key,
                    "X-DashScope-API-Key": key,
                    "Origin": s.origin,
                    "Referer": s.page
                ],
                jsonBody: ["queryCodingPlanInstanceInfoRequest": ["commodityCode": s.code]]
            )
            switch await ProviderHTTPClient.send(req, requestSecrets: [key]) {
            case .failure(let err):
                lastFail = ProviderHTTPClient.unavailable(.qwen, message: "连接 \(s.label) 失败：\(err.localizedDescription)", isWorking: isWorking)
            case .success(let resp):
                if (200..<300).contains(resp.statusCode),
                   let snap = parseAlibabaCodingPlan(resp.data, sourceLabel: s.label, isWorking: isWorking) {
                    return snap
                }
                if resp.statusCode == 401 || resp.statusCode == 403 {
                    lastFail = ProviderHTTPClient.authRejected(.qwen, isAPIKey: true, statusCode: resp.statusCode)
                }
            }
        }
        return lastFail
    }

    public static func parseAlibabaCodingPlan(_ data: Data, sourceLabel: String = "百炼 Coding Plan", isWorking: Bool = false, now: Date = Date()) -> QuotaSnapshot? {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else { return nil }
        let expanded = AlibabaTokenPlanProvider.expandJSONStrings(raw)
        guard let quota = AlibabaTokenPlanProvider.findFirstDict(in: expanded, containingAnyOf: [
            "per5HourUsedQuota", "per5HourTotalQuota", "perWeekUsedQuota", "perWeekTotalQuota",
            "perBillMonthUsedQuota", "perBillMonthTotalQuota", "perMonthUsedQuota", "perMonthTotalQuota"
        ]) else { return nil }

        let defs: [(used: [String], total: [String], reset: [String], label: String, secs: Int, reports: Bool)] = [
            (["per5HourUsedQuota", "perFiveHourUsedQuota"], ["per5HourTotalQuota", "perFiveHourTotalQuota"], ["per5HourQuotaNextRefreshTime", "perFiveHourQuotaNextRefreshTime"], "5 小时额度", 5 * 3600, true),
            (["perWeekUsedQuota"], ["perWeekTotalQuota"], ["perWeekQuotaNextRefreshTime"], "每周额度", 7 * 86_400, true),
            (["perBillMonthUsedQuota", "perMonthUsedQuota"], ["perBillMonthTotalQuota", "perMonthTotalQuota"], ["perBillMonthQuotaNextRefreshTime", "perMonthQuotaNextRefreshTime"], "月度额度", 30 * 86_400, false)
        ]

        var windows: [QuotaWindow] = []
        for d in defs {
            guard let used = ProviderHTTPClient.firstDouble(quota, keys: d.used), used >= 0,
                  let total = ProviderHTTPClient.firstDouble(quota, keys: d.total), total > 0 else { continue }
            let resetRaw = d.reset.compactMap { quota[$0] }.first
            let reset = QuotaSnapshot.parseValidResetDate(from: resetRaw).flatMap { $0 > now ? $0 : nil }
            windows.append(QuotaWindow(
                label: d.label,
                remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: total),
                resetsAt: reset,
                isPrimary: windows.isEmpty,
                windowSeconds: d.secs,
                reportsLength: d.reports,
                isExhausted: used >= total
            ))
        }
        guard !windows.isEmpty else { return nil }
        let planName = AlibabaTokenPlanProvider.findFirstDict(in: expanded, containingAnyOf: ["planName", "packageName", "instanceName"])
            .flatMap { ProviderHTTPClient.firstString($0, keys: ["planName", "packageName", "instanceName"]) }
            ?? "Coding Plan"
        let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .qwen,
            remainingPercent: primary.remainingPercent,
            planTier: planName,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            isWorking: isWorking,
            sourceDescription: sourceLabel
        )
    }

    // MARK: 2. Cline Pass — `GET https://api.cline.bot/api/v1/users/me/plan/usage-limits`
    private static func fetchClinePass() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .clinepass) else { return missingKeySnapshot(.clinepass)! }
        switch await get(.clinepass, url: URL(string: "https://api.cline.bot/api/v1/users/me/plan/usage-limits")!, bearer: key) {
        case .failure(let snap): return snap
        case .success(let resp): return parseClinePass(resp.data)
        }
    }

    public static func parseClinePass(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              ProviderHTTPClient.boolValue(root["success"]) == true,
              let limits = ProviderHTTPClient.dict(root, "data")?["limits"] as? [[String: Any]] else {
            return ProviderHTTPClient.unavailable(.clinepass, message: "Cline Pass 响应无法解析")
        }
        let map: [String: (label: String, secs: Int, reports: Bool)] = [
            "five_hour": ("5 小时额度", 5 * 3600, true),
            "weekly": ("每周额度", 7 * 86_400, true),
            "monthly": ("月度额度", 30 * 86_400, false)
        ]
        var windows: [QuotaWindow] = []
        for lim in limits {
            guard let type = lim["type"] as? String, let info = map[type],
                  let pctUsed = ProviderHTTPClient.doubleValue(lim["percentUsed"]), pctUsed >= 0 else { continue }
            let rem = max(0, min(100, 100.0 - pctUsed))
            windows.append(QuotaWindow(
                label: info.label,
                remainingPercent: rem,
                resetsAt: QuotaSnapshot.parseValidResetDate(from: lim["resetsAt"]),
                isPrimary: windows.isEmpty,
                windowSeconds: info.secs,
                reportsLength: info.reports,
                isExhausted: pctUsed >= 100
            ))
        }
        guard let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows.first else {
            return ProviderHTTPClient.unavailable(.clinepass, message: "Cline Pass 未返回限额窗口")
        }
        return QuotaSnapshot(
            agentID: .clinepass,
            remainingPercent: primary.remainingPercent,
            planTier: "Cline Pass",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            sourceDescription: "Cline Pass API"
        )
    }

    // MARK: 3. Factory (Droid)
    private static func fetchFactory() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .factory) else { return missingKeySnapshot(.factory)! }
        let headers = [
            "x-factory-client": "web-app",
            "Origin": "https://app.factory.ai",
            "Referer": "https://app.factory.ai/"
        ]
        let meRes = await get(.factory, url: URL(string: "https://api.factory.ai/api/app/auth/me")!, bearer: key, extraHeaders: headers)
        guard case .success(let meResp) = meRes else {
            if case .failure(let snap) = meRes { return snap }
            return ProviderHTTPClient.unavailable(.factory, message: "Factory 鉴权失败")
        }
        let meObj = meResp.jsonObject ?? [:]
        let subObj = ProviderHTTPClient.dict(meObj, "organization", "subscription")
        let planName = ProviderHTTPClient.dict(subObj, "orbSubscription", "plan").flatMap { ProviderHTTPClient.stringValue($0["name"]) }
            ?? subObj.flatMap { ProviderHTTPClient.stringValue($0["factoryTier"])?.capitalized }
            ?? "Factory"
        let userID = ProviderHTTPClient.dict(meObj, "userProfile").flatMap { ProviderHTTPClient.stringValue($0["id"]) }

        // Try new `/api/billing/limits` first
        if case .success(let limResp) = await get(.factory, url: URL(string: "https://api.factory.ai/api/billing/limits")!, bearer: key, extraHeaders: headers),
           let snap = parseFactoryLimits(limResp.data, planName: planName) {
            return snap
        }

        // Fall back to `/api/organization/subscription/usage`
        var comps = URLComponents(string: "https://api.factory.ai/api/organization/subscription/usage")!
        var items = [URLQueryItem(name: "useCache", value: "true")]
        if let userID { items.append(URLQueryItem(name: "userId", value: userID)) }
        comps.queryItems = items
        switch await get(.factory, url: comps.url!, bearer: key, extraHeaders: headers) {
        case .failure(let snap): return snap
        case .success(let resp): return parseFactoryAllowance(resp.data, planName: planName)
        }
    }

    public static func parseFactoryLimits(_ data: Data, planName: String = "Factory", now: Date = Date()) -> QuotaSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              ProviderHTTPClient.boolValue(root["usesTokenRateLimitsBilling"]) == true,
              let pools = root["limits"] as? [String: Any] else { return nil }

        var windows: [QuotaWindow] = []
        func parsePool(_ pool: [String: Any], prefix: String?) {
            let defs: [(String, String, Int, Bool)] = [
                ("fiveHour", "5 小时", 5 * 3600, true),
                ("weekly", "每周", 7 * 86_400, true),
                ("monthly", "月度", 30 * 86_400, false)
            ]
            for (k, name, secs, reports) in defs {
                guard let w = pool[k] as? [String: Any],
                      let usedPct = ProviderHTTPClient.doubleValue(w["usedPercent"]), usedPct >= 0 else { continue }
                let reset: Date? = {
                    if let remSec = ProviderHTTPClient.doubleValue(w["secondsRemaining"]), remSec > 0 {
                        return now.addingTimeInterval(remSec)
                    }
                    return QuotaSnapshot.parseValidResetDate(from: w["windowEnd"])
                }()
                let label = prefix.map { "\($0) · \(name)" } ?? "\(name)额度"
                windows.append(QuotaWindow(
                    label: label,
                    remainingPercent: max(0, min(100, 100.0 - usedPct)),
                    resetsAt: reset,
                    isPrimary: windows.isEmpty,
                    windowSeconds: secs,
                    reportsLength: reports,
                    isExhausted: usedPct >= 100
                ))
            }
        }
        if let std = pools["standard"] as? [String: Any] { parsePool(std, prefix: nil) }
        if let core = pools["core"] as? [String: Any] { parsePool(core, prefix: "Core") }
        guard let primary = windows.first else { return nil }
        let extraCents = ProviderHTTPClient.doubleValue(root["extraUsageBalanceCents"])
        let sub = extraCents.flatMap { $0 > 0 ? String(format: "额外余额 $%.2f", $0 / 100.0) : nil }
        return QuotaSnapshot(
            agentID: .factory,
            remainingPercent: primary.remainingPercent,
            planTier: planName,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: sub,
            sourceDescription: "Factory API"
        )
    }

    public static func parseFactoryAllowance(_ data: Data, planName: String = "Factory") -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let usage = root["usage"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.factory, message: "Factory 用量响应无法解析")
        }
        let end = QuotaSnapshot.parseValidResetDate(from: usage["endDate"])
        var windows: [QuotaWindow] = []
        for (k, label) in [("standard", "Standard 额度"), ("premium", "Premium 额度")] {
            guard let block = usage[k] as? [String: Any] else { continue }
            let ratio = ProviderHTTPClient.doubleValue(block["usedRatio"])
            let used = ProviderHTTPClient.doubleValue(block["userTokens"])
            let total = ProviderHTTPClient.doubleValue(block["totalAllowance"])
            let remPct: Double?
            if let r = ratio, r >= 0, r <= 1.01, !(r <= 0 && (used ?? 0) > 0) {
                remPct = max(0, min(100, (1.0 - r) * 100.0))
            } else if let u = used, let t = total, t > 0, t <= 1e12 {
                remPct = ProviderHTTPClient.remainingPercent(used: u, limit: t)
            } else {
                remPct = nil
            }
            if let remPct {
                windows.append(QuotaWindow(label: label, remainingPercent: remPct, resetsAt: end, isPrimary: windows.isEmpty, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: remPct <= 0.05))
            }
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.factory, message: "Factory 未返回可用额度")
        }
        return QuotaSnapshot(agentID: .factory, remainingPercent: primary.remainingPercent, planTier: planName, primaryLabel: primary.label, resetsAt: end, windows: windows, sourceDescription: "Factory API")
    }

    // MARK: 4. Kilo Code — `app.kilo.ai/api/trpc/user.getCreditBlocks,kiloPass.getState`
    private static func fetchKiloCode() async -> QuotaSnapshot {
        let token: String? = ProviderCredentialStore.shared.apiKey(for: .kilocode) ?? {
            let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/kilo/auth.json")
            guard let data = try? Data(contentsOf: file),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let kilo = obj["kilo"] as? [String: Any] else { return nil }
            return ProviderHTTPClient.stringValue(kilo["access"])
        }()
        guard let token else { return missingKeySnapshot(.kilocode)! }
        var comps = URLComponents(string: "https://app.kilo.ai/api/trpc/user.getCreditBlocks,kiloPass.getState")!
        comps.queryItems = [
            URLQueryItem(name: "batch", value: "1"),
            URLQueryItem(name: "input", value: #"{"0":{"json":null},"1":{"json":null}}"#)
        ]
        switch await get(.kilocode, url: comps.url!, bearer: token) {
        case .failure(let snap): return snap
        case .success(let resp): return parseKiloCode(resp.data)
        }
    }

    public static func parseKiloCode(_ data: Data) -> QuotaSnapshot {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else {
            return ProviderHTTPClient.unavailable(.kilocode, message: "Kilo Code 响应无法解析")
        }
        let arr: [[String: Any]?] = {
            if let a = raw as? [Any] { return (0..<2).map { $0 < a.count ? a[$0] as? [String: Any] : nil } }
            if let d = raw as? [String: Any] { return [d["0"] as? [String: Any], d["1"] as? [String: Any]] }
            return []
        }()
        func unwrap(_ entry: [String: Any]?) -> [String: Any]? {
            guard let data = ProviderHTTPClient.dict(entry, "result", "data") else { return nil }
            return (data["json"] as? [String: Any]) ?? data
        }
        let blocks = unwrap(arr.first ?? nil)
        let pass = unwrap(arr.count > 1 ? arr[1] : nil)

        var balanceUSD: Double?
        if let blocks {
            if let mUsd = ProviderHTTPClient.doubleValue(blocks["totalBalance_mUsd"]) {
                balanceUSD = mUsd / 1_000_000.0
            } else if let list = blocks["creditBlocks"] as? [[String: Any]] {
                let sum = list.compactMap { ProviderHTTPClient.doubleValue($0["balance_mUsd"]) }.reduce(0, +)
                if !list.isEmpty { balanceUSD = sum / 1_000_000.0 }
            }
        }

        var windows: [QuotaWindow] = []
        var planName = "Kilo Code"
        if let sub = pass?["subscription"] as? [String: Any] {
            let tierMap = ["tier_19": "Starter", "tier_49": "Pro", "tier_199": "Expert"]
            if let t = sub["tier"] as? String { planName = tierMap[t] ?? "Kilo Pass" }
            if let used = ProviderHTTPClient.doubleValue(sub["currentPeriodUsageUsd"]),
               let base = ProviderHTTPClient.doubleValue(sub["currentPeriodBaseCreditsUsd"]) {
                let bonus = ProviderHTTPClient.doubleValue(sub["currentPeriodBonusCreditsUsd"]) ?? 0
                let size = base + max(0, bonus)
                if size > 0 {
                    windows.append(QuotaWindow(
                        label: "Kilo Pass 周期额度",
                        remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: size),
                        resetsAt: QuotaSnapshot.parseValidResetDate(from: sub["nextBillingAt"]),
                        isPrimary: true,
                        windowSeconds: 30 * 86_400,
                        reportsLength: false,
                        isExhausted: used >= size
                    ))
                }
            }
        }

        if let bal = balanceUSD {
            return ProviderHTTPClient.currencySnapshot(
                agentID: .kilocode,
                planTier: planName,
                windowLabel: "Kilo Credits 余额",
                currency: "USD",
                balance: bal,
                windows: windows,
                sourceDescription: "Kilo Code API"
            )
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.kilocode, message: "Kilo Code 未返回积分或订阅信息")
        }
        return QuotaSnapshot(agentID: .kilocode, remainingPercent: primary.remainingPercent, planTier: planName, primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "Kilo Code API")
    }

    // MARK: 5. Synthetic — `GET https://api.synthetic.new/v2/quotas`
    private static func fetchSynthetic() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .synthetic) else { return missingKeySnapshot(.synthetic)! }
        switch await get(.synthetic, url: URL(string: "https://api.synthetic.new/v2/quotas")!, bearer: key) {
        case .failure(let snap): return snap
        case .success(let resp): return parseSynthetic(resp.data)
        }
    }

    public static func parseSynthetic(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.synthetic, message: "Synthetic 响应无法解析")
        }
        let body = (root["rollingFiveHourLimit"] != nil || root["weeklyTokenLimit"] != nil) ? root : ((root["data"] as? [String: Any]) ?? root)
        var windows: [QuotaWindow] = []

        if let slot = body["rollingFiveHourLimit"] as? [String: Any],
           let maxV = ProviderHTTPClient.doubleValue(slot["max"]), maxV > 0,
           let rem = ProviderHTTPClient.doubleValue(slot["remaining"]) {
            windows.append(QuotaWindow(
                label: "5 小时滚动额度",
                remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: maxV),
                isPrimary: true,
                windowSeconds: 5 * 3600,
                reportsLength: true,
                isExhausted: (ProviderHTTPClient.boolValue(slot["limited"]) ?? false) || rem <= 0
            ))
        }
        if let slot = body["weeklyTokenLimit"] as? [String: Any] {
            let pct: Double? = ProviderHTTPClient.doubleValue(slot["percentRemaining"]) ?? {
                guard let m = ProviderHTTPClient.doubleValue(slot["maxCredits"]), m > 0,
                      let r = ProviderHTTPClient.doubleValue(slot["remainingCredits"]) else { return nil }
                return ProviderHTTPClient.remainingPercent(remaining: r, limit: m)
            }()
            if let pct {
                windows.append(QuotaWindow(
                    label: "每周 Token 额度",
                    remainingPercent: pct,
                    isPrimary: windows.isEmpty,
                    windowSeconds: 7 * 86_400,
                    reportsLength: true,
                    isExhausted: (ProviderHTTPClient.boolValue(slot["limited"]) ?? false) || pct <= 0.05
                ))
            }
        }
        if let hourly = ProviderHTTPClient.dict(body, "search", "hourly"),
           let limit = ProviderHTTPClient.doubleValue(hourly["limit"]), limit > 0 {
            let used = ProviderHTTPClient.doubleValue(hourly["requests"])
            let rem = ProviderHTTPClient.doubleValue(hourly["remaining"])
            let pct = used.map { ProviderHTTPClient.remainingPercent(used: $0, limit: limit) }
                ?? rem.map { ProviderHTTPClient.remainingPercent(remaining: $0, limit: limit) }
            if let pct {
                windows.append(QuotaWindow(
                    label: "每小时搜索",
                    remainingPercent: pct,
                    resetsAt: QuotaSnapshot.parseValidResetDate(from: hourly["renewsAt"]),
                    isPrimary: windows.isEmpty,
                    windowSeconds: 3600,
                    reportsLength: true,
                    isExhausted: pct <= 0.05
                ))
            }
        }
        guard let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows.first else {
            return ProviderHTTPClient.unavailable(.synthetic, message: "Synthetic 未返回有效配额")
        }
        return QuotaSnapshot(
            agentID: .synthetic,
            remainingPercent: primary.remainingPercent,
            planTier: ProviderHTTPClient.stringValue(body["plan"]) ?? "Synthetic",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            sourceDescription: "Synthetic API"
        )
    }

    // MARK: 6. ElevenLabs — `GET https://api.elevenlabs.io/v1/user/subscription` (`xi-api-key`)
    private static func fetchElevenLabs() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .elevenlabs)
            ?? ProcessInfo.processInfo.environment["ELEVENLABS_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty else {
            return missingKeySnapshot(.elevenlabs)!
        }
        switch await get(.elevenlabs, url: URL(string: "https://api.elevenlabs.io/v1/user/subscription")!, extraHeaders: ["xi-api-key": key], secrets: [key]) {
        case .failure(let snap): return snap
        case .success(let resp): return parseElevenLabs(resp.data)
        }
    }

    public static func parseElevenLabs(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let used = ProviderHTTPClient.doubleValue(root["character_count"]),
              let limit = ProviderHTTPClient.doubleValue(root["character_limit"]), limit > 0 else {
            return ProviderHTTPClient.unavailable(.elevenlabs, message: "ElevenLabs 订阅响应无法解析")
        }
        let pct = ProviderHTTPClient.remainingPercent(used: used, limit: limit)
        let rem = max(0, limit - used)
        let reset = QuotaSnapshot.parseValidResetDate(from: root["next_character_count_reset_unix"])
        let tier = ProviderHTTPClient.stringValue(root["tier"])?.replacingOccurrences(of: "_", with: " ").capitalized ?? "ElevenLabs"
        return QuotaSnapshot(
            agentID: .elevenlabs,
            remainingPercent: pct,
            creditsRemaining: Int(rem.rounded()),
            creditsTotal: Int(limit.rounded()),
            planTier: tier,
            primaryLabel: "语音字符额度",
            resetsAt: reset,
            windows: [QuotaWindow(label: "语音字符额度", remainingPercent: pct, resetsAt: reset, isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: used >= limit)],
            subtitle: "剩 \(ProviderHTTPClient.formatCompactNumber(rem)) / \(ProviderHTTPClient.formatCompactNumber(limit)) 字符",
            sourceDescription: "ElevenLabs API"
        )
    }

    // MARK: 7. Warp — GraphQL `GetRequestLimitInfo`
    private static func fetchWarp(isWorking: Bool) async -> QuotaSnapshot? {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .warp) else { return nil }
        let ver = ProcessInfo.processInfo.operatingSystemVersion
        let os = "\(ver.majorVersion).\(ver.minorVersion).\(ver.patchVersion)"
        let query = """
        query GetRequestLimitInfo($requestContext: RequestContext!) {
          user(requestContext: $requestContext) {
            __typename
            ... on UserOutput {
              user {
                requestLimitInfo { isUnlimited nextRefreshTime requestLimit requestsUsedSinceLastRefresh }
                bonusGrants { requestCreditsGranted requestCreditsRemaining expiration }
                workspaces { bonusGrantsInfo { grants { requestCreditsGranted requestCreditsRemaining expiration } } }
              }
            }
          }
        }
        """
        let body: [String: Any] = [
            "operationName": "GetRequestLimitInfo",
            "query": query,
            "variables": [
                "requestContext": [
                    "clientContext": [String: Any](),
                    "osContext": ["category": "macOS", "name": "macOS", "version": os]
                ]
            ]
        ]
        let headers = [
            "x-warp-client-id": "warp-app",
            "x-warp-os-category": "macOS",
            "x-warp-os-name": "macOS",
            "x-warp-os-version": os,
            "User-Agent": "Warp/1.0"
        ]
        switch await get(.warp, url: URL(string: "https://app.warp.dev/graphql/v2?op=GetRequestLimitInfo")!, bearer: key, method: "POST", extraHeaders: headers, jsonBody: body) {
        case .failure(let snap): return snap
        case .success(let resp): return parseWarp(resp.data, isWorking: isWorking)
        }
    }

    public static func parseWarp(_ data: Data, isWorking: Bool = false) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let user = ProviderHTTPClient.dict(root, "data", "user", "user"),
              let limitInfo = user["requestLimitInfo"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.warp, message: "Warp GraphQL 响应无法解析", isWorking: isWorking)
        }
        var windows: [QuotaWindow] = []
        var remCredits: Int?
        var totCredits: Int?
        if ProviderHTTPClient.boolValue(limitInfo["isUnlimited"]) != true,
           let cap = ProviderHTTPClient.doubleValue(limitInfo["requestLimit"]), cap > 0,
           let used = ProviderHTTPClient.doubleValue(limitInfo["requestsUsedSinceLastRefresh"]) {
            let rem = max(0, cap - used)
            remCredits = Int(rem.rounded())
            totCredits = Int(cap.rounded())
            windows.append(QuotaWindow(
                label: "Warp AI 请求额度",
                remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: cap),
                resetsAt: QuotaSnapshot.parseValidResetDate(from: limitInfo["nextRefreshTime"]),
                isPrimary: true,
                windowSeconds: 30 * 86_400,
                reportsLength: false,
                isExhausted: used >= cap
            ))
        }
        var allGrants: [[String: Any]] = (user["bonusGrants"] as? [[String: Any]]) ?? []
        for ws in (user["workspaces"] as? [[String: Any]]) ?? [] {
            if let g = ProviderHTTPClient.dict(ws, "bonusGrantsInfo")?["grants"] as? [[String: Any]] {
                allGrants.append(contentsOf: g)
            }
        }
        let grantedSum = allGrants.compactMap { ProviderHTTPClient.doubleValue($0["requestCreditsGranted"]) }.reduce(0, +)
        if grantedSum > 0 {
            let remSum = allGrants.compactMap { ProviderHTTPClient.doubleValue($0["requestCreditsRemaining"]) }.reduce(0, +)
            windows.append(QuotaWindow(
                label: "额外加量包",
                remainingPercent: ProviderHTTPClient.remainingPercent(remaining: remSum, limit: grantedSum),
                isPrimary: windows.isEmpty,
                isExhausted: remSum <= 0
            ))
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.warp, message: "Warp 账号为不限量或未配置限额", isWorking: isWorking)
        }
        return QuotaSnapshot(
            agentID: .warp,
            remainingPercent: primary.remainingPercent,
            creditsRemaining: remCredits,
            creditsTotal: totCredits,
            planTier: "Warp",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            isWorking: isWorking,
            sourceDescription: "Warp GraphQL API"
        )
    }

    // MARK: 8. Chutes — `GET https://api.chutes.ai/users/me/subscription_usage`
    private static func fetchChutes() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .chutes) else { return missingKeySnapshot(.chutes)! }
        switch await get(.chutes, url: URL(string: "https://api.chutes.ai/users/me/subscription_usage")!, bearer: key) {
        case .failure(let snap): return snap
        case .success(let resp): return parseChutes(resp.data)
        }
    }

    public static func parseChutes(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.chutes, message: "Chutes 响应无法解析")
        }
        let body = (root["data"] as? [String: Any]) ?? (root["result"] as? [String: Any]) ?? root
        let sub = (body["subscription"] as? [String: Any]) ?? [:]
        var windows: [QuotaWindow] = []

        func parseBlock(_ obj: [String: Any], label: String, secs: Int?, reports: Bool) {
            let reset = QuotaSnapshot.parseValidResetDate(from: obj["reset_at"] ?? obj["resets_at"] ?? obj["resetsAt"] ?? obj["period_end"] ?? obj["window_end"])
            if let usedPct = ProviderHTTPClient.firstDouble(obj, keys: ["percent_used", "percentUsed", "usage_percent", "used_percent"]) {
                let rem = max(0, min(100, 100.0 - usedPct))
                windows.append(QuotaWindow(label: label, remainingPercent: rem, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: reports, isExhausted: rem <= 0.05))
                return
            }
            guard let lim = ProviderHTTPClient.firstDouble(obj, keys: ["limit", "cap", "max", "quota", "monthly_limit", "request_limit"]), lim > 0 else { return }
            let used = ProviderHTTPClient.firstDouble(obj, keys: ["used", "usage", "consumed", "requests", "request_count"])
            let rem = ProviderHTTPClient.firstDouble(obj, keys: ["remaining", "available", "left"])
            if let pct = used.map({ ProviderHTTPClient.remainingPercent(used: $0, limit: lim) }) ?? rem.map({ ProviderHTTPClient.remainingPercent(remaining: $0, limit: lim) }) {
                windows.append(QuotaWindow(label: label, remainingPercent: pct, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: reports, isExhausted: pct <= 0.05))
            }
        }

        for k in ["rolling", "rolling_window", "rolling_4h", "four_hour", "window_4h"] {
            if let obj = body[k] as? [String: Any] {
                let hrs = ProviderHTTPClient.firstDouble(obj, keys: ["window_hours", "period_hours", "duration_hours"]) ?? 4.0
                parseBlock(obj, label: "\(Int(hrs.rounded())) 小时窗口", secs: Int(hrs * 3600), reports: true)
                break
            }
        }
        for k in ["monthly", "monthly_usage", "billing_period"] {
            if let obj = body[k] as? [String: Any] {
                parseBlock(obj, label: "月度订阅额度", secs: 30 * 86_400, reports: false)
                break
            }
        }
        guard let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows.first else {
            return ProviderHTTPClient.unavailable(.chutes, message: "Chutes 当前无有效订阅配额")
        }
        let plan = ProviderHTTPClient.firstString(sub, keys: ["plan_name", "planName", "plan", "tier"]) ?? "Chutes"
        return QuotaSnapshot(agentID: .chutes, remainingPercent: primary.remainingPercent, planTier: plan, primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "Chutes API")
    }

    // MARK: 9. IBM Bob — `admin/v1/profile` + regional `admin/v1/teams/{team}/users/{user}`
    private static func fetchIBMBob() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .ibmbob) else { return missingKeySnapshot(.ibmbob)! }
        let authHeader = key.split(separator: ".").count == 3 ? "Bearer \(key)" : "Apikey \(key)"
        let profileURL = URL(string: "https://api.us-east.bob.ibm.com/admin/v1/profile")!
        switch await get(.ibmbob, url: profileURL, extraHeaders: ["Authorization": authHeader], secrets: [key]) {
        case .failure(let snap): return snap
        case .success(let resp):
            guard let root = resp.jsonObject, let instances = root["instances"] as? [[String: Any]] else {
                return ProviderHTTPClient.unavailable(.ibmbob, message: "IBM Bob Profile 响应无法解析")
            }
            var totalUsed = 0.0
            var totalBudget = 0.0
            var planNames: [String] = []
            var soonestReset: Date?

            for inst in instances {
                guard let instID = ProviderHTTPClient.stringValue(inst["instance_id"]),
                      let userID = ProviderHTTPClient.stringValue(inst["user_id"]),
                      let teams = inst["teams"] as? [[String: Any]] else { continue }
                let rawDomain = ProviderHTTPClient.stringValue(inst["region_domain"]) ?? "us-east.bob.ibm.com"
                let host = rawDomain.lowercased().hasPrefix("api.") ? rawDomain.lowercased() : "api.\(rawDomain.lowercased())"
                guard host == "bob.ibm.com" || host.hasSuffix(".bob.ibm.com") else { continue }
                if let p = ProviderHTTPClient.stringValue(inst["plan_name"]), !planNames.contains(p) { planNames.append(p) }
                if let r = QuotaSnapshot.parseValidResetDate(from: inst["refresh_at"]) {
                    soonestReset = soonestReset.map { min($0, r) } ?? r
                }
                for t in teams {
                    guard let tid = ProviderHTTPClient.stringValue(t["id"]),
                          let u = URL(string: "https://\(host)/admin/v1/teams/\(tid)/users/\(userID)") else { continue }
                    if case .success(let bResp) = await get(.ibmbob, url: u, extraHeaders: [
                        "Authorization": authHeader,
                        "x-instance-id": instID,
                        "x-team-id": tid
                    ], secrets: [key]), let bObj = bResp.jsonObject {
                        let used = ProviderHTTPClient.doubleValue(bObj["usage"]) ?? 0
                        let limit = ProviderHTTPClient.doubleValue(bObj["budget_limit"]) ?? ProviderHTTPClient.doubleValue(t["budget_limit"]) ?? 0
                        if limit > 0 {
                            totalUsed += used
                            totalBudget += limit
                        }
                    }
                }
            }
            guard totalBudget > 0 else {
                return ProviderHTTPClient.unavailable(.ibmbob, message: "IBM Bob 未检测到团队预算限额")
            }
            let pct = ProviderHTTPClient.remainingPercent(used: totalUsed, limit: totalBudget)
            return QuotaSnapshot(
                agentID: .ibmbob,
                remainingPercent: pct,
                planTier: planNames.isEmpty ? "IBM Bob" : planNames.joined(separator: ", "),
                primaryLabel: "BobCoins 月度预算",
                resetsAt: soonestReset,
                windows: [QuotaWindow(label: "BobCoins 月度预算", remainingPercent: pct, resetsAt: soonestReset, isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: totalUsed >= totalBudget)],
                sourceDescription: "IBM Bob API"
            )
        }
    }

    // MARK: 10. Nous Portal (`~/.hermes/auth.json` or manual token -> `/api/oauth/account`)
    private static func fetchNousPortal() async -> QuotaSnapshot {
        let resolved: (token: String, base: URL)? = {
            if let key = ProviderCredentialStore.shared.apiKey(for: .nousportal) {
                return (key, URL(string: "https://portal.nousresearch.com")!)
            }
            let home = FileManager.default.homeDirectoryForCurrentUser
            for rel in [".hermes/auth.json", ".hermes/shared/nous_auth.json"] {
                guard let data = try? Data(contentsOf: home.appendingPathComponent(rel)),
                      let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
                let candidate = ProviderHTTPClient.dict(root, "providers", "nous") ?? root
                if let tok = ProviderHTTPClient.stringValue(candidate["access_token"]) {
                    let portal: URL = {
                        if let raw = ProviderHTTPClient.stringValue(candidate["portal_base_url"]),
                           let u = URL(string: raw), u.scheme == "https",
                           let h = u.host?.lowercased(), h == "nousresearch.com" || h.hasSuffix(".nousresearch.com") {
                            return u
                        }
                        return URL(string: "https://portal.nousresearch.com")!
                    }()
                    return (tok, portal)
                }
            }
            return nil
        }()
        guard let resolved else { return missingKeySnapshot(.nousportal)! }
        let url = resolved.base.appendingPathComponent("api/oauth/account")
        switch await get(.nousportal, url: url, bearer: resolved.token) {
        case .failure(let snap): return snap
        case .success(let resp): return parseNousPortal(resp.data)
        }
    }

    public static func parseNousPortal(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.nousportal, message: "Nous Portal 响应无法解析")
        }
        let sub = (root["subscription"] as? [String: Any]) ?? [:]
        let access = (root["paid_service_access"] as? [String: Any]) ?? [:]
        var windows: [QuotaWindow] = []
        if let monthly = ProviderHTTPClient.doubleValue(sub["monthly_credits"]), monthly > 0,
           let rem = ProviderHTTPClient.doubleValue(sub["credits_remaining"]) ?? ProviderHTTPClient.doubleValue(access["subscription_credits_remaining"]) {
            windows.append(QuotaWindow(
                label: "月度订阅积分",
                remainingPercent: ProviderHTTPClient.remainingPercent(remaining: max(0, rem), limit: monthly),
                resetsAt: QuotaSnapshot.parseValidResetDate(from: sub["current_period_end"]),
                isPrimary: true,
                windowSeconds: 30 * 86_400,
                reportsLength: false,
                isExhausted: rem <= 0
            ))
        }
        let bal = ProviderHTTPClient.doubleValue(access["total_usable_credits"])
            ?? ProviderHTTPClient.doubleValue(root["purchased_credits_remaining"])
            ?? ProviderHTTPClient.doubleValue(access["purchased_credits_remaining"])
        let plan = ProviderHTTPClient.stringValue(sub["plan"]) ?? "Nous Portal"
        if let bal {
            return ProviderHTTPClient.currencySnapshot(
                agentID: .nousportal,
                planTier: plan,
                windowLabel: "Nous 可用余额",
                currency: "USD",
                balance: bal,
                windows: windows,
                sourceDescription: "Nous Portal API"
            )
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.nousportal, message: "Nous Portal 未返回积分字段")
        }
        return QuotaSnapshot(agentID: .nousportal, remainingPercent: primary.remainingPercent, planTier: plan, primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "Nous Portal API")
    }

    // MARK: 11. GitKraken AI — `GET https://api.gitkraken.dev/v1/ai-tasks/usage`
    private static func fetchGitKraken(isWorking: Bool) async -> QuotaSnapshot {
        guard let raw = ProviderCredentialStore.shared.apiKey(for: .gitkraken) else { return missingKeySnapshot(.gitkraken)! }
        let token = raw.lowercased().hasPrefix("bearer ") ? String(raw.dropFirst(7)).trimmingCharacters(in: .whitespaces) : raw
        let headers = ["Client-Name": "AgentGauge", "Client-Version": "1.0"]
        switch await get(.gitkraken, url: URL(string: "https://api.gitkraken.dev/v1/ai-tasks/usage")!, bearer: token, extraHeaders: headers) {
        case .failure(let snap): return snap
        case .success(let resp): return parseGitKraken(resp.data, isWorking: isWorking)
        }
    }

    public static func parseGitKraken(_ data: Data, isWorking: Bool = false) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let payload = root["data"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.gitkraken, message: "GitKraken 响应无法解析", isWorking: isWorking)
        }
        let reset = QuotaSnapshot.parseValidResetDate(from: payload["resetsOn"])
        var windows: [QuotaWindow] = []
        if let used = ProviderHTTPClient.doubleValue(payload["used"]),
           let lim = ProviderHTTPClient.doubleValue(payload["limit"]), lim > 0 {
            windows.append(QuotaWindow(label: "个人 AI Tasks", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), resetsAt: reset, isPrimary: true, isExhausted: used >= lim))
        }
        if let org = payload["organization"] as? [String: Any],
           let used = ProviderHTTPClient.doubleValue(org["used"]),
           let lim = ProviderHTTPClient.doubleValue(org["limit"]), lim > 0 {
            windows.append(QuotaWindow(label: "组织共享池", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), resetsAt: reset, isPrimary: windows.isEmpty, isExhausted: used >= lim))
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.gitkraken, message: "GitKraken 未返回 AI Tasks 限额", isWorking: isWorking)
        }
        return QuotaSnapshot(agentID: .gitkraken, remainingPercent: primary.remainingPercent, planTier: "GitKraken AI", primaryLabel: primary.label, resetsAt: reset, windows: windows, isWorking: isWorking, sourceDescription: "GitKraken API")
    }

    // MARK: 12. xKiro — `GET https://api.xkiro.com/v1/usage`
    private static func fetchXKiro() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .xkiro) else { return missingKeySnapshot(.xkiro)! }
        switch await get(.xkiro, url: URL(string: "https://api.xkiro.com/v1/usage")!, bearer: key) {
        case .failure(let snap): return snap
        case .success(let resp): return parseXKiro(resp.data)
        }
    }

    public static func parseXKiro(_ data: Data, now: Date = Date()) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["object"] as? String) == "usage" else {
            return ProviderHTTPClient.unavailable(.xkiro, message: "xKiro 响应无法解析")
        }
        var windows: [QuotaWindow] = []
        for w in (root["windows"] as? [[String: Any]]) ?? [] {
            guard let secs = ProviderHTTPClient.intValue(w["window_sec"]), secs >= 3600,
                  let spent = ProviderHTTPClient.doubleValue(w["spent_usd"]),
                  let cap = ProviderHTTPClient.doubleValue(w["cap_usd"]), cap > 0 else { continue }
            let reset = ProviderHTTPClient.doubleValue(w["resets_in_sec"]).flatMap { $0 >= 0 ? now.addingTimeInterval($0) : nil }
            let label = secs == 18_000 ? "5 小时窗口" : (secs == 86_400 ? "每日额度" : (secs == 604_800 ? "每周额度" : "\(secs / 3600)h 窗口"))
            windows.append(QuotaWindow(label: label, remainingPercent: ProviderHTTPClient.remainingPercent(used: spent, limit: cap), resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: true, isExhausted: spent >= cap))
        }
        if let free = root["free_tokens"] as? [String: Any],
           let used = ProviderHTTPClient.doubleValue(free["used_today"]),
           let lim = ProviderHTTPClient.doubleValue(free["limit_per_day"]), lim > 0 {
            windows.append(QuotaWindow(label: "每日免费 Token", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), isPrimary: windows.isEmpty, windowSeconds: 86_400, reportsLength: true, isExhausted: used >= lim))
        }
        let walletUSD = ProviderHTTPClient.dict(root, "wallet").flatMap { ProviderHTTPClient.doubleValue($0["balance_usd"]) }
        let plan = ProviderHTTPClient.stringValue(root["plan"])?.capitalized ?? "xKiro"
        if let walletUSD {
            return ProviderHTTPClient.currencySnapshot(agentID: .xkiro, planTier: plan, windowLabel: "xKiro 钱包余额", currency: "USD", balance: walletUSD, windows: windows, sourceDescription: "xKiro API")
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.xkiro, message: "xKiro 未返回限额或钱包余额")
        }
        return QuotaSnapshot(agentID: .xkiro, remainingPercent: primary.remainingPercent, planTier: plan, primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "xKiro API")
    }

    // MARK: 13. Amp — `POST https://ampcode.com/api/internal?userDisplayBalanceInfo`
    private static func fetchAmp() async -> QuotaSnapshot {
        let token: String? = ProviderCredentialStore.shared.apiKey(for: .amp) ?? {
            let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/share/amp/secrets.json")
            guard let data = try? Data(contentsOf: file),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            for (k, v) in obj where k.lowercased().contains("ampcode") || k.lowercased().contains("apikey") {
                if let s = ProviderHTTPClient.stringValue(v) { return s }
            }
            return nil
        }()
        guard let token else { return missingKeySnapshot(.amp)! }
        let url = URL(string: "https://ampcode.com/api/internal?userDisplayBalanceInfo")!
        switch await get(.amp, url: url, bearer: token, method: "POST", jsonBody: ["method": "userDisplayBalanceInfo", "params": [String: String]()]) {
        case .failure(let snap): return snap
        case .success(let resp): return parseAmp(resp.data)
        }
    }

    public static func parseAmp(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.amp, message: "Amp 响应无法解析")
        }
        if ProviderHTTPClient.boolValue(root["ok"]) == false {
            let code = ProviderHTTPClient.dict(root, "error")?["code"] as? String
            if code == "auth-required" { return ProviderHTTPClient.authRejected(.amp, isAPIKey: true) }
            return ProviderHTTPClient.unavailable(.amp, message: "Amp 返回错误（\(code ?? "unknown")）")
        }
        guard let text = ProviderHTTPClient.dict(root, "result")?["displayText"] as? String, !text.isEmpty else {
            return ProviderHTTPClient.unavailable(.amp, message: "Amp 缺少 displayText")
        }
        let cleaned = text.replacingOccurrences(of: "\u{1B}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "**", with: "")
        var windows: [QuotaWindow] = []
        var creditsUSD: Double?
        var planName = "Amp"

        for line in cleaned.split(whereSeparator: \.isNewline).map(String.init) {
            if let m = regexFirst(#"Amp Free:\s*\$?([0-9.,]+)\s*/\s*\$?([0-9.,]+)\s+remaining"#, in: line),
               let rem = Double(m[0].replacingOccurrences(of: ",", with: "")),
               let lim = Double(m[1].replacingOccurrences(of: ",", with: "")), lim > 0 {
                windows.append(QuotaWindow(label: "Amp Free", remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: lim), isPrimary: windows.isEmpty, windowSeconds: 86_400, reportsLength: false, isExhausted: rem <= 0))
            } else if let m = regexFirst(#"Amp Free:\s*([0-9.,]+)\s*%\s+remaining"#, in: line),
                      let remPct = Double(m[0]) {
                windows.append(QuotaWindow(label: "Amp Free", remainingPercent: remPct, isPrimary: windows.isEmpty, windowSeconds: 86_400, reportsLength: true, isExhausted: remPct <= 0.05))
            } else if let m = regexFirst(#"Amp\s+(.+?)\s+Tier:\s*agent usage\s+\$([0-9.,]+)\s+of\s+\$([0-9.,]+)\s+remaining"#, in: line),
                      let rem = Double(m[1].replacingOccurrences(of: ",", with: "")),
                      let lim = Double(m[2].replacingOccurrences(of: ",", with: "")), lim > 0 {
                planName = "Amp \(m[0])"
                windows.append(QuotaWindow(label: "Agent 订阅额度", remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: lim), isPrimary: windows.isEmpty, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: rem <= 0))
            } else if let m = regexFirst(#"Individual credits:\s*\$?([0-9.,]+)\s+remaining"#, in: line),
                      let val = Double(m[0].replacingOccurrences(of: ",", with: "")) {
                creditsUSD = val
            }
        }
        if let creditsUSD {
            return ProviderHTTPClient.currencySnapshot(agentID: .amp, planTier: planName, windowLabel: "Amp 余额", currency: "USD", balance: creditsUSD, windows: windows, sourceDescription: "Amp API")
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.amp, message: "未在 Amp 返回文本中解析到有效额度")
        }
        return QuotaSnapshot(agentID: .amp, remainingPercent: primary.remainingPercent, planTier: planName, primaryLabel: primary.label, windows: windows, sourceDescription: "Amp API")
    }

    // MARK: 14. Codebuff — `POST /api/v1/usage` + `GET /api/user/subscription`
    private static func fetchCodebuff() async -> QuotaSnapshot {
        let resolved: (token: String, isCLI: Bool)? = {
            if let key = ProviderCredentialStore.shared.apiKey(for: .codebuff) { return (key, false) }
            let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/manicode/credentials.json")
            guard let data = try? Data(contentsOf: file),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
            let def = root["default"] as? [String: Any]
            if let tok = ProviderHTTPClient.stringValue(def?["authToken"]) ?? ProviderHTTPClient.stringValue(root["authToken"]) {
                return (tok, true)
            }
            return nil
        }()
        guard let resolved else { return missingKeySnapshot(.codebuff)! }

        let usageURL = URL(string: "https://www.codebuff.com/api/v1/usage")!
        let subURL = URL(string: "https://www.codebuff.com/api/user/subscription")!
        async let uRes = get(.codebuff, url: usageURL, bearer: resolved.token, method: "POST", jsonBody: ["fingerprintId": "agentgauge-usage"])
        async let sRes: ProviderOutcome<ProviderHTTPClient.HTTPResponse>? = resolved.isCLI ? get(.codebuff, url: subURL, bearer: resolved.token) : nil
        let (u, s) = await (uRes, sRes)
        guard case .success(let uResp) = u else {
            if case .failure(let snap) = u { return snap }
            return ProviderHTTPClient.unavailable(.codebuff, message: "Codebuff 请求失败")
        }
        let sData = (try? s?.get())?.data
        return parseCodebuff(usageData: uResp.data, subscriptionData: sData)
    }

    public static func parseCodebuff(usageData: Data, subscriptionData: Data?) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: usageData)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.codebuff, message: "Codebuff 响应无法解析")
        }
        var windows: [QuotaWindow] = []
        var planName = "Codebuff"
        if let used = ProviderHTTPClient.firstDouble(root, keys: ["usage", "used"]),
           let quota = ProviderHTTPClient.firstDouble(root, keys: ["quota", "limit"]), quota > 0 {
            windows.append(QuotaWindow(
                label: "周期积分",
                remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: quota),
                resetsAt: QuotaSnapshot.parseValidResetDate(from: root["next_quota_reset"]),
                isPrimary: true,
                windowSeconds: 30 * 86_400,
                reportsLength: false,
                isExhausted: used >= quota
            ))
        }
        if let subscriptionData,
           let sObj = (try? JSONSerialization.jsonObject(with: subscriptionData)) as? [String: Any] {
            if let rl = sObj["rateLimit"] as? [String: Any],
               let wUsed = ProviderHTTPClient.firstDouble(rl, keys: ["weeklyUsed", "used"]),
               let wLim = ProviderHTTPClient.firstDouble(rl, keys: ["weeklyLimit", "limit"]), wLim > 0 {
                windows.append(QuotaWindow(
                    label: "每周额度",
                    remainingPercent: ProviderHTTPClient.remainingPercent(used: wUsed, limit: wLim),
                    resetsAt: QuotaSnapshot.parseValidResetDate(from: rl["weeklyResetsAt"]),
                    isPrimary: windows.isEmpty,
                    windowSeconds: 7 * 86_400,
                    reportsLength: true,
                    isExhausted: wUsed >= wLim
                ))
            }
            let det = sObj["subscription"] as? [String: Any]
            if let p = ProviderHTTPClient.firstString(det ?? sObj, keys: ["displayName", "tier"]) { planName = p }
        }
        let remBal = ProviderHTTPClient.firstDouble(root, keys: ["remainingBalance", "remaining"])
        guard let primary = windows.first else {
            if let remBal {
                let gauge = remBal <= 0 ? 0.0 : max(4.0, min(98.0, (remBal / (remBal + 500.0)) * 100.0))
                return QuotaSnapshot(agentID: .codebuff, remainingPercent: gauge, creditsRemaining: Int(remBal.rounded()), planTier: planName, primaryLabel: "Codebuff 积分", windows: [QuotaWindow(label: "Codebuff 积分", remainingPercent: gauge, isPrimary: true)], sourceDescription: "Codebuff API")
            }
            return ProviderHTTPClient.unavailable(.codebuff, message: "Codebuff 未返回有效限额")
        }
        return QuotaSnapshot(
            agentID: .codebuff,
            remainingPercent: primary.remainingPercent,
            planTier: planName,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: remBal.map { "剩余积分 \(ProviderHTTPClient.formatCompactNumber($0))" },
            sourceDescription: "Codebuff API"
        )
    }

    // MARK: 15. v0 (Vercel) — `GET https://api.v0.dev/v1/user/billing` + `/v1/rate-limits`
    private static func fetchV0() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .v0) else { return missingKeySnapshot(.v0)! }
        async let bRes = get(.v0, url: URL(string: "https://api.v0.dev/v1/user/billing")!, bearer: key)
        async let rRes = get(.v0, url: URL(string: "https://api.v0.dev/v1/rate-limits")!, bearer: key)
        let (b, r) = await (bRes, rRes)
        guard case .success(let bResp) = b else {
            if case .failure(let snap) = b { return snap }
            return ProviderHTTPClient.unavailable(.v0, message: "v0 请求失败")
        }
        return parseV0(billingData: bResp.data, rateLimitData: (try? r.get())?.data)
    }

    public static func parseV0(billingData: Data, rateLimitData: Data?) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: billingData)) as? [String: Any],
              let d = root["data"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.v0, message: "v0 账单响应无法解析")
        }
        var windows: [QuotaWindow] = []
        let bType = (root["billingType"] as? String) ?? "token"
        if bType == "token",
           let bal = d["balance"] as? [String: Any],
           let total = ProviderHTTPClient.doubleValue(bal["total"]), total > 0,
           let rem = ProviderHTTPClient.doubleValue(bal["remaining"]) {
            let end = QuotaSnapshot.parseValidResetDate(from: ProviderHTTPClient.dict(d, "billingCycle")?["end"])
            windows.append(QuotaWindow(label: "v0 Token 积分", remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: total), resetsAt: end, isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: rem <= 0))
        } else if let lim = ProviderHTTPClient.doubleValue(d["limit"]), lim > 0,
                  let rem = ProviderHTTPClient.doubleValue(d["remaining"]) {
            windows.append(QuotaWindow(label: "v0 账单额度", remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: lim), resetsAt: QuotaSnapshot.parseValidResetDate(from: d["reset"]), isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: rem <= 0))
        }
        if let rateLimitData,
           let rObj = (try? JSONSerialization.jsonObject(with: rateLimitData)) as? [String: Any],
           let lim = ProviderHTTPClient.doubleValue(rObj["limit"]), lim > 0,
           let rem = ProviderHTTPClient.doubleValue(rObj["remaining"]) {
            windows.append(QuotaWindow(label: "消息速率限额", remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: lim), resetsAt: QuotaSnapshot.parseValidResetDate(from: rObj["reset"]), isPrimary: windows.isEmpty, windowSeconds: 86_400, reportsLength: false, isExhausted: rem <= 0))
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.v0, message: "v0 未返回有效额度")
        }
        return QuotaSnapshot(agentID: .v0, remainingPercent: primary.remainingPercent, planTier: "v0", primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "v0 API")
    }

    // MARK: 16. DevPass — `GET https://api.llmgateway.io/v1/key`
    private static func fetchDevPass() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .devpass) else { return missingKeySnapshot(.devpass)! }
        switch await get(.devpass, url: URL(string: "https://api.llmgateway.io/v1/key")!, bearer: key) {
        case .failure(let snap): return snap
        case .success(let resp): return parseDevPass(resp.data)
        }
    }

    public static func parseDevPass(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let key = root["data"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.devpass, message: "DevPass 响应无法解析")
        }
        let planRaw = ProviderHTTPClient.stringValue(key["devPlan"]) ?? "none"
        var windows: [QuotaWindow] = []
        if planRaw != "none" {
            if let used = ProviderHTTPClient.doubleValue(key["devPlanPremiumCreditsUsed"]),
               let lim = ProviderHTTPClient.doubleValue(key["devPlanPremiumWeeklyLimit"]), lim > 0 {
                windows.append(QuotaWindow(label: "每周高级额度", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), resetsAt: QuotaSnapshot.parseValidResetDate(from: key["devPlanPremiumWeekResetsAt"]), isPrimary: true, windowSeconds: 7 * 86_400, reportsLength: true, isExhausted: used >= lim))
            }
            if let used = ProviderHTTPClient.doubleValue(key["devPlanCreditsUsed"]),
               let lim = ProviderHTTPClient.doubleValue(key["devPlanCreditsLimit"]), lim > 0 {
                windows.append(QuotaWindow(label: "周期积分", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), isPrimary: windows.isEmpty, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: used >= lim))
            }
        }
        if let used = ProviderHTTPClient.doubleValue(key["usage"]),
           let lim = ProviderHTTPClient.doubleValue(key["limit"]), lim > 0 {
            windows.append(QuotaWindow(label: "Key 总预算", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), isPrimary: windows.isEmpty, isExhausted: used >= lim))
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.devpass, message: planRaw == "none" ? "当前账号未开通 DevPass 套餐" : "DevPass 未返回有效限额")
        }
        let planLabel = planRaw == "none" ? "DevPass" : "DevPass \(planRaw.capitalized)"
        return QuotaSnapshot(agentID: .devpass, remainingPercent: primary.remainingPercent, planTier: planLabel, primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "DevPass API")
    }

    // MARK: 17. Hugging Face ZeroGPU — `GET https://huggingface.co/api/spaces/zero-gpu/quota`
    private static func fetchHuggingFace() async -> QuotaSnapshot {
        let token: String? = ProviderCredentialStore.shared.apiKey(for: .huggingface)
            ?? ProcessInfo.processInfo.environment["HF_TOKEN"]?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
            ?? {
                let path = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cache/huggingface/token")
                guard let text = try? String(contentsOf: path, encoding: .utf8),
                      let line = text.split(whereSeparator: \.isNewline).first else { return nil }
                return String(line).trimmingCharacters(in: CharacterSet(charactersIn: "\"' \t\r\n")).nilIfEmpty
            }()
        guard let token else { return missingKeySnapshot(.huggingface)! }
        switch await get(.huggingface, url: URL(string: "https://huggingface.co/api/spaces/zero-gpu/quota")!, bearer: token) {
        case .failure(let snap): return snap
        case .success(let resp): return parseHuggingFace(resp.data)
        }
    }

    public static func parseHuggingFace(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let base = ProviderHTTPClient.doubleValue(root["base"]), base > 0,
              let cur = ProviderHTTPClient.doubleValue(root["current"]) else {
            return ProviderHTTPClient.unavailable(.huggingface, message: "Hugging Face ZeroGPU 响应无法解析")
        }
        let pct = ProviderHTTPClient.remainingPercent(remaining: cur, limit: base)
        let reset = QuotaSnapshot.parseValidResetDate(from: root["resetsAt"])
        return QuotaSnapshot(
            agentID: .huggingface,
            remainingPercent: pct,
            planTier: "HF ZeroGPU",
            primaryLabel: "ZeroGPU 每日配额",
            resetsAt: reset,
            windows: [QuotaWindow(label: "ZeroGPU 每日配额", remainingPercent: pct, resetsAt: reset, isPrimary: true, windowSeconds: 86_400, reportsLength: false, isExhausted: cur <= 0)],
            subtitle: "剩 \(Int(cur.rounded()))s / \(Int(base.rounded()))s",
            sourceDescription: "Hugging Face API"
        )
    }

    // MARK: 18. ZenMux — `subscription/detail` + `payg/balance`
    private static func fetchZenMux() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .zenmux) else { return missingKeySnapshot(.zenmux)! }
        let subURL = URL(string: "https://zenmux.ai/api/v1/management/subscription/detail")!
        let balURL = URL(string: "https://zenmux.ai/api/v1/management/payg/balance")!
        async let sRes = get(.zenmux, url: subURL, bearer: key)
        async let bRes = get(.zenmux, url: balURL, bearer: key)
        let (s, b) = await (sRes, bRes)
        guard case .success(let sResp) = s else {
            if case .failure(let snap) = s { return snap }
            return ProviderHTTPClient.unavailable(.zenmux, message: "ZenMux 请求失败")
        }
        return parseZenMux(subscriptionData: sResp.data, balanceData: (try? b.get())?.data)
    }

    public static func parseZenMux(subscriptionData: Data, balanceData: Data?) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: subscriptionData)) as? [String: Any],
              ProviderHTTPClient.boolValue(root["success"]) == true,
              let detail = root["data"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.zenmux, message: "ZenMux 响应无法解析")
        }
        var windows: [QuotaWindow] = []
        let defs: [(String, String, Int)] = [("quota_5_hour", "5 小时额度", 5 * 3600), ("quota_7_day", "每周额度", 7 * 86_400)]
        for (k, label, secs) in defs {
            guard let q = detail[k] as? [String: Any],
                  let frac = ProviderHTTPClient.doubleValue(q["usage_percentage"]), frac >= 0 else { continue }
            let usedPct = frac <= 1.0 ? frac * 100.0 : frac
            let rem = max(0, min(100, 100.0 - usedPct))
            windows.append(QuotaWindow(label: label, remainingPercent: rem, resetsAt: QuotaSnapshot.parseValidResetDate(from: q["resets_at"]), isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: true, isExhausted: rem <= 0.05))
        }
        let plan = ProviderHTTPClient.dict(detail, "plan").flatMap { ProviderHTTPClient.stringValue($0["tier"])?.capitalized } ?? "ZenMux"
        var payg: (amount: Double, currency: String)?
        if let balanceData,
           let bRoot = (try? JSONSerialization.jsonObject(with: balanceData)) as? [String: Any],
           ProviderHTTPClient.boolValue(bRoot["success"]) == true,
           let bData = bRoot["data"] as? [String: Any],
           let amount = ProviderHTTPClient.doubleValue(bData["total_credits"]) {
            payg = (amount, ProviderHTTPClient.stringValue(bData["currency"]) ?? "USD")
        }
        if let payg {
            return ProviderHTTPClient.currencySnapshot(agentID: .zenmux, planTier: plan, windowLabel: "ZenMux PAYG 余额", currency: payg.currency, balance: payg.amount, windows: windows, sourceDescription: "ZenMux API")
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.zenmux, message: "ZenMux 未返回有效配额")
        }
        return QuotaSnapshot(agentID: .zenmux, remainingPercent: primary.remainingPercent, planTier: plan, primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "ZenMux API")
    }

    // MARK: 19. Poe — `GET https://api.poe.com/usage/current_balance`
    private static func fetchPoe(isWorking: Bool) async -> QuotaSnapshot? {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .poe) else { return nil }
        switch await get(.poe, url: URL(string: "https://api.poe.com/usage/current_balance")!, bearer: key) {
        case .failure(let snap): return snap
        case .success(let resp): return parsePoe(resp.data, isWorking: isWorking)
        }
    }

    public static func parsePoe(_ data: Data, isWorking: Bool = false) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let pts = ProviderHTTPClient.doubleValue(root["current_point_balance"]) else {
            return ProviderHTTPClient.unavailable(.poe, message: "Poe 积分响应无法解析", isWorking: isWorking)
        }
        let gauge = pts <= 0 ? 0.0 : max(4.0, min(98.0, (pts / (pts + 100_000.0)) * 100.0))
        return QuotaSnapshot(
            agentID: .poe,
            remainingPercent: gauge,
            creditsRemaining: Int(pts.rounded()),
            planTier: "Poe",
            primaryLabel: "Poe 积分余额",
            resetText: "按点计费",
            windows: [QuotaWindow(label: "Poe 积分余额", remainingPercent: gauge, resetText: "\(ProviderHTTPClient.formatCompactNumber(pts)) 积分", isPrimary: true, isExhausted: pts <= 0)],
            subtitle: "剩余 \(ProviderHTTPClient.formatCompactNumber(pts)) 积分",
            isWorking: isWorking,
            sourceDescription: "Poe API"
        )
    }

    // MARK: 20. Aixy — `GET https://api.aixy-gateway.com/v1/usage`
    private static func fetchAixy() async -> QuotaSnapshot {
        guard let key = ProviderCredentialStore.shared.apiKey(for: .aixy) else { return missingKeySnapshot(.aixy)! }
        switch await get(.aixy, url: URL(string: "https://api.aixy-gateway.com/v1/usage")!, bearer: key) {
        case .failure(let snap): return snap
        case .success(let resp): return parseAixy(resp.data)
        }
    }

    public static func parseAixy(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let budgets = root["budgets"] as? [[String: Any]] else {
            return ProviderHTTPClient.unavailable(.aixy, message: "Aixy 响应无法解析")
        }
        let periodMap: [String: (label: String, secs: Int?, reports: Bool)] = [
            "daily": ("每日预算", 86_400, true),
            "weekly": ("每周预算", 7 * 86_400, true),
            "monthly": ("月度预算", 30 * 86_400, false),
            "lifetime": ("总预算", nil, false)
        ]
        var windows: [QuotaWindow] = []
        var subtitles: [String] = []
        for b in budgets {
            guard let interval = b["interval"] as? String, let info = periodMap[interval],
                  let limit = ProviderHTTPClient.doubleValue(b["limit_usd"]), limit > 0 else { continue }
            let avail = b["availability"] as? [String: Any]
            let spent = ProviderHTTPClient.doubleValue(avail?["spent_usd"])
                ?? ProviderHTTPClient.doubleValue(b["spend_usd"])
                ?? 0
            let reserved = ProviderHTTPClient.doubleValue(avail?["reserved_usd"]) ?? 0
            let totalUsed = spent + reserved
            windows.append(QuotaWindow(
                label: info.label,
                remainingPercent: ProviderHTTPClient.remainingPercent(used: totalUsed, limit: limit),
                resetsAt: QuotaSnapshot.parseValidResetDate(from: b["resets_at"]),
                isPrimary: windows.isEmpty,
                windowSeconds: info.secs,
                reportsLength: info.reports,
                isExhausted: totalUsed >= limit
            ))
            if subtitles.count < 2 {
                subtitles.append(String(format: "%@ 剩 $%.2f/$%.2f", info.label, max(0, limit - totalUsed), limit))
            }
        }
        guard let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows.first else {
            return ProviderHTTPClient.unavailable(.aixy, message: "Aixy Key 未配置预算限额")
        }
        return QuotaSnapshot(
            agentID: .aixy,
            remainingPercent: primary.remainingPercent,
            planTier: "Aixy Gateway",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitles.isEmpty ? nil : subtitles.joined(separator: " · "),
            sourceDescription: "Aixy API"
        )
    }

    // MARK: Regex Helper
    private static func regexFirst(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { idx in
            guard match.range(at: idx).location != NSNotFound,
                  let r = Range(match.range(at: idx), in: text) else { return "" }
            return String(text[r]).trimmingCharacters(in: .whitespaces)
        }
    }
}
