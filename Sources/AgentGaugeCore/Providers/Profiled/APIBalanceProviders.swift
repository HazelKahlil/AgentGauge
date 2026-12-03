import Foundation

// MARK: - API Balance, Router & Pay-As-You-Go Providers (13 services)
// Covers: Hyper, Atlas Cloud, Venice AI, OpenAI Platform, Neuralwatt, ClawRouter,
// DeepInfra, xAI API, Vercel AI Gateway, TrustedRouter, SiliconFlow (Intl),
// SiliconFlow China (CN), Tripo 3D.

public struct APIBalanceProvider: UsageProvider {
    public let agentID: AgentID

    public init(agentID: AgentID) {
        self.agentID = agentID
    }

    public func fetchSnapshot() async -> QuotaSnapshot {
        switch agentID {
        case .hyper: return await Self.fetchHyper()
        case .atlascloud: return await Self.fetchAtlasCloud()
        case .venice: return await Self.fetchVenice()
        case .openaiapi: return await Self.fetchOpenAIPlatform()
        case .neuralwatt: return await Self.fetchNeuralwatt()
        case .clawrouter: return await Self.fetchClawRouter()
        case .deepinfra: return await Self.fetchDeepInfra()
        case .xaiapi: return await Self.fetchXAIAPI()
        case .vercelaigateway: return await Self.fetchVercelAIGateway()
        case .trustedrouter: return await Self.fetchTrustedRouter()
        case .siliconflow: return await Self.fetchSiliconFlowIntl()
        case .siliconflowcn: return await Self.fetchSiliconFlowChina()
        case .tripo: return await Self.fetchTripo()
        default:
            return ProviderHTTPClient.unavailable(agentID, message: "未配置余额探针")
        }
    }

    private static func requireKey(_ id: AgentID, envKeys: [String] = []) -> ProviderOutcome<String> {
        if let saved = ProviderCredentialStore.shared.apiKey(for: id) {
            return .success(saved)
        }
        let env = ProcessInfo.processInfo.environment
        for k in envKeys {
            if let v = env[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty {
                return .success(v)
            }
        }
        return .failure(ProviderHTTPClient.unavailable(
            id,
            message: id.localAuthGuidance ?? "请在详情页填入 \(id.shortName) API Key",
            source: id.shortName
        ))
    }

    private static func fetchJSON(
        _ id: AgentID,
        url: URL,
        bearer: String,
        extraHeaders: [String: String] = [:]
    ) async -> ProviderOutcome<ProviderHTTPClient.HTTPResponse> {
        let req = ProviderHTTPClient.makeRequest(url: url, bearer: bearer, extraHeaders: extraHeaders)
        switch await ProviderHTTPClient.send(req, requestSecrets: [bearer]) {
        case .failure(let err):
            return .failure(ProviderHTTPClient.unavailable(id, message: "网络请求失败：\(err.localizedDescription)"))
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return .failure(ProviderHTTPClient.authRejected(id, isAPIKey: true, statusCode: resp.statusCode))
            }
            if resp.statusCode == 429 {
                return .failure(ProviderHTTPClient.unavailable(id, message: "请求频率受限（HTTP 429），稍后自动重试"))
            }
            guard (200..<300).contains(resp.statusCode) else {
                return .failure(ProviderHTTPClient.unavailable(id, message: "服务端返回 HTTP \(resp.statusCode)"))
            }
            return .success(resp)
        }
    }

