import Darwin
import Foundation

/// Kiro native quota provider via `kiro-cli acp --agent-engine v3 --auth-method cli` JSON-RPC 2.0.
/// Falls back to WebSessionQuota when `kiro-cli` is not installed.
public struct KiroProvider: LocalQuotaSource {
    public let agentID: AgentID = .kiro

    public init() {}

    func fetchLocalQuota() async -> QuotaSnapshot? {
        let isWorking = await CopilotProvider.isAppRunning(.kiro)
        let cliBinary = await Task.detached(priority: .utility) {
            ProviderHTTPClient.findExecutable(names: ["kiro-cli"])
        }.value

        guard let cliBinary else {
            return nil // Allow WebSessionQuota fallback when kiro-cli is not installed
        }

        let rpcResult = await Task.detached(priority: .utility) {
            Self.queryACPUsage(binaryPath: cliBinary)
        }.value

        switch rpcResult {
        case .success(let payloadData):
            if let payload = (try? JSONSerialization.jsonObject(with: payloadData)) as? [String: Any],
               let snap = Self.parseUsageResponse(payload, isWorking: isWorking) {
                return snap
            }
            return ProviderHTTPClient.unavailable(
                .kiro,
                message: "Kiro CLI 返回格式无法解析，请更新 kiro-cli 后重试",
                source: "Kiro CLI (ACP)",
                isWorking: isWorking
            )
        case .failure(let err):
            QuotaResponseLog.current?.recordNote(source: "kiro-cli acp", note: err.message)
            if err.isAuthError {
                return ProviderHTTPClient.unavailable(
                    .kiro,
                    message: "Kiro CLI 未登录或会话已过期，请在终端运行 `kiro-cli login` 后刷新",
                    source: "Kiro CLI (ACP)",
                    isWorking: isWorking
                )
            }
            return nil
        }
    }

    struct ACPError: Error {
        let message: String
        let isAuthError: Bool
    }

    private static func queryACPUsage(binaryPath: String) -> Result<Data, ACPError> {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: binaryPath)
        proc.arguments = ["acp", "--agent-engine", "v3", "--auth-method", "cli"]

        let inPipe = Pipe()
        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardInput = inPipe
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        var env = SubprocessEnvSanitizer.sanitizedEnvironment(from: ProcessInfo.processInfo.environment)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["HOME"] = home
        proc.environment = env

        do {
            try proc.run()
        } catch {
            return .failure(ACPError(message: "无法启动 kiro-cli: \(error.localizedDescription)", isAuthError: false))
        }

        defer {
            try? inPipe.fileHandleForWriting.close()
            SubprocessReaper.terminateAndReap(proc, killChildrenOfScriptPID: proc.processIdentifier)
        }

        let outFD = outPipe.fileHandleForReading.fileDescriptor
        let flags = fcntl(outFD, F_GETFL)
        if flags >= 0 { _ = fcntl(outFD, F_SETFL, flags | O_NONBLOCK) }

        func sendRPC(id: Int, method: String, params: [String: Any]) -> Bool {
            let msg: [String: Any] = ["jsonrpc": "2.0", "id": id, "method": method, "params": params]
            guard var data = try? JSONSerialization.data(withJSONObject: msg) else { return false }
            data.append(0x0A)
            do {
                try inPipe.fileHandleForWriting.write(contentsOf: data)
                return true
            } catch {
                return false
            }
        }

        var buffer = Data()
        var scratch = [UInt8](repeating: 0, count: 4096)

        func readResponse(matchingID targetID: Int, timeout: TimeInterval) -> [String: Any]? {
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline {
                while buffer.count < 524_288 {
                    let n = Darwin.read(outFD, &scratch, scratch.count)
                    if n > 0 { buffer.append(scratch, count: n) } else { break }
                }
                while let nl = buffer.firstIndex(of: 0x0A) {
                    let line = Data(buffer[..<nl])
                    buffer.removeSubrange(...nl)
                    if let obj = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
                       let msgID = ProviderHTTPClient.intValue(obj["id"]),
                       msgID == targetID {
                        return obj
                    }
                }
                if !proc.isRunning { break }
                Thread.sleep(forTimeInterval: 0.015)
            }
            return nil
        }

