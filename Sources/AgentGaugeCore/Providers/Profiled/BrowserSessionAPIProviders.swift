import Foundation

// MARK: - Direct Browser-Cookie HTTP API Providers (17 services)
// Uses active default browser cookies via `BrowserCookieImporter` (or user-pasted Cookie header)
// and hits each service's official JSON / HTML / tRPC / Connect endpoint directly with `NoRedirectSessionDelegate`.
// Covers: Qwen Cloud, Augment Code, T3 Chat, LongCat, ZoomMate, Notion AI, Raycast AI,
// Abacus.AI, Zed, Sakana AI, Mistral (Le Chat), Perplexity, Manus, Replicate, TypeSafe,
// Helmcode (Cloud / NaN Builders), Open Design.

public struct BrowserSessionAPIProvider: LocalQuotaSource {
    public let agentID: AgentID

    public init(agentID: AgentID) {
        self.agentID = agentID
    }

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(agentID)
        switch agentID {
        case .qwencloud: return await Self.fetchQwenCloud()
        case .augment: return await Self.fetchAugment()
        case .t3chat: return await Self.fetchT3Chat()
        case .longcat: return await Self.fetchLongCat()
        case .zoommate: return await Self.fetchZoomMate()
        case .notionai: return await Self.fetchNotionAI(isWorking: isWorking)
        case .raycastai: return await Self.fetchRaycastAI(isWorking: isWorking)
        case .abacus: return await Self.fetchAbacus()
        case .zed: return await Self.fetchZed(isWorking: isWorking)
        case .sakana: return await Self.fetchSakana()
        case .lechat: return await Self.fetchMistral(isWorking: isWorking)
        case .perplexity: return await Self.fetchPerplexity(isWorking: isWorking)
        case .manus: return await Self.fetchManus(isWorking: isWorking)
        case .replicate: return await Self.fetchReplicate()
        case .typesafe: return await Self.fetchTypeSafe()
        case .helmcode: return await Self.fetchHelmcode()
        case .opendesign: return await Self.fetchOpenDesign()
        default: return nil
        }
    }

    private static func missingSessionSnapshot(_ id: AgentID) -> QuotaSnapshot? {
        // Hybrid WebKit-capable legacy agents (`.zed`, `.lechat`, `.perplexity`, `.manus`) return `nil`
        // so `AgentGaugeStore` can still fall back cleanly to `WebSessionQuota` if needed.
        if id.usesWebKitSessionForQuota { return nil }
        return ProviderHTTPClient.unavailable(
            id,
            message: id.localAuthGuidance ?? "请在默认浏览器登录 \(id.shortName) 后点击「登录同步」或粘贴 Cookie",
            source: id.shortName,
            requiresWebLogin: true
        )
    }

    private static func resolveCookies(
        _ id: AgentID,
        url: URL,
        suffixes: [String],
        hosts: [String]? = nil,
        filterNames: [String]? = nil,
        siteID: String? = nil
    ) async -> (header: String, cookies: [ImportedCookieRecord])? {
        guard let res = await ProviderHTTPClient.resolveCookieHeader(
            for: id,
            url: url,
            domainSuffixes: suffixes,
            requestHosts: hosts,
            filterNames: filterNames,
            siteID: siteID
        ) else { return nil }
        return (res.header, res.cookies)
    }

    private static func sendCookieReq(
        _ id: AgentID,
        url: URL,
        method: String = "GET",
        cookie: String,
        extraHeaders: [String: String] = [:],
        jsonBody: Any? = nil,
        rawBody: Data? = nil
    ) async -> ProviderOutcome<ProviderHTTPClient.HTTPResponse> {
        var headers = extraHeaders
        if headers["User-Agent"] == nil {
            headers["User-Agent"] = ProviderHTTPClient.standardBrowserUserAgent
        }
        let req = ProviderHTTPClient.makeRequest(
            url: url,
            method: method,
            cookie: cookie,
            extraHeaders: headers,
            jsonBody: jsonBody,
            rawBody: rawBody
        )
        switch await ProviderHTTPClient.send(req, requestSecrets: [cookie]) {
        case .failure(let err):
            return .failure(ProviderHTTPClient.unavailable(id, message: "网络请求失败：\(err.localizedDescription)"))
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 || (300..<400).contains(resp.statusCode) {
                return .failure(ProviderHTTPClient.authRejected(id, isAPIKey: false, statusCode: resp.statusCode))
            }
            guard (200..<300).contains(resp.statusCode) else {
                return .failure(ProviderHTTPClient.unavailable(id, message: "服务端返回 HTTP \(resp.statusCode)"))
            }
            return .success(resp)
        }
    }

    private static func cookieVal(_ name: String, in cookies: [ImportedCookieRecord]) -> String? {
        cookies.first(where: { $0.name == name })?.value
    }

    // MARK: 1. Qwen Cloud (`home.qwencloud.com` / `cs-data.qwencloud.com`)
    private static func fetchQwenCloud() async -> QuotaSnapshot {
        let pageURL = URL(string: "https://home.qwencloud.com/billing/subscription/token-plan-individual")!
        guard let info = await resolveCookies(.qwencloud, url: pageURL, suffixes: ["qwencloud.com"], hosts: ["home.qwencloud.com", "cs-data.qwencloud.com"]) else {
            return missingSessionSnapshot(.qwencloud)!
        }

        // Resolve `sec_token` from page HTML, cookie, or user info JSON
        var secToken = cookieVal("sec_token", in: info.cookies)
        if secToken == nil,
           case .success(let pageResp) = await sendCookieReq(.qwencloud, url: pageURL, cookie: info.header, extraHeaders: ["Accept": "text/html"]) {
            let html = pageResp.utf8Text
            secToken = regexCapture(#"(?:secToken|sec_token|csrfToken)['"]?\s*[:=]\s*['"]([^'"]+)['"]"#, in: html)
        }
        if secToken == nil,
           let uURL = URL(string: "https://home.qwencloud.com/tool/user/info.json"),
           case .success(let uResp) = await sendCookieReq(.qwencloud, url: uURL, cookie: info.header),
           let obj = uResp.jsonObject {
            secToken = ProviderHTTPClient.firstString(obj, keys: ["secToken", "sec_token", "csrfToken", "token"])
        }
        guard let token = secToken else {
            return ProviderHTTPClient.authRejected(.qwencloud, isAPIKey: false, detail: "Qwen Cloud 会话已过期，请点击「登录同步」")
        }

        let api = "zeldaHttp.apikeyMgr./tokenplan/personal/api/v2/usage"
        var comps = URLComponents(string: "https://cs-data.qwencloud.com/data/api.json")!
        comps.queryItems = [
            URLQueryItem(name: "action", value: "IntlBroadScopeAspnGateway"),
            URLQueryItem(name: "product", value: "sfm_bailian"),
            URLQueryItem(name: "api", value: api),
            URLQueryItem(name: "_v", value: "undefined")
        ]
        var cornerstone: [String: String] = [
            "feTraceId": UUID().uuidString.lowercased(),
            "feURL": pageURL.absoluteString,
            "protocol": "V2",
            "console": "ONE_CONSOLE",
            "productCode": "p_efm",
            "domain": "home.qwencloud.com",
            "consoleSite": "QWENCLOUD",
            "xsp_lang": "en-US"
        ]
        if let cna = cookieVal("cna", in: info.cookies) { cornerstone["X-Anonymous-Id"] = cna }
        let paramsObj: [String: Any] = ["Api": api, "V": "1.0", "Data": ["cornerstoneParam": cornerstone]]
        let paramsStr = (try? JSONSerialization.data(withJSONObject: paramsObj)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        let formBody = formEncode([
            ("product", "sfm_bailian"),
            ("action", "IntlBroadScopeAspnGateway"),
            ("sec_token", token),
            ("region", "ap-southeast-1"),
            ("language", "en-US"),
            ("params", paramsStr)
        ])
        var headers: [String: String] = [
            "Content-Type": "application/x-www-form-urlencoded",
            "Origin": "https://home.qwencloud.com",
            "Referer": pageURL.absoluteString,
            "X-Requested-With": "XMLHttpRequest"
        ]
        if let csrf = cookieVal("login_aliyunid_csrf", in: info.cookies) ?? cookieVal("csrf", in: info.cookies) {
            headers["x-xsrf-token"] = csrf
            headers["x-csrf-token"] = csrf
        }
        switch await sendCookieReq(.qwencloud, url: comps.url!, method: "POST", cookie: info.header, extraHeaders: headers, rawBody: formBody) {
        case .failure(let snap): return snap
        case .success(let resp):
            if let snap = AlibabaTokenPlanProvider.parseCLIOutput(resp.data, sourceLabel: "Qwen Cloud API") {
                return QuotaSnapshot(
                    agentID: .qwencloud,
                    remainingPercent: snap.remainingPercent,
                    planTier: "Qwen Cloud",
                    primaryLabel: snap.primaryLabel,
                    resetsAt: snap.resetsAt,
                    windows: snap.windows,
                    sourceDescription: "Qwen Cloud API"
                )
            }
            return ProviderHTTPClient.unavailable(.qwencloud, message: "Qwen Cloud 当前无有效 Token Plan 额度", requiresWebLogin: true)
        }
    }

    // MARK: 2. Augment Code (`app.augmentcode.com/api/{credits,subscription}`)
    private static func fetchAugment() async -> QuotaSnapshot {
        let creditsURL = URL(string: "https://app.augmentcode.com/api/credits")!
        let subURL = URL(string: "https://app.augmentcode.com/api/subscription")!
        guard let info = await resolveCookies(.augment, url: creditsURL, suffixes: ["augmentcode.com"]) else {
            return missingSessionSnapshot(.augment)!
        }
        async let cRes = sendCookieReq(.augment, url: creditsURL, cookie: info.header)
        async let sRes = sendCookieReq(.augment, url: subURL, cookie: info.header)
        let (c, s) = await (cRes, sRes)
        guard case .success(let cResp) = c else {
            if case .failure(let snap) = c { return snap }
            return ProviderHTTPClient.unavailable(.augment, message: "Augment 请求失败")
        }
        return parseAugment(creditsData: cResp.data, subscriptionData: (try? s.get())?.data)
    }

    public static func parseAugment(creditsData: Data, subscriptionData: Data?) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: creditsData)) as? [String: Any],
              let used = ProviderHTTPClient.doubleValue(root["usageUnitsConsumedThisBillingCycle"]),
              let avail = ProviderHTTPClient.doubleValue(root["usageUnitsAvailable"]), avail > 0 else {
            return ProviderHTTPClient.unavailable(.augment, message: "Augment 响应无法解析")
        }
        let subObj = subscriptionData.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }
        let plan = subObj.flatMap { ProviderHTTPClient.stringValue($0["planName"]) } ?? "Augment"
        let reset = QuotaSnapshot.parseValidResetDate(from: subObj?["billingPeriodEnd"])
        let rem = max(0, avail - used)
        let pct = ProviderHTTPClient.remainingPercent(used: used, limit: avail)
        return QuotaSnapshot(
            agentID: .augment,
            remainingPercent: pct,
            creditsRemaining: Int(rem.rounded()),
            creditsTotal: Int(avail.rounded()),
            planTier: plan,
            primaryLabel: "Augment 积分",
            resetsAt: reset,
            windows: [QuotaWindow(label: "Augment 积分", remainingPercent: pct, resetsAt: reset, isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: used >= avail)],
            subtitle: "剩 \(ProviderHTTPClient.formatCompactNumber(rem))/\(ProviderHTTPClient.formatCompactNumber(avail))",
            sourceDescription: "Augment API"
        )
    }

    // MARK: 3. T3 Chat (`https://t3.chat/api/trpc/getCustomerData`)
    private static func fetchT3Chat() async -> QuotaSnapshot {
        var comps = URLComponents(string: "https://t3.chat/api/trpc/getCustomerData")!
        comps.queryItems = [
            URLQueryItem(name: "batch", value: "1"),
            URLQueryItem(name: "input", value: #"{"0":{"json":{"sessionId":null},"meta":{"values":{"sessionId":["undefined"]}}}}"#)
        ]
        guard let url = comps.url,
              let info = await resolveCookies(.t3chat, url: url, suffixes: ["t3.chat"]) else {
            return missingSessionSnapshot(.t3chat)!
        }
        let headers = [
            "Accept": "*/*",
            "Origin": "https://t3.chat",
            "Referer": "https://t3.chat/settings/customization",
            "trpc-accept": "application/jsonl",
            "x-trpc-source": "web-client",
            "x-trpc-batch": "true"
        ]
        switch await sendCookieReq(.t3chat, url: url, cookie: info.header, extraHeaders: headers) {
        case .failure(let snap): return snap
        case .success(let resp): return parseT3Chat(resp.data)
        }
    }

    public static func parseT3Chat(_ data: Data) -> QuotaSnapshot {
        let text = String(decoding: data, as: UTF8.self)
        var customer: [String: Any]?
        for line in text.split(whereSeparator: \.isNewline) {
            if let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)),
               let hit = AlibabaTokenPlanProvider.findFirstDict(in: obj, containingAnyOf: ["usageFourHourPercentage", "usageMonthPercentage"]) {
                customer = hit
                break
            }
        }
        guard let customer else {
            return ProviderHTTPClient.unavailable(.t3chat, message: "T3 Chat 响应无法解析", requiresWebLogin: true)
        }
        var windows: [QuotaWindow] = []
        if let pctUsed = ProviderHTTPClient.doubleValue(customer["usageFourHourPercentage"]) {
            let rem = max(0, min(100, 100.0 - pctUsed))
            let reset = QuotaSnapshot.parseValidResetDate(from: customer["usageFourHourNextResetAt"] ?? customer["usageWindowNextResetAt"])
            windows.append(QuotaWindow(label: "4 小时额度", remainingPercent: rem, resetsAt: reset, isPrimary: true, windowSeconds: 4 * 3600, reportsLength: true, isExhausted: pctUsed >= 100))
        }
        if let pctUsed = ProviderHTTPClient.doubleValue(customer["usageMonthPercentage"]) {
            let rem = max(0, min(100, 100.0 - pctUsed))
            let reset = QuotaSnapshot.parseValidResetDate(from: ProviderHTTPClient.dict(customer, "subscription")?["currentPeriodEnd"])
            windows.append(QuotaWindow(label: "月度额度", remainingPercent: rem, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: pctUsed >= 100))
        }
        guard let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows.first else {
            return ProviderHTTPClient.unavailable(.t3chat, message: "T3 Chat 未返回限额数据")
        }
        let plan = ProviderHTTPClient.dict(customer, "subscription").flatMap { ProviderHTTPClient.stringValue($0["productName"]) }
            ?? ProviderHTTPClient.stringValue(customer["subTier"])
            ?? "T3 Chat"
        return QuotaSnapshot(agentID: .t3chat, remainingPercent: primary.remainingPercent, planTier: plan, primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "T3 Chat API")
    }

    // MARK: 4. Meituan LongCat (`longcat.chat`)
    private static func fetchLongCat() async -> QuotaSnapshot {
        let userURL = URL(string: "https://longcat.chat/api/v1/user-current")!
        guard let info = await resolveCookies(.longcat, url: userURL, suffixes: ["longcat.chat"]) else {
            return missingSessionSnapshot(.longcat)!
        }
        let headers = ["Origin": "https://longcat.chat", "Referer": "https://longcat.chat/platform/usage"]
        switch await sendCookieReq(.longcat, url: userURL, cookie: info.header, extraHeaders: headers) {
        case .failure(let snap): return snap
        case .success: break
        }

        let packsURL = URL(string: "https://longcat.chat/api/pay/quota/metering/token-packs/summary")!
        let usageURL = URL(string: "https://longcat.chat/api/lc-platform/v1/tokenUsage")!
        let fuelURL = URL(string: "https://longcat.chat/api/lc-platform/v1/pending-fuel-packages")!

        let packsObj = (try? await sendCookieReq(.longcat, url: packsURL, method: "POST", cookie: info.header, extraHeaders: headers, jsonBody: [String: String]()).get())?.jsonObject
        let usageObj = (try? await sendCookieReq(.longcat, url: usageURL, cookie: info.header, extraHeaders: headers).get())?.jsonObject
        let fuelObj = (try? await sendCookieReq(.longcat, url: fuelURL, cookie: info.header, extraHeaders: headers).get())?.jsonObject

        return parseLongCat(packs: packsObj, usage: usageObj, fuel: fuelObj)
    }

    public static func parseLongCat(packs: [String: Any]?, usage: [String: Any]?, fuel: [String: Any]?) -> QuotaSnapshot {
        var windows: [QuotaWindow] = []
        let pData = (packs?["data"] as? [String: Any]) ?? packs
        if let lot = pData?["currentLot"] as? [String: Any],
           (lot["status"] as? String)?.uppercased() == "ACTIVE",
           let total = ProviderHTTPClient.doubleValue(lot["totalToken"]), total > 0,
           let used = ProviderHTTPClient.doubleValue(lot["consumedToken"]) {
            windows.append(QuotaWindow(label: "Token 套餐", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: total), isPrimary: true, isExhausted: used >= total))
        } else if let uRoot = (usage?["data"] as? [String: Any]) ?? usage {
            let uObj = (uRoot["usage"] as? [String: Any]) ?? uRoot
            if let total = ProviderHTTPClient.doubleValue(uObj["totalToken"]), total > 0 {
                let used = ProviderHTTPClient.doubleValue(uObj["usedToken"])
                    ?? ProviderHTTPClient.doubleValue(uObj["availableToken"]).map { max(0, total - $0) }
                if let used {
                    windows.append(QuotaWindow(label: "Token 额度", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: total), isPrimary: true, isExhausted: used >= total))
                }
            }
        }
        if let fData = (fuel?["data"] as? [String: Any]) ?? fuel,
           let total = ProviderHTTPClient.doubleValue(fData["totalQuota"]), total > 0,
           let list = fData["list"] as? [[String: Any]] {
            let rem = list.compactMap { ProviderHTTPClient.doubleValue($0["availableToken"]) }.reduce(0, +)
            windows.append(QuotaWindow(label: "加油包额度", remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: total), isPrimary: windows.isEmpty, isExhausted: rem <= 0))
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.longcat, message: "LongCat 当前无有效 Token 额度")
        }
        return QuotaSnapshot(agentID: .longcat, remainingPercent: primary.remainingPercent, planTier: "LongCat", primaryLabel: primary.label, windows: windows, sourceDescription: "LongCat API")
    }

    // MARK: 5. ZoomMate (`ai.zoom.us` / `zoommate.zoom.us`)
    private static func fetchZoomMate() async -> QuotaSnapshot {
        let probeURL = URL(string: "https://zoommate.zoom.us/")!
        guard let info = await resolveCookies(.zoommate, url: probeURL, suffixes: ["zoom.us"], hosts: ["zoommate.zoom.us", "ai.zoom.us"]) else {
            return missingSessionSnapshot(.zoommate)!
        }
        let headers = ["Origin": "https://zoommate.zoom.us", "Referer": "https://zoommate.zoom.us"]
        for host in ["ai.zoom.us", "zoommate.zoom.us"] {
            guard let loginURL = URL(string: "https://\(host)/ai-computer/api/v1/login/?continue=https://zoommate.zoom.us/"),
                  let statusURL = URL(string: "https://\(host)/ai-computer/api/v1/credits/status") else { continue }
            guard case .success(let lResp) = await sendCookieReq(.zoommate, url: loginURL, cookie: info.header, extraHeaders: headers),
                  let nak = ProviderHTTPClient.dict(lResp.jsonObject, "data").flatMap({ ProviderHTTPClient.stringValue($0["nak"]) }) else {
                continue
            }
            var statusHeaders = headers
            statusHeaders["Authorization"] = "Bearer \(nak)"
            if case .success(let sResp) = await sendCookieReq(.zoommate, url: statusURL, cookie: info.header, extraHeaders: statusHeaders),
               let snap = parseZoomMate(sResp.data) {
                return snap
            }
        }
        return ProviderHTTPClient.authRejected(.zoommate, isAPIKey: false, detail: "ZoomMate 会话已过期或不可达，请重新登录")
    }

    public static func parseZoomMate(_ data: Data) -> QuotaSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let st = ProviderHTTPClient.dict(root, "data", "credit_status"),
              ProviderHTTPClient.boolValue(st["is_unlimited"]) != true,
              let cap = ProviderHTTPClient.doubleValue(st["budget_cap"]), cap > 0 else { return nil }
        let used = ProviderHTTPClient.doubleValue(st["used_credit"])
            ?? ProviderHTTPClient.doubleValue(st["remaining_credit"]).map { max(0, cap - $0) }
            ?? 0
        let pct = ProviderHTTPClient.remainingPercent(used: used, limit: cap)
        let reset = QuotaSnapshot.parseValidResetDate(from: st["cycle_end_date"])
        let start = QuotaSnapshot.parseValidResetDate(from: st["cycle_start_date"])
        let secs = (start != nil && reset != nil) ? Int(reset!.timeIntervalSince(start!)) : nil
        return QuotaSnapshot(
            agentID: .zoommate,
            remainingPercent: pct,
            planTier: "ZoomMate",
            primaryLabel: "ZoomMate 积分",
            resetsAt: reset,
            windows: [QuotaWindow(label: "ZoomMate 积分", remainingPercent: pct, resetsAt: reset, isPrimary: true, windowSeconds: secs, reportsLength: (secs ?? 0) > 0, isExhausted: ProviderHTTPClient.boolValue(st["is_quota_available"]) == false || used >= cap)],
            sourceDescription: "ZoomMate API"
        )
    }

    // MARK: 6. Notion AI (`app.notion.com/api/v3/{getSpaces,getCreditRateLimitStatus}`)
    private static func fetchNotionAI(isWorking: Bool) async -> QuotaSnapshot {
        let spacesURL = URL(string: "https://app.notion.com/api/v3/getSpaces")!
        let statusURL = URL(string: "https://app.notion.com/api/v3/getCreditRateLimitStatus")!
        guard let info = await resolveCookies(.notionai, url: spacesURL, suffixes: ["notion.so", "notion.com"], hosts: ["app.notion.com", "www.notion.so"], filterNames: ["token_v2"]) else {
            return missingSessionSnapshot(.notionai)!
        }
        let headers = ["Origin": "https://app.notion.com", "Referer": "https://app.notion.com/"]
        let sRes = await sendCookieReq(.notionai, url: spacesURL, method: "POST", cookie: info.header, extraHeaders: headers, jsonBody: [String: String]())
        guard case .success(let sResp) = sRes, let root = sResp.jsonObject else {
            if case .failure(let snap) = sRes { return snap }
            return ProviderHTTPClient.unavailable(.notionai, message: "Notion 空间查询失败", isWorking: isWorking)
        }

        // Choose first business/enterprise workspace (or first space)
        var chosenSpaceID: String?
        var chosenTier: String?
        for (_, val) in root {
            guard let container = val as? [String: Any],
                  let spaces = container["space"] as? [String: Any] else { continue }
            for (sid, rawSpace) in spaces.sorted(by: { $0.key < $1.key }) {
                let outer = (rawSpace as? [String: Any])?["value"] as? [String: Any]
                let fields = (outer?["value"] as? [String: Any]) ?? outer ?? (rawSpace as? [String: Any])
                let id = (fields?["id"] as? String) ?? sid
                let tier = fields?["subscription_tier"] as? String
                if ["business", "enterprise"].contains(tier?.lowercased() ?? "") {
                    chosenSpaceID = id
                    chosenTier = tier?.capitalized
                    break
                }
                if chosenSpaceID == nil {
                    chosenSpaceID = id
                    chosenTier = tier?.capitalized
                }
            }
        }
        guard let spaceID = chosenSpaceID else {
            return ProviderHTTPClient.unavailable(.notionai, message: "未检测到 Notion 工作区", isWorking: isWorking)
        }
        switch await sendCookieReq(.notionai, url: statusURL, method: "POST", cookie: info.header, extraHeaders: headers, jsonBody: ["spaceId": spaceID]) {
        case .failure(let snap): return snap
        case .success(let resp): return parseNotionAI(resp.data, plan: chosenTier, isWorking: isWorking)
        }
    }

    public static func parseNotionAI(_ data: Data, plan: String? = nil, isWorking: Bool = false, now: Date = Date()) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.notionai, message: "Notion AI 响应无法解析", isWorking: isWorking)
        }
        if (root["status"] as? String)?.lowercased() == "not_applicable" {
            return ProviderHTTPClient.unavailable(.notionai, message: "当前 Notion 套餐不含 AI 限额统计", isWorking: isWorking)
        }
        var windows: [QuotaWindow] = []
        if let rolling = root["window"] as? [String: Any],
           let used = ProviderHTTPClient.doubleValue(rolling["used"]),
           let lim = ProviderHTTPClient.doubleValue(rolling["limit"]), lim > 0 {
            let reset = ProviderHTTPClient.doubleValue(root["resetsInSeconds"]).flatMap { $0 >= 0 ? now.addingTimeInterval($0) : nil }
            let token = ProviderHTTPClient.stringValue(rolling["window"]) ?? "滚动窗口"
            windows.append(QuotaWindow(label: "Notion AI (\(token))", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), resetsAt: reset, isPrimary: true, isExhausted: used >= lim))
        }
        if let billing = root["billingPeriodWindow"] as? [String: Any],
           let used = ProviderHTTPClient.doubleValue(billing["used"]),
           let lim = ProviderHTTPClient.doubleValue(billing["limit"]), lim > 0 {
            let reset = QuotaSnapshot.parseValidResetDate(from: billing["periodEndMs"])
            windows.append(QuotaWindow(label: "账单周期额度", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: used >= lim))
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.notionai, message: "Notion AI 未返回额度数据", isWorking: isWorking)
        }
        return QuotaSnapshot(agentID: .notionai, remainingPercent: primary.remainingPercent, planTier: plan.map { "Notion \($0)" } ?? "Notion AI", primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, isWorking: isWorking, sourceDescription: "Notion API")
    }

    // MARK: 7. Raycast AI (`https://www.raycast.com/frontend_api/current_user/ai_credits`)
    private static func fetchRaycastAI(isWorking: Bool) async -> QuotaSnapshot {
        let url = URL(string: "https://www.raycast.com/frontend_api/current_user/ai_credits")!
        guard let info = await resolveCookies(.raycastai, url: url, suffixes: ["raycast.com"]) else {
            return missingSessionSnapshot(.raycastai)!
        }
        let headers = ["Origin": "https://www.raycast.com", "Referer": "https://www.raycast.com/settings"]
        switch await sendCookieReq(.raycastai, url: url, cookie: info.header, extraHeaders: headers) {
        case .failure(let snap): return snap
        case .success(let resp): return parseRaycastAI(resp.data, isWorking: isWorking)
        }
    }

    public static func parseRaycastAI(_ data: Data, isWorking: Bool = false) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let rem = ProviderHTTPClient.doubleValue(root["remaining_balance_credits"]),
              let tot = ProviderHTTPClient.doubleValue(root["total_balance_credits"]), tot > 0 else {
            return ProviderHTTPClient.unavailable(.raycastai, message: "Raycast AI 积分响应无法解析", isWorking: isWorking)
        }
        let pct = ProviderHTTPClient.remainingPercent(remaining: rem, limit: tot)
        let reset = QuotaSnapshot.parseValidResetDate(from: root["next_credits_at"])
        let rawTier = ProviderHTTPClient.dict(root, "funding_subscription").flatMap { ProviderHTTPClient.stringValue($0["tier"]) }
        let plan: String = switch rawTier {
        case "pro": "Raycast Pro"
        case "pro_plus": "Raycast Pro+"
        case "max": "Raycast Max"
        default: "Raycast AI"
        }
        return QuotaSnapshot(
            agentID: .raycastai,
            remainingPercent: pct,
            creditsRemaining: Int(rem.rounded()),
            creditsTotal: Int(tot.rounded()),
            planTier: plan,
            primaryLabel: "AI Credits",
            resetsAt: reset,
            windows: [QuotaWindow(label: "AI Credits", remainingPercent: pct, resetsAt: reset, isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: rem <= 0)],
            subtitle: "剩 \(ProviderHTTPClient.formatCompactNumber(rem))/\(ProviderHTTPClient.formatCompactNumber(tot)) Credits",
            isWorking: isWorking,
            sourceDescription: "Raycast API"
        )
    }

    // MARK: 8. Abacus.AI (`apps.abacus.ai/api/{_getOrganizationComputePoints,_getBillingInfo}`)
    private static func fetchAbacus() async -> QuotaSnapshot {
        let pointsURL = URL(string: "https://apps.abacus.ai/api/_getOrganizationComputePoints")!
        let billingURL = URL(string: "https://apps.abacus.ai/api/_getBillingInfo")!
        guard let info = await resolveCookies(.abacus, url: pointsURL, suffixes: ["abacus.ai"]) else {
            return missingSessionSnapshot(.abacus)!
        }
        async let pRes = sendCookieReq(.abacus, url: pointsURL, cookie: info.header)
        async let bRes = sendCookieReq(.abacus, url: billingURL, method: "POST", cookie: info.header, jsonBody: [String: String]())
        let (p, b) = await (pRes, bRes)
        guard case .success(let pResp) = p else {
            if case .failure(let snap) = p { return snap }
            return ProviderHTTPClient.unavailable(.abacus, message: "Abacus.AI 请求失败")
        }
        return parseAbacus(pointsData: pResp.data, billingData: (try? b.get())?.data)
    }

    public static func parseAbacus(pointsData: Data, billingData: Data?) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: pointsData)) as? [String: Any],
              ProviderHTTPClient.boolValue(root["success"]) == true,
              let res = root["result"] as? [String: Any],
              let total = ProviderHTTPClient.doubleValue(res["totalComputePoints"]), total > 0,
              let left = ProviderHTTPClient.doubleValue(res["computePointsLeft"]) else {
            return ProviderHTTPClient.unavailable(.abacus, message: "Abacus.AI 算力点响应无法解析")
        }
        let bRes = billingData.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["result"] as? [String: Any]
        let plan = bRes.flatMap { ProviderHTTPClient.stringValue($0["currentTier"]) } ?? "Abacus.AI"
        let reset = QuotaSnapshot.parseValidResetDate(from: bRes?["nextBillingDate"])
        let pct = ProviderHTTPClient.remainingPercent(remaining: max(0, left), limit: total)
        return QuotaSnapshot(
            agentID: .abacus,
            remainingPercent: pct,
            creditsRemaining: Int(max(0, left).rounded()),
            creditsTotal: Int(total.rounded()),
            planTier: plan,
            primaryLabel: "Compute Points",
            resetsAt: reset,
            windows: [QuotaWindow(label: "Compute Points", remainingPercent: pct, resetsAt: reset, isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: left <= 0)],
            subtitle: "剩 \(ProviderHTTPClient.formatCompactNumber(left))/\(ProviderHTTPClient.formatCompactNumber(total))",
            sourceDescription: "Abacus.AI API"
        )
    }

    // MARK: 9. Zed (`https://cloud.zed.dev/frontend/billing/usage`)
    private static func fetchZed(isWorking: Bool) async -> QuotaSnapshot? {
        let url = URL(string: "https://cloud.zed.dev/frontend/billing/usage")!
        guard let info = await resolveCookies(.zed, url: url, suffixes: ["zed.dev"], hosts: ["cloud.zed.dev", "zed.dev"]) else {
            return nil
        }
        switch await sendCookieReq(.zed, url: url, cookie: info.header) {
        case .failure(let snap): return snap
        case .success(let resp): return parseZed(resp.data, isWorking: isWorking)
        }
    }

    public static func parseZed(_ data: Data, isWorking: Bool = false) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let usage = root["current_usage"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.zed, message: "Zed 账单响应无法解析", isWorking: isWorking)
        }
        var windows: [QuotaWindow] = []
        var subtitles: [String] = []
        if let pred = usage["edit_predictions"] as? [String: Any],
           let used = ProviderHTTPClient.doubleValue(pred["used"]) {
            let lim = ProviderHTTPClient.doubleValue(pred["limit"])
                ?? (pred["limit"] as? [String: Any]).flatMap { ProviderHTTPClient.doubleValue($0["limited"]) }
            if let lim, lim > 0 {
                windows.append(QuotaWindow(label: "Edit Predictions", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: used >= lim))
                subtitles.append("补全剩 \(Int(max(0, lim - used).rounded()))/\(Int(lim.rounded()))")
            }
        }
        if let spend = usage["token_spend"] as? [String: Any],
           let spentCents = ProviderHTTPClient.doubleValue(spend["spend_in_cents"]),
           let limCents = ProviderHTTPClient.doubleValue(spend["limit_in_cents"]), limCents > 0 {
            windows.append(QuotaWindow(label: "Token 消费限额", remainingPercent: ProviderHTTPClient.remainingPercent(used: spentCents, limit: limCents), isPrimary: windows.isEmpty, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: spentCents >= limCents))
            subtitles.append(String(format: "消费 $%.2f/$%.2f", spentCents / 100.0, limCents / 100.0))
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.zed, message: "Zed 账号暂无活跃限额", isWorking: isWorking)
        }
        let plan = ProviderHTTPClient.stringValue(root["plan"])?.replacingOccurrences(of: "_", with: " ").capitalized ?? "Zed"
        return QuotaSnapshot(
            agentID: .zed,
            remainingPercent: primary.remainingPercent,
            planTier: plan,
            primaryLabel: primary.label,
            windows: windows,
            subtitle: subtitles.isEmpty ? nil : subtitles.joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: "Zed Cloud API"
        )
    }

    // MARK: 10. Sakana AI (`console.sakana.ai/billing`)
    private static func fetchSakana() async -> QuotaSnapshot {
        let billingURL = URL(string: "https://console.sakana.ai/billing")!
        let paygURL = URL(string: "https://console.sakana.ai/billing?tab=payAsYouGo")!
        guard let info = await resolveCookies(.sakana, url: billingURL, suffixes: ["sakana.ai"], filterNames: ["__Secure-authjs.session-token"]) else {
            return missingSessionSnapshot(.sakana)!
        }
        let headers = ["Accept": "text/html,application/xhtml+xml", "Accept-Language": "en-US,en;q=0.9"]
        async let bRes = sendCookieReq(.sakana, url: billingURL, cookie: info.header, extraHeaders: headers)
        async let pRes = sendCookieReq(.sakana, url: paygURL, cookie: info.header, extraHeaders: headers)
        let (b, p) = await (bRes, pRes)
        guard case .success(let bResp) = b else {
            if case .failure(let snap) = b { return snap }
            return ProviderHTTPClient.unavailable(.sakana, message: "Sakana AI 请求失败")
        }
        return parseSakana(billingHTML: bResp.utf8Text, paygHTML: (try? p.get())?.utf8Text)
    }

    public static func parseSakana(billingHTML: String, paygHTML: String?) -> QuotaSnapshot {
        var windows: [QuotaWindow] = []
        let specs: [(marker: String, label: String, secs: Int)] = [
            ("5-hour", "5 小时额度", 5 * 3600),
            ("Weekly", "每周额度", 7 * 86_400)
        ]
        for s in specs {
            if let pctStr = regexCapture(#"<p[^>]*>\s*\#(s.marker)\s*</p>[\s\S]{0,600}?<p[^>]*>\s*([0-9]+(?:\.[0-9]+)?)% used\s*</p>"#, in: billingHTML),
               let usedPct = Double(pctStr) {
                windows.append(QuotaWindow(label: s.label, remainingPercent: max(0, min(100, 100.0 - usedPct)), isPrimary: windows.isEmpty, windowSeconds: s.secs, reportsLength: true, isExhausted: usedPct >= 100))
            }
        }
        let bal: Double? = paygHTML.flatMap { html in
            regexCapture(#"Credit balance[\s\S]{0,900}?\$([0-9][0-9,]*(?:\.[0-9]+)?)"#, in: html)
                .flatMap { Double($0.replacingOccurrences(of: ",", with: "")) }
        }
        if let bal {
            return ProviderHTTPClient.currencySnapshot(agentID: .sakana, planTier: "Sakana AI", windowLabel: "Sakana 余额", currency: "USD", balance: bal, windows: windows, sourceDescription: "Sakana Console")
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.sakana, message: "未在 Sakana 账单页解析到有效额度")
        }
        return QuotaSnapshot(agentID: .sakana, remainingPercent: primary.remainingPercent, planTier: "Sakana AI", primaryLabel: primary.label, windows: windows, sourceDescription: "Sakana Console")
    }

    // MARK: 11. Mistral / Le Chat (`admin.mistral.ai/api/billing/credits` + `/subscription`)
    private static func fetchMistral(isWorking: Bool) async -> QuotaSnapshot? {
        let creditsURL = URL(string: "https://admin.mistral.ai/api/billing/credits")!
        let subURL = URL(string: "https://admin.mistral.ai/subscription")!
        guard let info = await resolveCookies(.lechat, url: creditsURL, suffixes: ["mistral.ai"], hosts: ["admin.mistral.ai", "console.mistral.ai", "chat.mistral.ai"]) else {
            return nil
        }
        let hasOry = info.cookies.contains { $0.name.hasPrefix("ory_session_") }
        guard hasOry else { return nil }
        var headers = ["Origin": "https://admin.mistral.ai", "Referer": "https://admin.mistral.ai/organization/billing"]
        if let csrf = cookieVal("csrftoken", in: info.cookies) { headers["X-CSRFTOKEN"] = csrf }

        async let cRes = sendCookieReq(.lechat, url: creditsURL, cookie: info.header, extraHeaders: headers)
        async let sRes = sendCookieReq(.lechat, url: subURL, cookie: info.header, extraHeaders: headers.merging(["Accept": "text/html"]) { _, new in new })
        let (c, s) = await (cRes, sRes)

        guard case .success(let cResp) = c else { return nil }
        let sHTML = (try? s.get())?.utf8Text
        return parseMistral(creditsData: cResp.data, subscriptionHTML: sHTML, isWorking: isWorking)
    }

    public static func parseMistral(creditsData: Data, subscriptionHTML: String?, isWorking: Bool = false) -> QuotaSnapshot? {
        var windows: [QuotaWindow] = []
        if let html = subscriptionHTML {
            for (key, label) in [("api_budget", "Mistral API 预算"), ("vibe_budget", "Le Chat / Vibe 预算")] {
                if let pctStr = regexCapture(#"\"\#(key)\"\s*:\s*\{[^}]{0,300}\"usage_percentage\"\s*:\s*([0-9]+(?:\.[0-9]+)?)"#, in: html),
                   let usedPct = Double(pctStr) {
                    windows.append(QuotaWindow(label: label, remainingPercent: max(0, min(100, 100.0 - usedPct)), isPrimary: windows.isEmpty, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: usedPct >= 100))
                }
            }
        }
        if let obj = (try? JSONSerialization.jsonObject(with: creditsData)) as? [String: Any],
           let wallet = ProviderHTTPClient.doubleValue(obj["wallet_amount"]) {
            let notes = ProviderHTTPClient.doubleValue(obj["credit_notes_amount"]) ?? 0
            let ongoing = ProviderHTTPClient.doubleValue(obj["ongoing_usage_balance"]) ?? 0
            let avail = max(0, wallet + notes - ongoing)
            let cur = ProviderHTTPClient.stringValue(obj["currency"]) ?? "EUR"
            return ProviderHTTPClient.currencySnapshot(
                agentID: .lechat,
                planTier: "Mistral",
                windowLabel: "Mistral 钱包余额",
                currency: cur,
                balance: avail,
                windows: windows,
                sourceDescription: "Mistral Admin API",
                isWorking: isWorking
            )
        }
        guard let primary = windows.first else { return nil }
        return QuotaSnapshot(agentID: .lechat, remainingPercent: primary.remainingPercent, planTier: "Mistral", primaryLabel: primary.label, windows: windows, isWorking: isWorking, sourceDescription: "Mistral Admin API")
    }

    // MARK: 12. Perplexity (`https://www.perplexity.ai/rest/billing/credits?version=2.18&source=default`)
    private static func fetchPerplexity(isWorking: Bool) async -> QuotaSnapshot? {
        let url = URL(string: "https://www.perplexity.ai/rest/billing/credits?version=2.18&source=default")!
        guard let info = await resolveCookies(.perplexity, url: url, suffixes: ["perplexity.ai"], filterNames: ["__Secure-next-auth.session-token"]) else {
            return nil
        }
        let headers = ["Origin": "https://www.perplexity.ai", "Referer": "https://www.perplexity.ai/account/usage"]
        switch await sendCookieReq(.perplexity, url: url, cookie: info.header, extraHeaders: headers) {
        case .failure: return nil
        case .success(let resp): return parsePerplexity(resp.data, isWorking: isWorking)
        }
    }

    public static func parsePerplexity(_ data: Data, isWorking: Bool = false, now: Date = Date()) -> QuotaSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let grants = (root["credit_grants"] as? [[String: Any]]) ?? (root["creditGrants"] as? [[String: Any]]) else { return nil }
        let live = grants.filter { g in
            guard let exp = ProviderHTTPClient.firstDouble(g, keys: ["expires_at_ts", "expiresAtTs"]) else { return true }
            return Date(timeIntervalSince1970: exp) > now
        }
        let recurring = live.filter { ($0["type"] as? String) == "recurring" }
            .compactMap { ProviderHTTPClient.firstDouble($0, keys: ["amount_cents", "amountCents"]) }
            .reduce(0, +)
        let used = ProviderHTTPClient.firstDouble(root, keys: ["total_usage_cents", "totalUsageCents"])
        var windows: [QuotaWindow] = []
        if recurring > 0, let used {
            let renewal = QuotaSnapshot.parseValidResetDate(from: root["renewal_date_ts"] ?? root["renewalDateTs"])
            windows.append(QuotaWindow(label: "周期 Pro 额度", remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: recurring), resetsAt: renewal, isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: used >= recurring))
        }
        let balanceUSD = ProviderHTTPClient.firstDouble(root, keys: ["balance_cents", "balanceCents"]).map { max(0, $0 / 100.0) }
        if let balanceUSD {
            return ProviderHTTPClient.currencySnapshot(
                agentID: .perplexity,
                planTier: "Perplexity",
                windowLabel: "Perplexity 额度余额",
                currency: "USD",
                balance: balanceUSD,
                windows: windows,
                sourceDescription: "Perplexity API",
                isWorking: isWorking
            )
        }
        guard let primary = windows.first else { return nil }
        return QuotaSnapshot(agentID: .perplexity, remainingPercent: primary.remainingPercent, planTier: "Perplexity", primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, isWorking: isWorking, sourceDescription: "Perplexity API")
    }

    // MARK: 13. Manus (`POST https://api.manus.im/user.v1.UserService/GetAvailableCredits`)
    private static func fetchManus(isWorking: Bool) async -> QuotaSnapshot? {
        let url = URL(string: "https://api.manus.im/user.v1.UserService/GetAvailableCredits")!
        guard let info = await resolveCookies(.manus, url: url, suffixes: ["manus.im"], hosts: ["manus.im", "api.manus.im"], filterNames: ["session_id"]),
              let sessionToken = cookieVal("session_id", in: info.cookies) else {
            return nil
        }
        let req = ProviderHTTPClient.makeRequest(
            url: url,
            method: "POST",
            bearer: sessionToken,
            extraHeaders: [
                "Connect-Protocol-Version": "1",
                "Origin": "https://manus.im",
                "Referer": "https://manus.im/",
                "User-Agent": ProviderHTTPClient.standardBrowserUserAgent
            ],
            jsonBody: [String: String]()
        )
        guard case .success(let resp) = await ProviderHTTPClient.send(req, requestSecrets: [sessionToken]),
              (200..<300).contains(resp.statusCode) else { return nil }
        return parseManus(resp.data, isWorking: isWorking)
    }

    public static func parseManus(_ data: Data, isWorking: Bool = false) -> QuotaSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let credits = (root["data"] as? [String: Any])
            ?? (root["result"] as? [String: Any])
            ?? (root["response"] as? [String: Any])
            ?? (root["availableCredits"] as? [String: Any])
            ?? root

        var windows: [QuotaWindow] = []
        let isDaily = (credits["refreshInterval"] as? String)?.lowercased().contains("daily") == true
        if let size = ProviderHTTPClient.doubleValue(credits["maxRefreshCredits"]), size > 0,
           let left = ProviderHTTPClient.doubleValue(credits["refreshCredits"]) {
            windows.append(QuotaWindow(
                label: isDaily ? "每日刷新积分" : "周期刷新积分",
                remainingPercent: ProviderHTTPClient.remainingPercent(remaining: left, limit: size),
                resetsAt: QuotaSnapshot.parseValidResetDate(from: credits["nextRefreshTime"]),
                isPrimary: true,
                windowSeconds: 86_400,
                reportsLength: isDaily,
                isExhausted: left <= 0
            ))
        }
        if let size = ProviderHTTPClient.doubleValue(credits["proMonthlyCredits"]), size > 0,
           let left = ProviderHTTPClient.doubleValue(credits["periodicCredits"]) {
            windows.append(QuotaWindow(
                label: "Pro 月度积分",
                remainingPercent: ProviderHTTPClient.remainingPercent(remaining: left, limit: size),
                isPrimary: windows.isEmpty,
                windowSeconds: 30 * 86_400,
                reportsLength: false,
                isExhausted: left <= 0
            ))
        }
        let total = ProviderHTTPClient.doubleValue(credits["totalCredits"])
        guard !windows.isEmpty || total != nil else { return nil }
        let primaryPct = windows.first?.remainingPercent ?? (total.map { $0 <= 0 ? 0 : max(4, min(98, ($0 / ($0 + 500.0)) * 100.0)) } ?? 0)
        return QuotaSnapshot(
            agentID: .manus,
            remainingPercent: primaryPct,
            creditsRemaining: total.map { Int($0.rounded()) },
            planTier: "Manus",
            primaryLabel: windows.first?.label ?? "Manus 总积分",
            resetsAt: windows.first?.resetsAt,
            windows: windows.isEmpty ? [QuotaWindow(label: "Manus 总积分", remainingPercent: primaryPct, isPrimary: true)] : windows,
            subtitle: total.map { "可用 \(ProviderHTTPClient.formatCompactNumber($0)) 积分" },
            isWorking: isWorking,
            sourceDescription: "Manus Connect API"
        )
    }

    // MARK: 14. Replicate (`replicate.com/account/billing` -> `/api/{users|organizations}/{name}/unused-credit`)
    private static func fetchReplicate() async -> QuotaSnapshot {
        let billingURL = URL(string: "https://replicate.com/account/billing")!
        guard let info = await resolveCookies(.replicate, url: billingURL, suffixes: ["replicate.com"]) else {
            return missingSessionSnapshot(.replicate)!
        }
        let pageRes = await sendCookieReq(.replicate, url: billingURL, cookie: info.header, extraHeaders: ["Accept": "text/html"])
        guard case .success(let pageResp) = pageRes else {
            if case .failure(let snap) = pageRes { return snap }
            return ProviderHTTPClient.unavailable(.replicate, message: "Replicate 账单页请求失败")
        }
        let html = pageResp.utf8Text
        guard let kind = regexCapture(#"\"kind\"\s*:\s*\"(user|organization)\"[^}]{0,180}\"username\"\s*:\s*\"([^"]+)\""#, in: html),
              let username = regexCapture(#"\"kind\"\s*:\s*\"(?:user|organization)\"[^}]{0,180}\"username\"\s*:\s*\"([^"]+)\""#, in: html) else {
            return ProviderHTTPClient.authRejected(.replicate, isAPIKey: false, detail: "Replicate 未登录或无法识别账户")
        }
        let seg = (kind == "organization") ? "organizations" : "users"
        guard let apiURL = URL(string: "https://replicate.com/api/\(seg)/\(username)/unused-credit") else {
            return ProviderHTTPClient.unavailable(.replicate, message: "Replicate 用户名无效")
        }
        switch await sendCookieReq(.replicate, url: apiURL, cookie: info.header) {
        case .failure(let snap): return snap
        case .success(let resp):
            guard let root = resp.jsonObject, let bal = ProviderHTTPClient.doubleValue(root["unused_credit"]) else {
                return ProviderHTTPClient.unavailable(.replicate, message: "Replicate 当前无预付余额")
            }
            return ProviderHTTPClient.currencySnapshot(agentID: .replicate, planTier: "Replicate", windowLabel: "Replicate 余额", currency: "USD", balance: bal, accountHandle: "@\(username)", sourceDescription: "Replicate API")
        }
    }

    // MARK: 15. TypeSafe (`console.typesafe.ai/settings/billing` Next.js Server Action)
    private static func fetchTypeSafe() async -> QuotaSnapshot {
        let pageURL = URL(string: "https://console.typesafe.ai/settings/billing")!
        guard let info = await resolveCookies(.typesafe, url: pageURL, suffixes: ["typesafe.ai"]) else {
            return missingSessionSnapshot(.typesafe)!
        }
        let pageRes = await sendCookieReq(.typesafe, url: pageURL, cookie: info.header, extraHeaders: ["Accept": "text/html"])
        guard case .success(let pageResp) = pageRes else {
            if case .failure(let snap) = pageRes { return snap }
            return ProviderHTTPClient.unavailable(.typesafe, message: "TypeSafe 请求失败")
        }
        let html = pageResp.utf8Text
        // Discover Next-Action hash for `getBillingOverviewResult`
        let scriptSrcs = regexAll(#"<script\b[^>]*\bsrc=["']([^"']+\.js(?:\?[^"']*)?)["']"#, in: html)
        var actionID: String?
        for src in scriptSrcs.prefix(40) {
            let full = src.hasPrefix("/") ? "https://console.typesafe.ai\(src)" : src
            guard full.hasPrefix("https://console.typesafe.ai/"), let chunkURL = URL(string: full) else { continue }
            if case .success(let cResp) = await ProviderHTTPClient.send(ProviderHTTPClient.makeRequest(url: chunkURL, timeout: 4.0)),
               (200..<300).contains(cResp.statusCode),
               let found = regexCapture(#"\"([0-9a-f]{40,})\"[^)]{0,150}\"getBillingOverviewResult\""#, in: cResp.utf8Text) {
                actionID = found
                break
            }
        }
        guard let actionID else {
            return ProviderHTTPClient.unavailable(.typesafe, message: "未在 TypeSafe 页面定位到账单接口", requiresWebLogin: true)
        }
        let headers = [
            "Origin": "https://console.typesafe.ai",
            "Next-Action": actionID,
            "Accept": "text/x-component",
            "Content-Type": "application/json"
        ]
        switch await sendCookieReq(.typesafe, url: pageURL, method: "POST", cookie: info.header, extraHeaders: headers, rawBody: Data("[]".utf8)) {
        case .failure(let snap): return snap
        case .success(let resp):
            for line in resp.utf8Text.split(whereSeparator: \.isNewline) {
                guard let colon = line.firstIndex(of: ":"),
                      let obj = (try? JSONSerialization.jsonObject(with: Data(line[line.index(after: colon)...].utf8))) as? [String: Any],
                      ProviderHTTPClient.boolValue(obj["ok"]) == true,
                      let billing = ProviderHTTPClient.dict(obj, "data", "billing"),
                      let bal = ProviderHTTPClient.doubleValue(billing["balance"]) else { continue }
                let plan = ProviderHTTPClient.stringValue(billing["plan"])?.replacingOccurrences(of: "_", with: " ").capitalized ?? "TypeSafe"
                return ProviderHTTPClient.currencySnapshot(agentID: .typesafe, planTier: plan, windowLabel: "TypeSafe 余额", currency: "USD", balance: bal, sourceDescription: "TypeSafe API")
            }
            return ProviderHTTPClient.unavailable(.typesafe, message: "TypeSafe 账单响应无法解析")
        }
    }

    // MARK: 16. Helmcode Dual-Site (`cloud-api.helmcode.com` / `cloud-api.nan.builders`)
    private static func fetchHelmcode() async -> QuotaSnapshot {
        let siteID = ProviderCredentialStore.shared.selectedSiteID(for: .helmcode) ?? "cloud"
        let domain = (siteID == "nan") ? "nan.builders" : "helmcode.com"
        let creditsURL = URL(string: "https://cloud-api.\(domain)/api/usage/credits")!
        let quotaURL = URL(string: "https://cloud-api.\(domain)/api/usage/quota")!
        guard let info = await resolveCookies(.helmcode, url: creditsURL, suffixes: [domain], hosts: ["cloud-api.\(domain)", "cloud.\(domain)", domain], siteID: siteID) else {
            return missingSessionSnapshot(.helmcode)!
        }
        let headers = ["Origin": "https://cloud.\(domain)", "Referer": "https://cloud.\(domain)/dashboard"]

        if case .success(let cResp) = await sendCookieReq(.helmcode, url: creditsURL, cookie: info.header, extraHeaders: headers),
           let root = cResp.jsonObject,
           ProviderHTTPClient.boolValue(root["enabled"]) == true,
           let allowance = ProviderHTTPClient.doubleValue(root["allowanceCredits"]), allowance > 0,
           let used = ProviderHTTPClient.doubleValue(root["usedCredits"]) {
            let pct = ProviderHTTPClient.remainingPercent(used: used, limit: allowance)
            let reset = QuotaSnapshot.parseValidResetDate(from: root["periodEnd"])
            return QuotaSnapshot(
                agentID: .helmcode,
                remainingPercent: pct,
                planTier: siteID == "nan" ? "NaN Builders" : "Helmcode Cloud",
                primaryLabel: "周期积分",
                resetsAt: reset,
                windows: [QuotaWindow(label: "周期积分", remainingPercent: pct, resetsAt: reset, isPrimary: true, isExhausted: used >= allowance)],
                subtitle: "剩 \(ProviderHTTPClient.formatCompactNumber(max(0, allowance - used)))/\(ProviderHTTPClient.formatCompactNumber(allowance))",
                sourceDescription: siteID == "nan" ? "NaN Builders API" : "Helmcode API"
            )
        }

        switch await sendCookieReq(.helmcode, url: quotaURL, cookie: info.header, extraHeaders: headers) {
        case .failure(let snap): return snap
        case .success(let qResp):
            guard let root = qResp.jsonObject, let models = root["models"] as? [[String: Any]] else {
                return ProviderHTTPClient.unavailable(.helmcode, message: "Helmcode 配额响应无法解析")
            }
            var windows: [QuotaWindow] = []
            for m in models {
                guard let name = ProviderHTTPClient.stringValue(m["model"]),
                      let cap = ProviderHTTPClient.doubleValue(m["cap"]), cap > 0,
                      let used = ProviderHTTPClient.doubleValue(m["tokensUsed"]) else { continue }
                let hrs = ProviderHTTPClient.intValue(m["windowHours"])
                windows.append(QuotaWindow(
                    label: name,
                    remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: cap),
                    resetsAt: QuotaSnapshot.parseValidResetDate(from: m["periodEnd"]),
                    isPrimary: windows.isEmpty,
                    windowSeconds: hrs.map { $0 * 3600 },
                    reportsLength: hrs != nil,
                    isExhausted: used >= cap
                ))
            }
            guard let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows.first else {
                return ProviderHTTPClient.unavailable(.helmcode, message: "Helmcode 未返回模型限额")
            }
            return QuotaSnapshot(agentID: .helmcode, remainingPercent: primary.remainingPercent, planTier: siteID == "nan" ? "NaN Builders" : "Helmcode Cloud", primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "Helmcode API")
        }
    }

    // MARK: 17. Open Design (`~/.amr/config.json` OR `open-design.ai` session cookie)
    private static func fetchOpenDesign() async -> QuotaSnapshot {
        let defaultBase = URL(string: "https://amr-api.open-design.ai")!
        let localLogin: (key: String, base: URL)? = {
            let file = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".amr/config.json")
            guard let data = try? Data(contentsOf: file),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let prod = ProviderHTTPClient.dict(root, "profiles", "prod"),
                  prod["pendingLogin"] == nil || prod["pendingLogin"] is NSNull,
                  let key = ProviderHTTPClient.stringValue(prod["controlKey"]) else { return nil }
            let base: URL = ProviderHTTPClient.stringValue(prod["apiUrl"]).flatMap(URL.init(string:)).flatMap { u in
                guard u.scheme == "https", let h = u.host?.lowercased(), h == "open-design.ai" || h.hasSuffix(".open-design.ai") else { return nil }
                return u
            } ?? defaultBase
            return (key, base)
        }()

        let cookieInfo = await resolveCookies(.opendesign, url: defaultBase, suffixes: ["open-design.ai"], hosts: ["amr-api.open-design.ai", "open-design.ai"])

        func fetchWith(bearer: String?, cookie: String?, base: URL) async -> QuotaSnapshot? {
            var headers: [String: String] = [:]
            if cookie != nil {
                headers["Origin"] = "https://open-design.ai"
                headers["Referer"] = "https://open-design.ai/cloud/dashboard"
            }
            let wsURL = base.appendingPathComponent("api/v1/workspaces")
            let wsReq = ProviderHTTPClient.makeRequest(url: wsURL, bearer: bearer, cookie: cookie, extraHeaders: headers)
            guard case .success(let wsResp) = await ProviderHTTPClient.send(wsReq, requestSecrets: [bearer, cookie].compactMap { $0 }),
                  (200..<300).contains(wsResp.statusCode),
                  let items = wsResp.jsonObject?["items"] as? [[String: Any]] else { return nil }
            let personal = items.filter { ($0["workspaceType"] as? String) == "personal" }
            guard let wsID = (personal.first(where: { ($0["isDefault"] as? Bool) == true }) ?? personal.first)?["workspaceId"] as? String else { return nil }

            headers["x-vela-workspace-id"] = wsID
            for route in ["coding-plan-usage", "snapshot"] {
                let u = base.appendingPathComponent("api/v1/workspaces/\(wsID)/billing/\(route)")
                let req = ProviderHTTPClient.makeRequest(url: u, bearer: bearer, cookie: cookie, extraHeaders: headers)
                if case .success(let resp) = await ProviderHTTPClient.send(req, requestSecrets: [bearer, cookie].compactMap { $0 }),
                   (200..<300).contains(resp.statusCode),
                   let snap = parseOpenDesign(resp.data) {
                    return snap
                }
            }
            return nil
        }

        if let cookieInfo, let snap = await fetchWith(bearer: nil, cookie: cookieInfo.header, base: defaultBase) { return snap }
        if let localLogin, let snap = await fetchWith(bearer: localLogin.key, cookie: nil, base: localLogin.base) { return snap }
        return missingSessionSnapshot(.opendesign)!
    }

    public static func parseOpenDesign(_ data: Data) -> QuotaSnapshot? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var windows: [QuotaWindow] = []
        let plan = (root["codingPlan"] as? [String: Any]) ?? root
        for w in (plan["windows"] as? [[String: Any]]) ?? [] {
            guard let lim = ProviderHTTPClient.doubleValue(w["limitCredits"]), lim > 0 else { continue }
            let rem = ProviderHTTPClient.doubleValue(w["remainingCredits"])
            let used = ProviderHTTPClient.doubleValue(w["usedCredits"]) ?? rem.map { max(0, lim - $0) }
            guard let used else { continue }
            let secs = ProviderHTTPClient.intValue(w["durationSeconds"])
            let label = secs == 18_000 ? "5 小时额度" : (secs == 86_400 ? "每日额度" : (secs == 604_800 ? "每周额度" : "周期额度"))
            windows.append(QuotaWindow(label: label, remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: lim), resetsAt: QuotaSnapshot.parseValidResetDate(from: w["resetsAt"]), isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: secs != nil, isExhausted: used >= lim))
        }
        for w in (root["designPlanWindows"] as? [[String: Any]]) ?? [] {
            guard let lim = ProviderHTTPClient.doubleValue(w["limitCredits"]), lim > 0,
                  let rem = ProviderHTTPClient.doubleValue(w["remainingCredits"]) else { continue }
            let kind = (w["kind"] as? String) ?? ""
            let (label, secs): (String, Int?) = kind == "5h" ? ("5 小时额度", 5 * 3600) : (kind == "7d" ? ("每周额度", 7 * 86_400) : ("Design 额度", nil))
            windows.append(QuotaWindow(label: label, remainingPercent: ProviderHTTPClient.remainingPercent(remaining: rem, limit: lim), resetsAt: QuotaSnapshot.parseValidResetDate(from: w["resetsAt"]), isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: secs != nil, isExhausted: rem <= 0))
        }
        let bal = ProviderHTTPClient.doubleValue(root["balanceUsd"])
            ?? ProviderHTTPClient.dict(root, "wallet").flatMap { ProviderHTTPClient.doubleValue($0["balanceUsd"]) }
        let tier = ProviderHTTPClient.stringValue(plan["tier"])?.capitalized
            ?? ProviderHTTPClient.dict(root, "billing").flatMap { ProviderHTTPClient.stringValue($0["planId"])?.capitalized }
            ?? "Open Design"
        if let bal {
            return ProviderHTTPClient.currencySnapshot(agentID: .opendesign, planTier: tier, windowLabel: "Open Design 余额", currency: "USD", balance: bal, windows: windows, sourceDescription: "Open Design API")
        }
        guard let primary = windows.first else { return nil }
        return QuotaSnapshot(agentID: .opendesign, remainingPercent: primary.remainingPercent, planTier: tier, primaryLabel: primary.label, resetsAt: primary.resetsAt, windows: windows, sourceDescription: "Open Design API")
    }

    // MARK: Small Helpers

    private static func formEncode(_ fields: [(String, String)]) -> Data {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        let encoded = fields.map { k, v in
            "\(k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }

    private static func regexCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1,
              let range = Range(match.range(at: 1), in: text) else { return nil }
        let s = String(text[range]).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    private static func regexAll(_ pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else { return [] }
        let ns = text as NSString
        return regex.matches(in: text, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            guard m.numberOfRanges > 1, m.range(at: 1).location != NSNotFound else { return nil }
            return ns.substring(with: m.range(at: 1))
        }
    }
}
