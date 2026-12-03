import Foundation

/// MiniMax Token Plan / Coding Plan provider (`.minimax`), supporting isolated International (`api.minimax.io`)
/// and China Mainland (`api.minimaxi.com`) sites with per-site API keys.
/// Queries `/v1/token_plan/remains` first, falling back to `/v1/api/openplatform/coding_plan/remains` if needed.
public struct MiniMaxProvider: LocalQuotaSource {
    public let agentID: AgentID = .minimax

    public init() {}

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(.minimax)
        let site = ProviderCredentialStore.shared.selectedSite(for: .minimax)
        let siteID = site?.id ?? "intl"
        let baseURL = site?.baseURL ?? "https://api.minimax.io"
        let siteLabel = (siteID == "china") ? "MiniMax 中国站" : "MiniMax 国际站"

        guard let apiKey = resolveAPIKey(siteID: siteID) else {
            return nil // Allow WebSessionQuota fallback when no key is saved
        }

        let paths = [
            "/v1/token_plan/remains",
            "/v1/api/openplatform/coding_plan/remains"
        ]

        var lastFailure: QuotaSnapshot?
        for path in paths {
            guard let url = URL(string: baseURL + path) else { continue }
            let req = ProviderHTTPClient.makeRequest(url: url, bearer: apiKey)
            switch await ProviderHTTPClient.send(req, requestSecrets: [apiKey]) {
            case .failure(let err):
                lastFailure = ProviderHTTPClient.unavailable(
                    .minimax,
                    message: "连接 \(siteLabel) 失败：\(err.localizedDescription)",
                    source: siteLabel,
                    isWorking: isWorking
                )
            case .success(let resp):
                if resp.statusCode == 401 || resp.statusCode == 403 {
                    return ProviderHTTPClient.authRejected(.minimax, isAPIKey: true, statusCode: resp.statusCode)
                }
                guard (200..<300).contains(resp.statusCode) else { continue }
                let parsed = Self.parseRemainsResponse(resp.data, siteLabel: siteLabel, isWorking: isWorking)
                if parsed.remainingPercent != nil {
                    return parsed
                }
                lastFailure = parsed
            }
        }
        return lastFailure
    }

    private func resolveAPIKey(siteID: String) -> String? {
        if let saved = ProviderCredentialStore.shared.apiKey(for: .minimax, siteID: siteID) {
            return saved
        }
        let env = ProcessInfo.processInfo.environment
        for k in ["MINIMAX_API_KEY", "MINIMAX_CODING_PLAN_KEY"] {
            if let v = env[k]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
        }
        return nil
    }

    public static func parseRemainsResponse(
        _ data: Data,
        siteLabel: String = "MiniMax API",
        isWorking: Bool = false
    ) -> QuotaSnapshot {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return ProviderHTTPClient.unavailable(.minimax, message: "MiniMax 返回数据无法解析", source: siteLabel, isWorking: isWorking)
        }

        if let baseResp = root["base_resp"] as? [String: Any],
           let statusCode = ProviderHTTPClient.intValue(baseResp["status_code"]),
           statusCode != 0 {
            let msg = ProviderHTTPClient.stringValue(baseResp["status_msg"]) ?? "错误码 \(statusCode)"
            if statusCode == 1004 || statusCode == 2049 || msg.lowercased().contains("auth") || msg.lowercased().contains("token") || msg.contains("密钥") {
                return ProviderHTTPClient.authRejected(.minimax, isAPIKey: true, statusCode: statusCode, detail: msg)
            }
            return ProviderHTTPClient.unavailable(.minimax, message: msg, source: siteLabel, isWorking: isWorking)
        }

        let items = (root["model_remains"] as? [[String: Any]])
            ?? (ProviderHTTPClient.dict(root, "data")?["model_remains"] as? [[String: Any]])
            ?? []

        var windows: [QuotaWindow] = []
        var subtitleParts: [String] = []
        var seenBuckets = Set<String>()

        for item in items {
            let modelName = ProviderHTTPClient.firstString(item, keys: ["model_name", "modelName", "name"]) ?? "Token Plan"
            // Filter unavailable lanes (`current_interval_total_count == 0 && current_weekly_total_count == 0`)
            let intervalTotal = ProviderHTTPClient.firstDouble(item, keys: ["current_interval_total_count", "interval_total_count"]) ?? 0
            let intervalUsedOrRem = ProviderHTTPClient.firstDouble(item, keys: ["current_interval_usage_count", "interval_usage_count"])
            let intervalRemaining = ProviderHTTPClient.firstDouble(item, keys: ["current_interval_remaining_count", "interval_remaining_count"])

            let weeklyTotal = ProviderHTTPClient.firstDouble(item, keys: ["current_weekly_total_count", "weekly_total_count"]) ?? 0
            let weeklyUsedOrRem = ProviderHTTPClient.firstDouble(item, keys: ["current_weekly_usage_count", "weekly_usage_count"])
            let weeklyRemaining = ProviderHTTPClient.firstDouble(item, keys: ["current_weekly_remaining_count", "weekly_remaining_count"])

            let intervalReset = QuotaSnapshot.parseValidResetDate(from: item["end_time"] ?? item["interval_end_time"])
            let weeklyReset = QuotaSnapshot.parseValidResetDate(from: item["weekly_end_time"])

            // MiniMax's `current_interval_usage_count` actually reports REMAINING count on the coding_plan endpoint!
            // If `current_interval_remaining_count` is explicitly present, prefer it; otherwise `current_interval_usage_count` is remaining.
            if intervalTotal > 0, let rem = intervalRemaining ?? intervalUsedOrRem {
                let clampedRem = max(0, min(intervalTotal, rem))
                let pct = ProviderHTTPClient.remainingPercent(remaining: clampedRem, limit: intervalTotal)
                let label = "5h · \(modelName)"
                if seenBuckets.insert(label).inserted {
                    windows.append(QuotaWindow(
                        label: label,
                        remainingPercent: pct,
                        resetsAt: intervalReset,
                        isPrimary: windows.isEmpty,
                        windowSeconds: 5 * 3600,
                        reportsLength: true,
                        isExhausted: clampedRem <= 0
                    ))
                    if subtitleParts.count < 2 {
                        subtitleParts.append("\(modelName) 剩 \(Int(clampedRem.rounded()))/\(Int(intervalTotal.rounded()))")
                    }
                }
            }

            if weeklyTotal > 0, let wRem = weeklyRemaining ?? weeklyUsedOrRem {
                let clampedRem = max(0, min(weeklyTotal, wRem))
                let pct = ProviderHTTPClient.remainingPercent(remaining: clampedRem, limit: weeklyTotal)
                let label = "周限 · \(modelName)"
                if seenBuckets.insert(label).inserted {
                    windows.append(QuotaWindow(
                        label: label,
                        remainingPercent: pct,
                        resetsAt: weeklyReset,
                        isPrimary: windows.isEmpty,
                        windowSeconds: 7 * 86_400,
                        reportsLength: true,
                        isExhausted: clampedRem <= 0
                    ))
                }
            }
        }

        guard !windows.isEmpty else {
            return ProviderHTTPClient.unavailable(
                .minimax,
                message: "当前 MiniMax Key 未检测到 Token Plan / Coding Plan 有效额度",
                source: siteLabel,
                isWorking: isWorking
            )
        }

        let bottleneck = windows.min(by: { $0.remainingPercent < $1.remainingPercent }) ?? windows[0]
        return QuotaSnapshot(
            agentID: .minimax,
            remainingPercent: bottleneck.remainingPercent,
            planTier: "MiniMax Token Plan",
            primaryLabel: bottleneck.label,
            resetsAt: bottleneck.resetsAt,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: siteLabel
        )
    }
}