        guard sendRPC(id: 1, method: "initialize", params: [
            "protocolVersion": 1,
            "clientCapabilities": [:],
            "clientInfo": ["name": "AgentGauge", "version": "1.0"]
        ]) else {
            return .failure(ACPError(message: "无法发送 ACP initialize", isAuthError: false))
        }

        guard readResponse(matchingID: 1, timeout: 4.0) != nil else {
            return .failure(ACPError(message: "kiro-cli ACP initialize 超时", isAuthError: false))
        }

        guard sendRPC(id: 2, method: "_kiro/account/getUsage", params: [:]) else {
            return .failure(ACPError(message: "无法发送 _kiro/account/getUsage", isAuthError: false))
        }

        guard let usageReply = readResponse(matchingID: 2, timeout: 6.0) else {
            return .failure(ACPError(message: "kiro-cli getUsage 超时", isAuthError: false))
        }

        if let errObj = usageReply["error"] as? [String: Any] {
            let msg = (errObj["message"] as? String) ?? "Kiro ACP error"
            let lower = msg.lowercased()
            let isAuth = lower.contains("auth") || lower.contains("login") || lower.contains("sign in") || lower.contains("token") || lower.contains("unauthorized")
            return .failure(ACPError(message: msg, isAuthError: isAuth))
        }

