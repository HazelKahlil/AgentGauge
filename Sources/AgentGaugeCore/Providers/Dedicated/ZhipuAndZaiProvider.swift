import Foundation

/// Zhipu BigModel (`.chatglm`, China mainland `open.bigmodel.cn`) and Z.ai (`.zai`, International `api.z.ai`).
/// Strictly separates the two billing storefronts — mainland key files are NEVER read for `.zai`.
public struct ZhipuAndZaiProvider: LocalQuotaSource {
    public let agentID: AgentID

    public init(agentID: AgentID) {
        self.agentID = agentID
    }

    private var isInternational: Bool { agentID == .zai }

    private var endpoint: URL {
        isInternational
            ? URL(string: "https://api.z.ai/api/monitor/usage/quota/limit")!
            : URL(string: "https://open.bigmodel.cn/api/monitor/usage/quota/limit")!
    }

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(agentID)
        guard let apiKey = resolveAPIKey() else {
            if isInternational {
                return ProviderHTTPClient.unavailable(
                    .zai,
                    message: "请在详情页填入 Z.ai 国际站 API Key",
                    source: "Z.ai API"
                )
            }
            return nil // Allow Web fallback for `.chatglm` when no key is configured
        }

        let req = ProviderHTTPClient.makeRequest(url: endpoint, bearer: apiKey)
        switch await ProviderHTTPClient.send(req, requestSecrets: [apiKey]) {
        case .failure(let err):
            return ProviderHTTPClient.unavailable(
                agentID,
                message: "无法连接 \(isInternational ? "api.z.ai" : "open.bigmodel.cn")：\(err.localizedDescription)",
                source: isInternational ? "Z.ai API" : "智谱 BigModel API",
                isWorking: isWorking
            )
        case .success(let resp):
            if resp.statusCode == 401 || resp.statusCode == 403 {
                return ProviderHTTPClient.authRejected(agentID, isAPIKey: true, statusCode: resp.statusCode)
            }
            guard (200..<300).contains(resp.statusCode) else {
                return ProviderHTTPClient.unavailable(
                    agentID,
                    message: "服务端返回 HTTP \(resp.statusCode)",
                    source: isInternational ? "Z.ai API" : "智谱 BigModel API",
                    isWorking: isWorking
                )
            }
            return Self.parseQuotaResponse(
                resp.data,
                agentID: agentID,
                isWorking: isWorking
            )
        }
    }

    private func resolveAPIKey() -> String? {
        if let saved = ProviderCredentialStore.shared.apiKey(for: agentID) {
            return saved
        }
        let env = ProcessInfo.processInfo.environment
        if isInternational {
            for k in ["ZAI_API_KEY", "Z_AI_API_KEY"] {
                if let v = env[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
            }
            return nil
        }

        // Mainland China (`open.bigmodel.cn`) key discovery
        for k in ["ZHIPU_API_KEY", "BIGMODEL_API_KEY", "GLM_API_KEY"] {
            if let v = env[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let keyFiles = [
            "\(home)/.coding-relay/glm-api-key",
            "\(home)/.config/bigmodel/api_key",
            "\(home)/.config/zhipu/api_key"
        ]
        for path in keyFiles {
            if let text = try? String(contentsOfFile: path, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                return text
            }
        }
        return nil
    }

    public static func parseQuotaResponse(
        _ data: Data,
        agentID: AgentID,
        isWorking: Bool = false
    ) -> QuotaSnapshot {
        let source = (agentID == .zai) ? "Z.ai API" : "智谱 BigModel API"
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(agentID, message: "返回 JSON 无法解析", source: source, isWorking: isWorking)
        }

        // Inspect Zhipu / Z.ai envelope (`code`, `success`, `msg`)
        let successFlag = ProviderHTTPClient.boolValue(root["success"])
        let code = ProviderHTTPClient.intValue(root["code"])
        let msg = ProviderHTTPClient.firstString(root, keys: ["msg", "message"]) ?? ""
        if successFlag == false || (code != nil && code != 200 && code != 0) {
            let low = msg.lowercased()
            if code == 401 || code == 1001 || code == 1002 || low.contains("token") || low.contains("auth") || low.contains("认证") || low.contains("无效") || low.contains("过期") {
                return ProviderHTTPClient.authRejected(agentID, isAPIKey: true, statusCode: code, detail: msg.isEmpty ? nil : msg)
            }
            return ProviderHTTPClient.unavailable(
                agentID,
                message: msg.isEmpty ? "接口返回错误（code \(code ?? -1)）" : msg,
                source: source,
                isWorking: isWorking
            )
        }

        let dataObj = (root["data"] as? [String: Any]) ?? root
        let planLevel = ProviderHTTPClient.firstString(dataObj, keys: ["level", "plan", "planName", "tier"])
        let limits = (dataObj["limits"] as? [[String: Any]]) ?? []

        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []

        for item in limits {
            let rawType = (ProviderHTTPClient.stringValue(item["type"]) ?? "").uppercased()
            let unit = ProviderHTTPClient.intValue(item["unit"]) ?? 0
            let number = ProviderHTTPClient.intValue(item["number"]) ?? 0
            let reset = QuotaSnapshot.parseValidResetDate(from: item["nextResetTime"])
            let usedPctRaw = ProviderHTTPClient.doubleValue(item["percentage"])
            let usage = ProviderHTTPClient.doubleValue(item["usage"])
            let currentVal = ProviderHTTPClient.doubleValue(item["currentValue"])

            let remainingPct: Double
            if let usedPctRaw {
                remainingPct = max(0, min(100, 100.0 - usedPctRaw))
            } else if let usage, usage > 0, let currentVal {
                remainingPct = ProviderHTTPClient.remainingPercent(used: currentVal, limit: usage)
            } else {
                continue
            }

            let (label, secs, reportsLen): (String, Int?, Bool) = {
                if rawType == "TIME_LIMIT" {
                    return ("MCP / 工具调用", 30 * 86_400, false)
                }
                // unit: 3 = hour, 6 = week/day (Zhipu unit codes: 3=hours, 5=days, 6=weeks)
                if unit == 3 && number == 5 {
                    return ("5 小时额度", 5 * 3600, true)
                }
                if unit == 6 && number == 1 {
                    return ("每周额度", 7 * 86_400, true)
                }
                if unit == 5 && number == 1 {
                    return ("每日额度", 86_400, true)
                }
                if unit == 3 && number > 0 {
                    return ("\(number) 小时额度", number * 3600, true)
                }
                if unit == 5 && number > 0 {
                    return ("\(number) 天额度", number * 86_400, true)
                }
                if unit == 6 && number > 0 {
                    return ("\(number) 周额度", number * 7 * 86_400, true)
                }
                return (rawType.isEmpty ? "Token 套餐" : rawType, nil, false)
            }()

            windows.append(QuotaWindow(
                label: label,
                remainingPercent: remainingPct,
                resetsAt: reset,
                isPrimary: windows.isEmpty,
                windowSeconds: secs,
                reportsLength: reportsLen,
                isExhausted: remainingPct <= 0.05
            ))
            if rawType == "TIME_LIMIT", let usage, let currentVal {
                let rem = max(0, usage - currentVal)
                subtitleParts.append("MCP 剩 \(Int(rem.rounded()))/\(Int(usage.rounded()))")
            }
        }

        guard !windows.isEmpty else {
            return ProviderHTTPClient.unavailable(
                agentID,
                message: "当前账号未开通 Coding Plan 限额包",
                source: source,
                isWorking: isWorking
            )
        }

        // Bottleneck law across Token windows (prefer TOKEN_LIMIT windows over MCP TIME_LIMIT)
        let primary = windows.first(where: { !$0.label.contains("MCP") }) ?? windows[0]
        let tokenWindows = windows.filter { !$0.label.contains("MCP") }
        let bottleneckPct = tokenWindows.map(\.remainingPercent).min() ?? primary.remainingPercent
        let planLabel: String = {
            if let planLevel {
                return (agentID == .zai) ? "Z.ai \(planLevel)" : "GLM \(planLevel)"
            }
            return (agentID == .zai) ? "Z.ai Coding Plan" : "GLM Coding Plan"
        }()

        return QuotaSnapshot(
            agentID: agentID,
            remainingPercent: bottleneckPct,
            planTier: planLabel,
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: source
        )
    }
}
