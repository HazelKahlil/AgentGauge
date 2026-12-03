import CryptoKit
import Foundation

/// Volcengine HMAC-SHA256 Top OpenAPI v4 signer (`HMAC-SHA256 Credential=.../cn-beijing/ark/request`).
public enum VolcengineSigV4Signer {
    public static func signedRequest(
        endpoint: URL,
        action: String,
        version: String,
        region: String = "cn-beijing",
        service: String = "ark",
        accessKeyID: String,
        secretAccessKey: String,
        body: Data = Data("{}".utf8),
        now: Date = Date()
    ) -> URLRequest {
        var comps = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)!
        let queryItems = [
            URLQueryItem(name: "Action", value: action),
            URLQueryItem(name: "Version", value: version)
        ].sorted { $0.name < $1.name }
        comps.queryItems = queryItems
        let fullURL = comps.url ?? endpoint

        let host = fullURL.host ?? "open.volcengineapi.com"
        let canonicalURI = fullURL.path.isEmpty ? "/" : fullURL.path
        let canonicalQuery = queryItems.map { item in
            "\(rfc3986Encode(item.name))=\(rfc3986Encode(item.value ?? ""))"
        }.joined(separator: "&")

        let xDate = formatVolcDate(now)
        let shortDate = String(xDate.prefix(8))
        let payloadHash = sha256Hex(body)
        let contentType = "application/json; charset=utf-8"

        let canonicalHeaders =
            "content-type:\(contentType)\n" +
            "host:\(host)\n" +
            "x-content-sha256:\(payloadHash)\n" +
            "x-date:\(xDate)\n"
        let signedHeaders = "content-type;host;x-content-sha256;x-date"

        let canonicalRequest = [
            "POST",
            canonicalURI,
            canonicalQuery,
            canonicalHeaders,
            signedHeaders,
            payloadHash
        ].joined(separator: "\n")

        let credentialScope = "\(shortDate)/\(region)/\(service)/request"
        let stringToSign = [
            "HMAC-SHA256",
            xDate,
            credentialScope,
            sha256Hex(Data(canonicalRequest.utf8))
        ].joined(separator: "\n")

        let kDate = hmacSHA256(key: Data(secretAccessKey.utf8), message: Data(shortDate.utf8))
        let kRegion = hmacSHA256(key: kDate, message: Data(region.utf8))
        let kService = hmacSHA256(key: kRegion, message: Data(service.utf8))
        let kSigning = hmacSHA256(key: kService, message: Data("request".utf8))
        let signature = hexString(hmacSHA256(key: kSigning, message: Data(stringToSign.utf8)))

        let authorization = "HMAC-SHA256 Credential=\(accessKeyID)/\(credentialScope), SignedHeaders=\(signedHeaders), Signature=\(signature)"

        var req = URLRequest(url: fullURL, timeoutInterval: 10.0)
        req.httpMethod = "POST"
        req.httpBody = body
        req.setValue(contentType, forHTTPHeaderField: "Content-Type")
        req.setValue(host, forHTTPHeaderField: "Host")
        req.setValue(xDate, forHTTPHeaderField: "X-Date")
        req.setValue(payloadHash, forHTTPHeaderField: "X-Content-Sha256")
        req.setValue(authorization, forHTTPHeaderField: "Authorization")
        return req
    }

    private static func formatVolcDate(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return f.string(from: date)
    }

    private static func sha256Hex(_ data: Data) -> String {
        hexString(Data(SHA256.hash(data: data)))
    }

    private static func hmacSHA256(key: Data, message: Data) -> Data {
        let symKey = SymmetricKey(data: key)
        let mac = HMAC<SHA256>.authenticationCode(for: message, using: symKey)
        return Data(mac)
    }

    private static func hexString(_ data: Data) -> String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    private static func rfc3986Encode(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-_.~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }
}

/// Volcengine Ark / Doubao provider (powers `.doubao`):
/// 1) Pasted `AccessKeyID:SecretAccessKey` (or `VOLCENGINE_ACCESS_KEY` / `VOLCENGINE_SECRET_KEY`) -> signed Top OpenAPI `GetCodingPlanUsage` + `GetAFPUsage`
/// 2) Local `arkcli usage plan --format json`
/// 3) Falls back to WebSessionQuota when neither AK:SK nor `arkcli` is present.
public struct VolcengineProvider: LocalQuotaSource {
    public let agentID: AgentID = .doubao
    private static let apiEndpoint = URL(string: "https://open.volcengineapi.com/")!

    public init() {}

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(.doubao)

        // 1) Explicit AK:SK pair
        if let creds = Self.resolveAccessKeyPair() {
            if let snap = await Self.fetchViaOpenAPI(ak: creds.ak, sk: creds.sk, isWorking: isWorking) {
                return snap
            }
            // Fall through to arkcli only if unreachable; auth errors already returned an honest snapshot
        }

        // 2) `arkcli usage plan --format json`
        let cliOut = await Task.detached(priority: .utility) {
            ProviderHTTPClient.runCLI(
                executableNames: ["arkcli"],
                arguments: ["usage", "plan", "--format", "json"],
                timeout: 8.0
            )
        }.value