        if let result = usageReply["result"] as? [String: Any],
           let encoded = try? JSONSerialization.data(withJSONObject: result) {
            return .success(encoded)
        }
        return .failure(ACPError(message: "Kiro ACP 响应缺少 result 字段", isAuthError: false))
    }

    public static func parseUsageResponse(_ result: [String: Any], isWorking: Bool = false) -> QuotaSnapshot? {
        let email = ProviderHTTPClient.firstString(result, keys: ["email", "userEmail", "accountEmail"])
            ?? ProviderHTTPClient.dict(result, "userInfo").flatMap { ProviderHTTPClient.firstString($0, keys: ["email", "userEmail"]) }
        let planName = ProviderHTTPClient.firstString(result, keys: ["planName", "subscriptionTitle", "tier"])
            ?? ProviderHTTPClient.dict(result, "subscriptionInfo").flatMap { ProviderHTTPClient.firstString($0, keys: ["subscriptionTitle", "type", "name"]) }

        let resetDate = QuotaSnapshot.parseValidResetDate(from: result["nextDateReset"])
            ?? QuotaSnapshot.parseValidResetDate(from: result["resetDate"])
            ?? QuotaSnapshot.parseValidResetDate(from: result["resetsAt"])

        var windows: [QuotaWindow] = []
        var primaryCreditsRem: Int?
        var primaryCreditsTot: Int?
        var subtitleParts: [String] = []

        let breakdowns = (result["usageBreakdownList"] as? [[String: Any]])
            ?? (result["usageBreakdowns"] as? [[String: Any]])
            ?? []

        for item in breakdowns {
            let displayName = ProviderHTTPClient.firstString(item, keys: ["displayName", "resourceType"]) ?? "Credits"
            let limit = ProviderHTTPClient.firstDouble(item, keys: ["usageLimitWithPrecision", "usageLimit", "limit"]) ?? 0
            let used = ProviderHTTPClient.firstDouble(item, keys: ["currentUsageWithPrecision", "currentUsage", "used"]) ?? 0
            let itemReset = QuotaSnapshot.parseValidResetDate(from: item["nextDateReset"]) ?? resetDate

            if limit > 0 {
                let rem = max(0, limit - used)
                let pct = ProviderHTTPClient.remainingPercent(used: used, limit: limit)
                if primaryCreditsRem == nil {
                    primaryCreditsRem = Int(rem.rounded())
                    primaryCreditsTot = Int(limit.rounded())
                }
                windows.append(QuotaWindow(
                    label: displayName,
                    remainingPercent: pct,
                    resetsAt: itemReset,
                    isPrimary: windows.isEmpty,
                    isExhausted: rem <= 0
                ))
                subtitleParts.append("\(displayName) 剩 \(ProviderHTTPClient.formatCompactNumber(rem))/\(ProviderHTTPClient.formatCompactNumber(limit))")
            }

            // Free trial / bonus credit sub-bucket
            if let trial = item["freeTrialInfo"] as? [String: Any],
               let tStatus = ProviderHTTPClient.stringValue(trial["freeTrialStatus"])?.uppercased(),
               tStatus == "ACTIVE" {
                let tLimit = ProviderHTTPClient.firstDouble(trial, keys: ["usageLimitWithPrecision", "usageLimit"]) ?? 0
                let tUsed = ProviderHTTPClient.firstDouble(trial, keys: ["currentUsageWithPrecision", "currentUsage"]) ?? 0
                if tLimit > 0 {
                    let tRem = max(0, tLimit - tUsed)
                    let tReset = QuotaSnapshot.parseValidResetDate(from: trial["freeTrialExpiry"])
                    windows.append(QuotaWindow(
                        label: "赠送试用积分",
                        remainingPercent: ProviderHTTPClient.remainingPercent(used: tUsed, limit: tLimit),
                        resetsAt: tReset,
                        isPrimary: windows.isEmpty,
                        isExhausted: tRem <= 0
                    ))
                }
            }

            if let bonuses = item["bonuses"] as? [[String: Any]] {
                for bonus in bonuses {
                    let status = ProviderHTTPClient.stringValue(bonus["status"])?.uppercased() ?? "ACTIVE"
                    guard status == "ACTIVE" else { continue }
                    let bLimit = ProviderHTTPClient.firstDouble(bonus, keys: ["usageLimit", "limit"]) ?? 0
                    let bUsed = ProviderHTTPClient.firstDouble(bonus, keys: ["currentUsage", "used"]) ?? 0
                    if bLimit > 0 {
                        let bName = ProviderHTTPClient.firstString(bonus, keys: ["displayName", "bonusCode"]) ?? "额外赠送包"
                        windows.append(QuotaWindow(
                            label: bName,
                            remainingPercent: ProviderHTTPClient.remainingPercent(used: bUsed, limit: bLimit),
                            resetsAt: QuotaSnapshot.parseValidResetDate(from: bonus["expiresAt"]),
                            isPrimary: windows.isEmpty,
                            isExhausted: bUsed >= bLimit
                        ))
                    }
                }
            }
        }

        // Direct flat shape fallback (used/limit at root)
        if windows.isEmpty,
           let limit = ProviderHTTPClient.firstDouble(result, keys: ["usageLimit", "limit", "totalCredits"]),
           limit > 0 {
            let used = ProviderHTTPClient.firstDouble(result, keys: ["currentUsage", "used", "usedCredits"]) ?? 0
            let rem = max(0, limit - used)
            primaryCreditsRem = Int(rem.rounded())
            primaryCreditsTot = Int(limit.rounded())
            windows.append(QuotaWindow(
                label: "Kiro 积分",
                remainingPercent: ProviderHTTPClient.remainingPercent(used: used, limit: limit),
                resetsAt: resetDate,
                isPrimary: true,
                isExhausted: rem <= 0
            ))
        }

        guard let primary = windows.first else { return nil }
        return QuotaSnapshot(
            agentID: .kiro,
            remainingPercent: primary.remainingPercent,
            creditsRemaining: primaryCreditsRem,
            creditsTotal: primaryCreditsTot,
            accountEmail: email,
            planTier: planName ?? "Kiro",
            primaryLabel: primary.label,
            resetsAt: primary.resetsAt ?? resetDate,
            windows: windows,
            subtitle: subtitleParts.isEmpty ? nil : subtitleParts.prefix(2).joined(separator: " · "),
            isWorking: isWorking,
            sourceDescription: "Kiro CLI (ACP)"
        )
    }
}