    // MARK: 1. Hyper (Charm) — `GET https://hyper.charm.land/v1/credits`
    private static func fetchHyper() async -> QuotaSnapshot {
        switch requireKey(.hyper) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.hyper, url: URL(string: "https://hyper.charm.land/v1/credits")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseHyper(resp.data)
            }
        }
    }

    public static func parseHyper(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let bal = ProviderHTTPClient.doubleValue(root["balance"]), bal >= 0 else {
            return ProviderHTTPClient.unavailable(.hyper, message: "Hyper 响应无法解析")
        }
        let gauge = bal <= 0 ? 0.0 : max(4.0, min(98.0, (bal / (bal + 500.0)) * 100.0))
        let display = "\(ProviderHTTPClient.formatCompactNumber(bal)) HC"
        return QuotaSnapshot(
            agentID: .hyper,
            remainingPercent: gauge,
            creditsRemaining: Int(bal.rounded()),
            balanceDisplay: display,
            dockBalanceShort: ProviderHTTPClient.formatCompactNumber(bal),
            planTier: "Hyper Credits",
            primaryLabel: "Hyper 积分余额",
            resetText: "按量计费",
            windows: [QuotaWindow(label: "Hyper 积分余额", remainingPercent: gauge, resetText: display, isPrimary: true, isExhausted: bal <= 0)],
            subtitle: "可用 \(display)",
            sourceDescription: "Hyper API"
        )
    }

    // MARK: 2. Atlas Cloud — `GET https://api.atlascloud.ai/public/v1/balance`
    private static func fetchAtlasCloud() async -> QuotaSnapshot {
        switch requireKey(.atlascloud) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.atlascloud, url: URL(string: "https://api.atlascloud.ai/public/v1/balance")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseAtlasCloud(resp.data)
            }
        }
    }

    public static func parseAtlasCloud(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let avail = root["available"] as? [String: Any],
              let amount = ProviderHTTPClient.doubleValue(avail["value"]) else {
            return ProviderHTTPClient.unavailable(.atlascloud, message: "Atlas Cloud 余额响应无法解析")
        }
        let currency = ProviderHTTPClient.stringValue(avail["currency"]) ?? "USD"
        return ProviderHTTPClient.currencySnapshot(
            agentID: .atlascloud,
            planTier: "Atlas Cloud",
            windowLabel: "Atlas Cloud 可用余额",
            currency: currency,
            balance: amount,
            sourceDescription: "Atlas Cloud API"
        )
    }

    // MARK: 3. Venice AI — `GET https://api.venice.ai/api/v1/billing/balance`
    private static func fetchVenice() async -> QuotaSnapshot {
        switch requireKey(.venice, envKeys: ["VENICE_API_KEY"]) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.venice, url: URL(string: "https://api.venice.ai/api/v1/billing/balance")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseVenice(resp.data)
            }
        }
    }

    public static func parseVenice(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let balances = root["balances"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.venice, message: "Venice 余额响应无法解析")
        }
        let currencyPref = (root["consumptionCurrency"] as? String)?.uppercased()
        let usd = ProviderHTTPClient.doubleValue(balances["usd"])
        let diem = ProviderHTTPClient.doubleValue(balances["diem"])

        if currencyPref == "DIEM", let diem {
            let gauge = diem <= 0 ? 0.0 : max(4.0, min(98.0, (diem / (diem + 10.0)) * 100.0))
            let disp = String(format: "%.2f DIEM", diem)
            return QuotaSnapshot(
                agentID: .venice,
                remainingPercent: gauge,
                balanceDisplay: disp,
                dockBalanceShort: String(format: "%.1f", diem),
                planTier: "Venice DIEM",
                primaryLabel: "DIEM 余额",
                resetText: "按量计费",
                windows: [QuotaWindow(label: "DIEM 余额", remainingPercent: gauge, resetText: disp, isPrimary: true, isExhausted: diem <= 0)],
                subtitle: usd.map { String(format: "%@ · USD $%.2f", disp, $0) } ?? disp,
                sourceDescription: "Venice API"
            )
        }
        if let usd {
            return ProviderHTTPClient.currencySnapshot(
                agentID: .venice,
                planTier: "Venice API",
                windowLabel: "Venice USD 余额",
                currency: "USD",
                balance: usd,
                subtitleExtra: diem.map { String(format: "DIEM %.2f", $0) },
                sourceDescription: "Venice API"
            )
        }
        if let diem {
            let gauge = diem <= 0 ? 0.0 : max(4.0, min(98.0, (diem / (diem + 10.0)) * 100.0))
            let disp = String(format: "%.2f DIEM", diem)
            return QuotaSnapshot(
                agentID: .venice,
                remainingPercent: gauge,
                balanceDisplay: disp,
                dockBalanceShort: String(format: "%.1f", diem),
                planTier: "Venice DIEM",
                primaryLabel: "DIEM 余额",
                windows: [QuotaWindow(label: "DIEM 余额", remainingPercent: gauge, resetText: disp, isPrimary: true)],
                sourceDescription: "Venice API"
            )
        }
        return ProviderHTTPClient.unavailable(.venice, message: "Venice 账户暂无可用余额字段")
    }

    // MARK: 4. OpenAI Platform — `GET https://api.openai.com/v1/dashboard/billing/credit_grants`
    private static func fetchOpenAIPlatform() async -> QuotaSnapshot {
        switch requireKey(.openaiapi, envKeys: ["OPENAI_ADMIN_KEY"]) {
        case .failure(let snap): return snap
        case .success(let key):
            let url = URL(string: "https://api.openai.com/v1/dashboard/billing/credit_grants")!
            switch await fetchJSON(.openaiapi, url: url, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseOpenAIPlatform(resp.data)
            }
        }
    }

    public static func parseOpenAIPlatform(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let avail = ProviderHTTPClient.doubleValue(root["total_available"]) else {
            return ProviderHTTPClient.unavailable(.openaiapi, message: "OpenAI 未返回 credit_grants 可用额度（标准 API Key 已受限，需 Admin/Session Key）")
        }
        let granted = ProviderHTTPClient.doubleValue(root["total_granted"]) ?? 0
        let used = ProviderHTTPClient.doubleValue(root["total_used"]) ?? 0
        let extra = granted > 0 ? String(format: "已用 $%.2f / 赠金 $%.2f", used, granted) : nil
        return ProviderHTTPClient.currencySnapshot(
            agentID: .openaiapi,
            planTier: "OpenAI API",
            windowLabel: "OpenAI API 可用余额",
            currency: "USD",
            balance: avail,
            subtitleExtra: extra,
            sourceDescription: "OpenAI Platform API"
        )
    }

    // MARK: 5. Neuralwatt — `GET https://api.neuralwatt.com/v1/quota`
    private static func fetchNeuralwatt() async -> QuotaSnapshot {
        switch requireKey(.neuralwatt) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.neuralwatt, url: URL(string: "https://api.neuralwatt.com/v1/quota")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseNeuralwatt(resp.data)
            }
        }
    }

    public static func parseNeuralwatt(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.neuralwatt, message: "Neuralwatt 响应无法解析")
        }
        var windows: [QuotaWindow] = []
        var planName = "Neuralwatt"

        if let sub = root["subscription"] as? [String: Any] {
            if let p = ProviderHTTPClient.stringValue(sub["plan"]) { planName = p.replacingOccurrences(of: "_", with: " ").capitalized }
            if let used = ProviderHTTPClient.doubleValue(sub["kwh_used"]) {
                let inc = ProviderHTTPClient.doubleValue(sub["kwh_included"])
                    ?? ProviderHTTPClient.doubleValue(sub["kwh_remaining"]).map { used + $0 }
                if let inc, inc > 0 {
                    let start = QuotaSnapshot.parseValidResetDate(from: sub["current_period_start"])
                    let end = QuotaSnapshot.parseValidResetDate(from: sub["current_period_end"])
                    let secs = (start != nil && end != nil) ? Int(end!.timeIntervalSince(start!)) : nil
                    windows.append(QuotaWindow(
                        label: "订阅 kWh 算力",
                        remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: inc),
                        resetsAt: end,
                        isPrimary: true,
                        windowSeconds: secs,
                        reportsLength: (secs ?? 0) > 0,
                        isExhausted: used >= inc
                    ))
                }
            }
        }
        if let allowance = ProviderHTTPClient.dict(root, "key", "allowance"),
           let limit = ProviderHTTPClient.doubleValue(allowance["limit_usd"]), limit > 0,
           let spent = ProviderHTTPClient.doubleValue(allowance["spent_usd"]) {
            windows.append(QuotaWindow(
                label: "Key 预算限额",
                remainingPercent: ProviderHTTPClient.remainingPercent(used: spent, limit: limit),
                isPrimary: windows.isEmpty,
                isExhausted: spent >= limit
            ))
        }

        let balance: Double? = {
            guard let b = root["balance"] as? [String: Any] else { return nil }
            if let rem = ProviderHTTPClient.doubleValue(b["credits_remaining_usd"]) { return rem }
            if let tot = ProviderHTTPClient.doubleValue(b["total_credits_usd"]),
               let used = ProviderHTTPClient.doubleValue(b["credits_used_usd"]) {
                return max(0, tot - used)
            }
            return nil
        }()

        if let balance {
            return ProviderHTTPClient.currencySnapshot(
                agentID: .neuralwatt,
                planTier: planName,
                windowLabel: "Neuralwatt 余额",
                currency: "USD",
                balance: balance,
                windows: windows,
                sourceDescription: "Neuralwatt API"
            )
        }
        guard let primary = windows.first else {
            return ProviderHTTPClient.unavailable(.neuralwatt, message: "Neuralwatt 未返回限额或余额")
        }
        return QuotaSnapshot(
            agentID: .neuralwatt,
            remainingPercent: primary.remainingPercent,
            planTier: planName,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            sourceDescription: "Neuralwatt API"
        )
    }

    // MARK: 6. ClawRouter — `GET https://clawrouter.openclaw.ai/v1/usage`
    private static func fetchClawRouter() async -> QuotaSnapshot {
        switch requireKey(.clawrouter) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.clawrouter, url: URL(string: "https://clawrouter.openclaw.ai/v1/usage")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseClawRouter(resp.data)
            }
        }
    }

    public static func parseClawRouter(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let budget = root["budget"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.clawrouter, message: "ClawRouter 响应无法解析")
        }
        guard ProviderHTTPClient.boolValue(budget["configured"]) == true,
              let limitMicros = ProviderHTTPClient.doubleValue(budget["limitMicros"]), limitMicros > 0,
              let spentMicros = ProviderHTTPClient.doubleValue(budget["spentMicros"]) else {
            return ProviderHTTPClient.unavailable(.clawrouter, message: "ClawRouter 尚未配置月度预算上限")
        }
        let limitUSD = limitMicros / 1_000_000.0
        let spentUSD = spentMicros / 1_000_000.0
        let remUSD = max(0, limitUSD - spentUSD)
        let pct = ProviderHTTPClient.remainingPercent(used: spentUSD, limit: limitUSD)
        return QuotaSnapshot(
            agentID: .clawrouter,
            remainingPercent: pct,
            planTier: "ClawRouter",
            primaryLabel: "月度预算",
            windows: [QuotaWindow(label: "月度预算", remainingPercent: pct, isPrimary: true, windowSeconds: 30 * 86_400, reportsLength: false, isExhausted: spentUSD >= limitUSD)],
            subtitle: String(format: "剩 $%.2f / $%.2f", remUSD, limitUSD),
            sourceDescription: "ClawRouter API"
        )
    }

    // MARK: 7. DeepInfra — `GET https://api.deepinfra.com/payment/checklist?compute_owed=true`
    private static func fetchDeepInfra() async -> QuotaSnapshot {
        switch requireKey(.deepinfra, envKeys: ["DEEPINFRA_TOKEN"]) {
        case .failure(let snap): return snap
        case .success(let key):
            let url = URL(string: "https://api.deepinfra.com/payment/checklist?compute_owed=true")!
            switch await fetchJSON(.deepinfra, url: url, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseDeepInfra(resp.data)
            }
        }
    }

    public static func parseDeepInfra(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let ledger = ProviderHTTPClient.doubleValue(root["stripe_balance"]),
              let recent = ProviderHTTPClient.doubleValue(root["recent"]) else {
            return ProviderHTTPClient.unavailable(.deepinfra, message: "DeepInfra 账单响应无法解析")
        }
        let unbilled = max(recent, 0)
        // Stripe ledger uses negative numbers for prepaid credit balance
        let available = -(ledger + unbilled)
        var windows: [QuotaWindow] = []
        if let limit = ProviderHTTPClient.doubleValue(root["limit"]), limit > 0 {
            windows.append(QuotaWindow(
                label: "消费限额",
                remainingPercent: ProviderHTTPClient.remainingPercent(used: unbilled, limit: limit),
                isPrimary: true,
                isExhausted: unbilled >= limit
            ))
        }
        return ProviderHTTPClient.currencySnapshot(
            agentID: .deepinfra,
            planTier: "DeepInfra API",
            windowLabel: "DeepInfra 可用余额",
            currency: "USD",
            balance: max(0, available),
            subtitleExtra: available < 0 ? String(format: "待结算 $%.2f", -available) : nil,
            windows: windows,
            sourceDescription: "DeepInfra API"
        )
    }

    // MARK: 8. xAI API — `GET https://management-api.x.ai/v1/billing/teams/{team}/prepaid/balance`
    private static func fetchXAIAPI() async -> QuotaSnapshot {
        switch requireKey(.xaiapi) {
        case .failure(let snap): return snap
        case .success(let raw):
            guard let (team, key) = parseXAICredential(raw) else {
                return ProviderHTTPClient.unavailable(.xaiapi, message: "请按 `<team-id>:<management-key>` 格式填写凭据")
            }
            var comps = URLComponents()
            comps.scheme = "https"
            comps.host = "management-api.x.ai"
            comps.path = "/v1/billing/teams/\(team)/prepaid/balance"
            guard let url = comps.url else {
                return ProviderHTTPClient.unavailable(.xaiapi, message: "xAI Team ID 格式无效")
            }
            switch await fetchJSON(.xaiapi, url: url, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseXAIAPI(resp.data)
            }
        }
    }

    public static func parseXAICredential(_ raw: String) -> (team: String, key: String)? {
        guard let colon = raw.firstIndex(of: ":") else { return nil }
        let team = String(raw[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        let key = String(raw[raw.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !team.isEmpty, !key.isEmpty, !team.contains("/"), team != ".", team != ".." else { return nil }
        return (team, key)
    }

    public static func parseXAIAPI(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let cents = ProviderHTTPClient.dict(root, "total").flatMap({ ProviderHTTPClient.doubleValue($0["val"]) }) else {
            return ProviderHTTPClient.unavailable(.xaiapi, message: "xAI 余额响应无法解析")
        }
        // Prepaid balance is returned as negative cents
        let dollars = max(0, -cents / 100.0)
        return ProviderHTTPClient.currencySnapshot(
            agentID: .xaiapi,
            planTier: "xAI API",
            windowLabel: "xAI 预付余额",
            currency: "USD",
            balance: dollars,
            sourceDescription: "xAI Management API"
        )
    }

    // MARK: 9. Vercel AI Gateway — `GET https://ai-gateway.vercel.sh/v1/credits`
    private static func fetchVercelAIGateway() async -> QuotaSnapshot {
        switch requireKey(.vercelaigateway, envKeys: ["AI_GATEWAY_API_KEY"]) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.vercelaigateway, url: URL(string: "https://ai-gateway.vercel.sh/v1/credits")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseVercelAIGateway(resp.data)
            }
        }
    }

    public static func parseVercelAIGateway(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let bal = ProviderHTTPClient.doubleValue(root["balance"]) else {
            return ProviderHTTPClient.unavailable(.vercelaigateway, message: "Vercel AI Gateway 响应无法解析")
        }
        return ProviderHTTPClient.currencySnapshot(
            agentID: .vercelaigateway,
            planTier: "Vercel AI Gateway",
            windowLabel: "AI Gateway 余额",
            currency: "USD",
            balance: bal,
            sourceDescription: "Vercel AI Gateway"
        )
    }

    // MARK: 10. TrustedRouter — `GET https://api.trustedrouter.com/v1/key`
    private static func fetchTrustedRouter() async -> QuotaSnapshot {
        switch requireKey(.trustedrouter) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.trustedrouter, url: URL(string: "https://api.trustedrouter.com/v1/key")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseTrustedRouter(resp.data)
            }
        }
    }

    public static func parseTrustedRouter(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let key = root["data"] as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.trustedrouter, message: "TrustedRouter 响应无法解析")
        }
        let specs: [(limKey: String, remKey: String, resetKey: String?, label: String, secs: Int?, reports: Bool)] = [
            ("limit_daily_microdollars", "limit_daily_remaining_microdollars", "limit_daily_resets_at", "每日预算", 86_400, true),
            ("limit_weekly_microdollars", "limit_weekly_remaining_microdollars", "limit_weekly_resets_at", "每周预算", 7 * 86_400, true),
            ("limit_monthly_microdollars", "limit_monthly_remaining_microdollars", "limit_monthly_resets_at", "月度预算", 30 * 86_400, false),
            ("limit_microdollars", "limit_remaining_microdollars", nil, "总预算", nil, false)
        ]
        var windows: [QuotaWindow] = []
        var subtitles: [String] = []
        for s in specs {
            guard let lim = ProviderHTTPClient.doubleValue(key[s.limKey]), lim > 0,
                  let rem = ProviderHTTPClient.doubleValue(key[s.remKey]) else { continue }
            let clamped = min(max(0, rem), lim)
            let pct = ProviderHTTPClient.remainingPercent(remaining: clamped, limit: lim)
            let reset = s.resetKey.flatMap { QuotaSnapshot.parseValidResetDate(from: key[$0]) }
            windows.append(QuotaWindow(
                label: s.label,
                remainingPercent: pct,
                resetsAt: reset,
                isPrimary: windows.isEmpty,
                windowSeconds: s.secs,
                reportsLength: s.reports,
                isExhausted: clamped <= 0
            ))
            if subtitles.count < 2 {
                subtitles.append(String(format: "%@ 剩 $%.2f/$%.2f", s.label, clamped / 1_000_000.0, lim / 1_000_000.0))
            }
        }
        guard let primary = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows.first else {
            return ProviderHTTPClient.unavailable(.trustedrouter, message: "TrustedRouter Key 未设置预算上限")
        }
        return QuotaSnapshot(
            agentID: .trustedrouter,
            remainingPercent: primary.remainingPercent,
            planTier: "TrustedRouter",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitles.isEmpty ? nil : subtitles.joined(separator: " · "),
            sourceDescription: "TrustedRouter API"
        )
    }

    // MARK: 11. SiliconFlow International — `GET https://api.siliconflow.com/v1/user/info`
    private static func fetchSiliconFlowIntl() async -> QuotaSnapshot {
        switch requireKey(.siliconflow) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.siliconflow, url: URL(string: "https://api.siliconflow.com/v1/user/info")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseSiliconFlowIntl(resp.data)
            }
        }
    }

    public static func parseSiliconFlowIntl(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let code = ProviderHTTPClient.intValue(root["code"]) else {
            return ProviderHTTPClient.unavailable(.siliconflow, message: "SiliconFlow 响应无法解析")
        }
        if code == 30014 {
            return ProviderHTTPClient.authRejected(.siliconflow, isAPIKey: true, statusCode: code)
        }
        guard code == 20000,
              let user = root["data"] as? [String: Any],
              let total = ProviderHTTPClient.doubleValue(user["totalBalance"]) else {
            return ProviderHTTPClient.unavailable(.siliconflow, message: "SiliconFlow 返回错误（code \(code)）")
        }
        let charge = ProviderHTTPClient.doubleValue(user["chargeBalance"]) ?? 0
        let gift = max(0, total - charge)
        return ProviderHTTPClient.currencySnapshot(
            agentID: .siliconflow,
            planTier: "SiliconFlow API",
            windowLabel: "SiliconFlow USD 余额",
            currency: "USD",
            balance: total,
            granted: gift,
            sourceDescription: "SiliconFlow API"
        )
    }

    // MARK: 12. SiliconFlow China — Browser session (`x-subject-id` + picoyuan `1e-12`) OR API key
    private static func fetchSiliconFlowChina() async -> QuotaSnapshot {
        // 1) Optional direct API key path (`https://api.siliconflow.cn/v1/user/info`)
        if let apiKey = ProviderCredentialStore.shared.apiKey(for: .siliconflowcn) {
            let url = URL(string: "https://api.siliconflow.cn/v1/user/info")!
            if case .success(let resp) = await fetchJSON(.siliconflowcn, url: url, bearer: apiKey),
               let root = resp.jsonObject,
               ProviderHTTPClient.intValue(root["code"]) == 20000,
               let user = root["data"] as? [String: Any],
               let total = ProviderHTTPClient.doubleValue(user["totalBalance"]) {
                return ProviderHTTPClient.currencySnapshot(
                    agentID: .siliconflowcn,
                    planTier: "硅基流动 CN",
                    windowLabel: "硅基流动可用余额",
                    currency: "CNY",
                    balance: total,
                    sourceDescription: "硅基流动 API"
                )
            }
        }

        // 2) Browser session flow (`cloud.siliconflow.cn/me/expensebill` -> `x-subject-id` -> `/walletd-server/api/v1/subject/profile/peek`)
        let billingURL = URL(string: "https://cloud.siliconflow.cn/me/expensebill")!
        let walletURL = URL(string: "https://cloud.siliconflow.cn/walletd-server/api/v1/subject/profile/peek")!

        guard let cookieInfo = await ProviderHTTPClient.resolveCookieHeader(
            for: .siliconflowcn,
            url: billingURL,
            domainSuffixes: ["siliconflow.cn"],
            requestHosts: ["cloud.siliconflow.cn"]
        ) else {
            return ProviderHTTPClient.unavailable(
                .siliconflowcn,
                message: "请在默认浏览器登录 cloud.siliconflow.cn 后点击「登录同步」或粘贴 Cookie",
                source: "硅基流动 CN",
                requiresWebLogin: true
            )
        }

        let pageReq = ProviderHTTPClient.makeRequest(
            url: billingURL,
            cookie: cookieInfo.header,
            extraHeaders: ["Accept": "text/html", "User-Agent": ProviderHTTPClient.standardBrowserUserAgent]
        )
        guard case .success(let pageResp) = await ProviderHTTPClient.send(pageReq, requestSecrets: [cookieInfo.header]) else {
            return ProviderHTTPClient.unavailable(.siliconflowcn, message: "无法连接 cloud.siliconflow.cn")
        }
        if pageResp.statusCode == 401 || pageResp.statusCode == 403 || (300..<400).contains(pageResp.statusCode) {
            return ProviderHTTPClient.authRejected(.siliconflowcn, isAPIKey: false, statusCode: pageResp.statusCode)
        }
        guard let subjectID = pageResp.header("x-subject-id")?.trimmingCharacters(in: .whitespacesAndNewlines),
              !subjectID.isEmpty else {
            return ProviderHTTPClient.authRejected(.siliconflowcn, isAPIKey: false, detail: "硅基流动会话未携带 x-subject-id，请重新登录")
        }

        let peekReq = ProviderHTTPClient.makeRequest(
            url: walletURL,
            cookie: cookieInfo.header,
            extraHeaders: [
                "Referer": billingURL.absoluteString,
                "x-subject-id": subjectID,
                "User-Agent": ProviderHTTPClient.standardBrowserUserAgent
            ]
        )
        guard case .success(let peekResp) = await ProviderHTTPClient.send(peekReq, requestSecrets: [cookieInfo.header]),
              (200..<300).contains(peekResp.statusCode) else {
            return ProviderHTTPClient.unavailable(.siliconflowcn, message: "硅基流动钱包接口请求失败")
        }
        return parseSiliconFlowChinaPeek(peekResp.data)
    }

    public static func parseSiliconFlowChinaPeek(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              ProviderHTTPClient.intValue(root["code"]) == 20000,
              let fin = ProviderHTTPClient.dict(root, "data", "financialInfo"),
              let rawBal = fin["balance"] as? String,
              let dec = Decimal(string: rawBal.trimmingCharacters(in: .whitespaces), locale: Locale(identifier: "en_US_POSIX")) else {
            return ProviderHTTPClient.unavailable(.siliconflowcn, message: "硅基流动钱包余额响应无法解析")
        }
        let yuanDec = dec * Decimal(sign: .plus, exponent: -12, significand: 1)
        let yuan = NSDecimalNumber(decimal: yuanDec).doubleValue
        return ProviderHTTPClient.currencySnapshot(
            agentID: .siliconflowcn,
            planTier: "硅基流动 CN",
            windowLabel: "硅基流动可用余额",
            currency: "CNY",
            balance: max(0, yuan),
            sourceDescription: "硅基流动 Web API"
        )
    }

    // MARK: 13. Tripo 3D — `GET https://openapi.tripo3d.ai/v3/account/balance`
    private static func fetchTripo() async -> QuotaSnapshot {
        switch requireKey(.tripo) {
        case .failure(let snap): return snap
        case .success(let key):
            switch await fetchJSON(.tripo, url: URL(string: "https://openapi.tripo3d.ai/v3/account/balance")!, bearer: key) {
            case .failure(let snap): return snap
            case .success(let resp): return parseTripo(resp.data)
            }
        }
    }

    public static func parseTripo(_ data: Data) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              ProviderHTTPClient.intValue(root["code"]) == 0,
              let d = root["data"] as? [String: Any],
              let bal = ProviderHTTPClient.doubleValue(d["balance"]), bal >= 0 else {
            return ProviderHTTPClient.unavailable(.tripo, message: "Tripo 积分响应无法解析")
        }
        let frozen = ProviderHTTPClient.doubleValue(d["frozen"]).flatMap { $0 > 0 ? $0 : nil }
        let gauge = bal <= 0 ? 0.0 : max(4.0, min(98.0, (bal / (bal + 500.0)) * 100.0))
        let sub = frozen.map { "可用 \(ProviderHTTPClient.formatCompactNumber(bal)) 积分 · 冻结 \(ProviderHTTPClient.formatCompactNumber($0))" }
            ?? "可用 \(ProviderHTTPClient.formatCompactNumber(bal)) 积分"
        return QuotaSnapshot(
            agentID: .tripo,
            remainingPercent: gauge,
            creditsRemaining: Int(bal.rounded()),
            planTier: "Tripo 3D",
            primaryLabel: "Tripo 积分",
            resetText: "按量计费",
            windows: [QuotaWindow(label: "Tripo 积分", remainingPercent: gauge, resetText: "\(Int(bal.rounded())) 积分", isPrimary: true, isExhausted: bal <= 0)],
            subtitle: sub,
            sourceDescription: "Tripo OpenAPI"
        )
    }
}