        if let cliOut, cliOut.exitCode == 0,
           let root = (try? JSONSerialization.jsonObject(with: cliOut.stdout)) as? [String: Any],
           let snap = Self.parseUsagePayload(root, sourceDescription: "Volcengine arkcli", isWorking: isWorking) {
            return snap
        }

        return nil
    }

    public static func parseKeyPair(_ raw: String?) -> (ak: String, sk: String)? {
        guard let text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        let seps: [Character] = [":", " ", "\t", "\n", ","]
        for sep in seps {
            let parts = text.split(separator: sep, maxSplits: 1).map {
                String($0).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty {
                return (parts[0], parts[1])
            }
        }
        return nil
    }

    private static func resolveAccessKeyPair() -> (ak: String, sk: String)? {
        if let saved = ProviderCredentialStore.shared.apiKey(for: .doubao),
           let pair = parseKeyPair(saved) {
            return pair
        }
        let env = ProcessInfo.processInfo.environment
        if let ak = env["VOLCENGINE_ACCESS_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           let sk = env["VOLCENGINE_SECRET_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !ak.isEmpty, !sk.isEmpty {
            return (ak, sk)
        }
        return nil
    }

    private static func fetchViaOpenAPI(ak: String, sk: String, isWorking: Bool) async -> QuotaSnapshot? {
        QuotaResponseLog.current?.registerSecret(ak)
        QuotaResponseLog.current?.registerSecret(sk)

        let actions: [(action: String, version: String, label: String)] = [
            ("GetCodingPlanUsage", "2024-01-01", "Volcengine Coding Plan"),
            ("GetAFPUsage", "2024-01-01", "Volcengine AFP")
        ]

        var collectedWindows: [QuotaWindow] = []
        var planName: String?
        var authFailedCode: Int?

        for spec in actions {
            let req = VolcengineSigV4Signer.signedRequest(
                endpoint: apiEndpoint,
                action: spec.action,
                version: spec.version,
                accessKeyID: ak,
                secretAccessKey: sk
            )
            switch await ProviderHTTPClient.send(req, requestSecrets: [ak, sk]) {
            case .failure:
                continue
            case .success(let resp):
                if resp.statusCode == 401 || resp.statusCode == 403 {
                    authFailedCode = resp.statusCode
                    continue
                }
                guard (200..<300).contains(resp.statusCode), let root = resp.jsonObject else { continue }
                if let errCode = ProviderHTTPClient.dict(root, "ResponseMetadata", "Error")?["Code"] as? String {
                    let lower = errCode.lowercased()
                    if lower.contains("signature") || lower.contains("invalidaccesskey") || lower.contains("unauthorized") {
                        authFailedCode = resp.statusCode
                    }
                    continue
                }
                if let parsed = extractWindowsAndPlan(from: root, fallbackPlan: spec.label) {
                    collectedWindows.append(contentsOf: parsed.windows)
                    if planName == nil { planName = parsed.plan }
                }
            }
        }

        if !collectedWindows.isEmpty {
            let primary = collectedWindows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? collectedWindows[0]
            return QuotaSnapshot(
                agentID: .doubao,
                remainingPercent: primary.remainingPercent,
                planTier: planName ?? "火山方舟 Coding Plan",
                primaryLabel: primary.label,
                resetsAt: primary.resetsAt,
                windows: collectedWindows,
                isWorking: isWorking,
                sourceDescription: "Volcengine OpenAPI"
            )
        }
        if let code = authFailedCode {
            return ProviderHTTPClient.authRejected(.doubao, isAPIKey: true, statusCode: code, detail: "火山引擎 AK/SK 签名验证失败（HTTP \(code)），请核对 AccessKeyID:SecretAccessKey")
        }
        return nil
    }

    public static func parseUsagePayload(_ root: [String: Any], sourceDescription: String, isWorking: Bool = false) -> QuotaSnapshot? {
        guard let parsed = extractWindowsAndPlan(from: root, fallbackPlan: "火山方舟 Coding Plan"),
              !parsed.windows.isEmpty else { return nil }
        let primary = parsed.windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? parsed.windows[0]
        return QuotaSnapshot(
            agentID: .doubao,
            remainingPercent: primary.remainingPercent,
            planTier: parsed.plan,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: parsed.windows,
            isWorking: isWorking,
            sourceDescription: sourceDescription
        )
    }

    private static func extractWindowsAndPlan(from root: [String: Any], fallbackPlan: String) -> (windows: [QuotaWindow], plan: String)? {
        let result = (root["Result"] as? [String: Any]) ?? (root["result"] as? [String: Any]) ?? root
        let plan = ProviderHTTPClient.firstString(result, keys: ["PlanName", "planName", "plan_name", "SubscriptionName", "Tier"]) ?? fallbackPlan

        var windows: [QuotaWindow] = []

        // 1) Window arrays (`UsageDetails`, `Quotas`, `Windows`, `Limits`)
        let arrayKeys = ["UsageDetails", "usage_details", "Quotas", "quotas", "Windows", "windows", "Limits", "limits"]
        for key in arrayKeys {
            guard let list = result[key] as? [[String: Any]] else { continue }
            for item in list {
                let rawName = ProviderHTTPClient.firstString(item, keys: ["WindowType", "Period", "Name", "Label", "Type", "window_type", "period", "name"]) ?? "周期额度"
                let reset = QuotaSnapshot.parseValidResetDate(from: item["ResetAt"] ?? item["ResetTime"] ?? item["NextResetTime"] ?? item["reset_at"] ?? item["reset_time"])
                let (label, secs, reports) = classifyVolcWindow(rawName)

                if let remPct = ProviderHTTPClient.firstDouble(item, keys: ["RemainingPercent", "remaining_percent", "RemainingRatio"]) {
                    let pct = remPct <= 1.0 && remPct > 0 ? remPct * 100.0 : remPct
                    windows.append(QuotaWindow(label: label, remainingPercent: pct, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: reports, isExhausted: pct <= 0.05))
                } else if let usedPct = ProviderHTTPClient.firstDouble(item, keys: ["UsedPercent", "UsagePercent", "used_percent", "UsedRatio", "UsageRate"]) {
                    let pctUsed = usedPct <= 1.0 && usedPct > 0 ? usedPct * 100.0 : usedPct
                    let rem = max(0, min(100, 100.0 - pctUsed))
                    windows.append(QuotaWindow(label: label, remainingPercent: rem, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: reports, isExhausted: rem <= 0.05))
                } else if let limit = ProviderHTTPClient.firstDouble(item, keys: ["Limit", "Total", "Quota", "limit", "total"]), limit > 0 {
                    let used = ProviderHTTPClient.firstDouble(item, keys: ["Used", "Usage", "used", "usage"])
                    let rem = ProviderHTTPClient.firstDouble(item, keys: ["Remaining", "remaining"])
                    let pct = rem.map { ProviderHTTPClient.remainingPercent(remaining: $0, limit: limit) }
                        ?? used.map { ProviderHTTPClient.remainingPercent(used: $0, limit: limit) }
                        ?? 0
                    windows.append(QuotaWindow(label: label, remainingPercent: pct, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: secs, reportsLength: reports, isExhausted: pct <= 0.05))
                }
            }
        }

        // 2) Named top-level windows (`FiveHourUsage`, `WeeklyUsage`, `MonthlyUsage`, etc.)
        let namedDefs: [(keys: [String], label: String, secs: Int, reports: Bool)] = [
            (["FiveHourUsage", "five_hour", "SessionUsage", "5h"], "5 小时窗口", 5 * 3600, true),
            (["DailyUsage", "daily"], "每日额度", 86_400, true),
            (["WeeklyUsage", "weekly", "7d"], "每周额度", 7 * 86_400, true),
            (["MonthlyUsage", "monthly"], "月度额度", 30 * 86_400, false)
        ]
        for def in namedDefs {
            for k in def.keys {
                guard let obj = result[k] as? [String: Any] else { continue }
                let reset = QuotaSnapshot.parseValidResetDate(from: obj["ResetAt"] ?? obj["ResetTime"] ?? obj["reset_at"])
                if let usedPct = ProviderHTTPClient.firstDouble(obj, keys: ["UsedPercent", "UsagePercent", "used_percent"]) {
                    let rem = max(0, min(100, 100.0 - usedPct))
                    windows.append(QuotaWindow(label: def.label, remainingPercent: rem, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: def.secs, reportsLength: def.reports, isExhausted: rem <= 0.05))
                    break
                } else if let limit = ProviderHTTPClient.firstDouble(obj, keys: ["Limit", "Total", "limit", "total"]), limit > 0,
                          let used = ProviderHTTPClient.firstDouble(obj, keys: ["Used", "used"]) {
                    let rem = ProviderHTTPClient.remainingPercent(used: used, limit: limit)
                    windows.append(QuotaWindow(label: def.label, remainingPercent: rem, resetsAt: reset, isPrimary: windows.isEmpty, windowSeconds: def.secs, reportsLength: def.reports, isExhausted: rem <= 0.05))
                    break
                }
            }
        }

        return windows.isEmpty ? nil : (windows, plan)
    }

    private static func classifyVolcWindow(_ raw: String) -> (label: String, seconds: Int?, reportsLength: Bool) {
        let low = raw.lowercased()
        if low.contains("5h") || low.contains("five") || low.contains("5_hour") {
            return ("5 小时额度", 5 * 3600, true)
        }
        if low.contains("day") || low.contains("daily") || low.contains("24h") {
            return ("每日额度", 86_400, true)
        }
        if low.contains("week") || low.contains("7d") {
            return ("每周额度", 7 * 86_400, true)
        }
        if low.contains("month") || low.contains("30d") {
            return ("月度额度", 30 * 86_400, false)
        }
        return (raw, nil, false)
    }
}
