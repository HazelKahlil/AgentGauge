import AppKit
import Foundation
import SQLite3

private final class CodexSnapshotCache: @unchecked Sendable {
    static let shared = CodexSnapshotCache()
    private let lock = NSLock()
    private var cached: QuotaSnapshot?
    private var cachedIdentity: String?
    private var cachedAt: Date = .distantPast

    func invalidate() {
        lock.lock()
        cached = nil
        cachedIdentity = nil
        cachedAt = .distantPast
        lock.unlock()
    }

    func get(identityKey: String, isAppRunning: Bool, isWorking: Bool, latestActivityMtime: Date?) -> QuotaSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        guard let snap = cached, cachedIdentity == identityKey else { return nil }
        let now = Date()
        if let reset = QuotaSnapshot.sanitizedResetDate(snap.resetsAt), now >= reset {
            return nil
        }
        for w in snap.windows {
            if let r = QuotaSnapshot.sanitizedResetDate(w.resetsAt), now >= r {
                return nil
            }
        }
        // Activity-aware TTL: avoid spawning `codex app-server` (~3.5s) every 85s when no new prompts were written!
        let hasNewActivity = latestActivityMtime.map { $0 > cachedAt } ?? false
        let maxAge: TimeInterval = if isWorking {
            65.0
        } else if hasNewActivity {
            45.0
        } else if isAppRunning {
            300.0
        } else {
            600.0
        }
        guard now.timeIntervalSince(cachedAt) <= maxAge else {
            return nil
        }
        return snap
    }

    func set(_ snap: QuotaSnapshot, identityKey: String) {
        lock.lock()
        cached = snap
        cachedIdentity = identityKey
        cachedAt = Date()
        lock.unlock()
    }
}

public struct CodexProvider: UsageProvider {
    public let agentID: AgentID = .codex

    public init() {}

    public static func invalidateCache() {
        CodexSnapshotCache.shared.invalidate()
    }

    public func fetchSnapshot() async -> QuotaSnapshot {
        let isWorking = Self.checkIsWorking()
        let isAppRunning = await MainActor.run {
            AgentID.codex.bundleIdentifiers.contains { bid in
                !NSRunningApplication.runningApplications(withBundleIdentifier: bid).isEmpty
            }
        }
        // Always read current local auth identity BEFORE checking cache so switching Codex accounts immediately invalidates stale cache!
        let localAuth = Self.readLocalAuthIdentity()
        let identityKey = localAuth.identityKey
        let latestActivity = Self.latestCodexActivityMtime()
        if let recent = CodexSnapshotCache.shared.get(identityKey: identityKey, isAppRunning: isAppRunning, isWorking: isWorking, latestActivityMtime: latestActivity) {
            return QuotaSnapshot(
                agentID: .codex,
                remainingPercent: recent.remainingPercent,
                creditsRemaining: recent.creditsRemaining,
                creditsTotal: recent.creditsTotal,
                accountEmail: recent.accountEmail,
                planTier: recent.planTier,
                primaryLabel: recent.primaryLabel,
                resetsAt: recent.resetsAt,
                resetText: recent.resetText,
                windows: recent.windows,
                subtitle: recent.subtitle,
                isWorking: isWorking,
                sourceDescription: recent.sourceDescription,
                updatedAt: recent.updatedAt
            )
        }

        guard let codexPath = Self.findCodexBinary() else {
            return QuotaSnapshot(
                agentID: .codex,
                remainingPercent: nil,
                accountEmail: localAuth.email,
                planTier: localAuth.planTier,
                isWorking: isWorking,
                sourceDescription: "Codex CLI 未找到",
                requiresWebLogin: false,
                errorMessage: "未找到 codex 可执行文件（请在终端安装并登录 codex）"
            )
        }

        do {
            let rpc = try await Self.queryAccountAndRateLimits(codexPath: codexPath)
            let acctDict = rpc.account?["account"] as? [String: Any]
            let rpcEmail = acctDict?["email"] as? String
            let workspaceName = acctDict?["workspaceName"] as? String
            let rawPlan = (acctDict?["planType"] as? String)
                ?? ((rpc.rateLimits?["rateLimits"] as? [String: Any])?["planType"] as? String)
                ?? localAuth.rawPlan

            let resolvedEmail = rpcEmail?.nilIfEmpty ?? localAuth.email
            let resolvedPlan = Self.formatOpenAIPlan(rawPlan: rawPlan, workspaceName: workspaceName) ?? localAuth.planTier

            guard let rateLimits = rpc.rateLimits?["rateLimits"] as? [String: Any] else {
                return QuotaSnapshot(
                    agentID: .codex,
                    remainingPercent: nil,
                    accountEmail: resolvedEmail,
                    planTier: resolvedPlan,
                    isWorking: isWorking,
                    sourceDescription: "Codex app-server",
                    requiresWebLogin: false,
                    errorMessage: "未返回 rateLimits（请在终端运行 `codex login` 登录）"
                )
            }

            struct ParsedCodexWin {
                let id: String
                let label: String
                let remaining: Double
                let resetsAt: Date?
                let isCoreGate: Bool
            }

            var parsedWins: [ParsedCodexWin] = []

            if let primary = rateLimits["primary"] as? [String: Any],
               let used = Self.doubleValue(primary["usedPercent"]) {
                let remaining = max(0, min(100, 100.0 - used))
                let resetDate = Self.dateValue(primary["resetsAt"])
                let mins = primary["windowDurationMins"] as? Int
                let label = Self.windowLabel(mins: mins, fallback: "主窗口额度")
                parsedWins.append(ParsedCodexWin(id: "core_primary", label: label, remaining: remaining, resetsAt: resetDate, isCoreGate: true))
            }

            if let secondary = rateLimits["secondary"] as? [String: Any],
               let used = Self.doubleValue(secondary["usedPercent"]) {
                let remaining = max(0, min(100, 100.0 - used))
                let resetDate = Self.dateValue(secondary["resetsAt"])
                let mins = secondary["windowDurationMins"] as? Int
                let label = Self.windowLabel(mins: mins, fallback: "周额度")
                parsedWins.append(ParsedCodexWin(id: "core_secondary", label: label, remaining: remaining, resetsAt: resetDate, isCoreGate: true))
            }

            // Surface any separate model-specific pools returned in `rateLimitsByLimitId` (e.g. o3 / pro / spark)
            if let byId = rpc.rateLimits?["rateLimitsByLimitId"] as? [String: Any] {
                let mainLimitId = (rateLimits["limitId"] as? String) ?? "codex"
                for (limitKey, val) in byId.sorted(by: { $0.key < $1.key }) where limitKey != mainLimitId {
                    guard let entry = val as? [String: Any],
                          let p = entry["primary"] as? [String: Any],
                          let used = Self.doubleValue(p["usedPercent"]) else { continue }
                    let rem = max(0, min(100, 100.0 - used))
                    let rDate = Self.dateValue(p["resetsAt"])
                    let name = ((entry["limitName"] as? String)?.nilIfEmpty) ?? limitKey
                    parsedWins.append(ParsedCodexWin(id: "extra_\(limitKey)", label: "\(name) 额度", remaining: rem, resetsAt: rDate, isCoreGate: false))
                }
            }

            // Series-gate bottleneck law: true usable remaining = min(5h window, 7d weekly window)
            let coreGates = parsedWins.filter(\.isCoreGate)
            let limiting = (coreGates.isEmpty ? parsedWins : coreGates)
                .min(by: { $0.remaining < $1.remaining })

            var windows: [QuotaWindow] = []
            if let lim = limiting {
                let ordered = [lim] + parsedWins.filter { $0.id != lim.id }
                windows = ordered.enumerated().map { idx, w in
                    QuotaWindow(
                        label: w.label,
                        remainingPercent: w.remaining,
                        resetsAt: w.resetsAt,
                        isPrimary: idx == 0
                    )
                }
            }

            var subtitleParts: [String] = []
            if let credits = rateLimits["credits"] as? [String: Any],
               let balanceStr = credits["balance"] as? String,
               let bal = Double(balanceStr), bal > 0.005 {
                subtitleParts.append(String(format: "Credits $%.2f", bal))
            }
            if let resetCredits = rpc.rateLimits?["rateLimitResetCredits"] as? [String: Any],
               let avail = resetCredits["availableCount"] as? Int, avail > 0 {
                subtitleParts.append("满额重置券 ×\(avail)")
            }

            let snap = QuotaSnapshot(
                agentID: .codex,
                remainingPercent: limiting?.remaining,
                accountEmail: resolvedEmail,
                planTier: resolvedPlan,
                primaryLabel: limiting?.label ?? "周额度",
                resetsAt: limiting?.resetsAt,
                windows: windows,
                subtitle: subtitleParts.isEmpty ? nil : subtitleParts.joined(separator: " · "),
                isWorking: isWorking,
                sourceDescription: "Codex 本地账号"
            )
            if limiting != nil {
                CodexSnapshotCache.shared.set(snap, identityKey: identityKey)
            }
            return snap
        } catch {
            return QuotaSnapshot(
                agentID: .codex,
                remainingPercent: nil,
                accountEmail: localAuth.email,
                planTier: localAuth.planTier,
                isWorking: isWorking,
                sourceDescription: "Codex CLI",
                requiresWebLogin: false,
                errorMessage: error.localizedDescription
            )
        }
    }

    private struct LocalAuthInfo {
        let email: String?
        let rawPlan: String?
        let planTier: String?
        let authMtime: TimeInterval

        var identityKey: String {
            let em = email?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? "none"
            return "\(em)|\(Int(authMtime))"
        }
    }

    private static func readLocalAuthIdentity() -> LocalAuthInfo {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let authPath = "\(home)/.codex/auth.json"
        let authMtime = ((try? FileManager.default.attributesOfItem(atPath: authPath))?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: authPath)),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any] else {
            return LocalAuthInfo(email: nil, rawPlan: nil, planTier: nil, authMtime: authMtime)
        }

        var email: String?
        var rawPlan: String?

        for key in ["id_token", "access_token"] {
            guard let jwt = tokens[key] as? String,
                  let claims = jwt.decodeJWTPayload() else { continue }
            if email == nil {
                email = (claims["email"] as? String)
                    ?? ((claims["https://api.openai.com/profile"] as? [String: Any])?["email"] as? String)
            }
            if rawPlan == nil {
                rawPlan = (claims["https://api.openai.com/auth"] as? [String: Any])?["chatgpt_plan_type"] as? String
            }
        }
        return LocalAuthInfo(
            email: email,
            rawPlan: rawPlan,
            planTier: formatOpenAIPlan(rawPlan: rawPlan, workspaceName: nil),
            authMtime: authMtime
        )
    }

    public static func formatOpenAIPlan(rawPlan: String?, workspaceName: String?) -> String? {
        guard let raw = rawPlan?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !raw.isEmpty else {
            return nil
        }
        switch raw {
        case "pro", "pro20x", "pro_20x", "pro-20x":
            return "ChatGPT Pro (20x)"
        case "prolite", "pro_lite", "pro-lite", "pro5x", "pro_5x", "pro-5x":
            return "ChatGPT Pro Lite (5x)"
        case "plus":
            return "ChatGPT Plus"
        case "team", "business":
            if let ws = workspaceName?.nilIfEmpty {
                return "Team (\(ws))"
            }
            return "ChatGPT Team"
        case "enterprise":
            return "Enterprise"
        case "edu":
            return "ChatGPT Edu"
        case "go":
            return "ChatGPT Go"
        case "free":
            return "Free"
        default:
            return raw.capitalized
        }
    }

    static func codexBinaryCandidates(home: String = FileManager.default.homeDirectoryForCurrentUser.path) -> [String] {
        var candidates = [
            "\(home)/.local/bin/codex",
            "\(home)/.npm-global/bin/codex",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "/Applications/Codex.app/Contents/Resources/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/Applications/ChatGPT.app/Contents/Resources/app/bin/codex"
        ]
        let nvmRoot = "\(home)/.nvm/versions/node"
        if let versions = try? FileManager.default.contentsOfDirectory(atPath: nvmRoot) {
            for ver in versions.sorted().reversed() {
                candidates.append("\(nvmRoot)/\(ver)/bin/codex")
            }
        }
        return candidates
    }

    private static func findCodexBinary() -> String? {
        for path in codexBinaryCandidates() where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    private struct RPCBundle: @unchecked Sendable {
        let account: [String: Any]?
        let rateLimits: [String: Any]?
    }

    private static func queryAccountAndRateLimits(codexPath: String) async throws -> RPCBundle {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: codexPath)
                process.arguments = ["app-server"]

                var env = ProcessInfo.processInfo.environment
                let home = FileManager.default.homeDirectoryForCurrentUser.path
                let extraPath = "\(home)/.npm-global/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"
                env["PATH"] = extraPath + ":" + (env["PATH"] ?? "")
                process.environment = env

                let stdinPipe = Pipe()
                let stdoutPipe = Pipe()
                process.standardInput = stdinPipe
                process.standardOutput = stdoutPipe
                process.standardError = FileHandle.nullDevice

                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }

                let clientVer = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0.0"
                let requests: [[String: Any]] = [
                    ["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["clientInfo": ["name": "AgentGauge", "version": clientVer]]],
                    ["jsonrpc": "2.0", "method": "initialized", "params": [:]],
                    ["jsonrpc": "2.0", "id": 2, "method": "account/read", "params": [:]],
                    ["jsonrpc": "2.0", "id": 3, "method": "account/rateLimits/read", "params": [:]]
                ]
                for req in requests {
                    if let data = try? JSONSerialization.data(withJSONObject: req) {
                        stdinPipe.fileHandleForWriting.write(data)
                        stdinPipe.fileHandleForWriting.write(Data("\n".utf8))
                    }
                }

                let deadline = Date().addingTimeInterval(8.0)
                var buffer = Data()
                var acctResult: [String: Any]?
                var rateResult: [String: Any]?

                let fd = stdoutPipe.fileHandleForReading.fileDescriptor
                while Date() < deadline {
                    var pfd = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
                    let rc = poll(&pfd, 1, 200)
                    if rc > 0 && (pfd.revents & Int16(POLLIN)) != 0 {
                        let chunk = stdoutPipe.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        buffer.append(chunk)
                        if let text = String(data: buffer, encoding: .utf8) {
                            for line in text.split(separator: "\n") {
                                guard let lineData = line.data(using: .utf8),
                                      let obj = try? JSONSerialization.jsonObject(with: lineData) as? [String: Any],
                                      let id = obj["id"] as? Int,
                                      let result = obj["result"] as? [String: Any] else {
                                    continue
                                }
                                if id == 2 { acctResult = result }
                                if id == 3 { rateResult = result }
                            }
                        }
                        if rateResult != nil && acctResult != nil { break }
                    } else if rc == 0 && !process.isRunning {
                        break
                    }
                }

                try? stdinPipe.fileHandleForWriting.close()
                SubprocessReaper.terminateAndReap(process)
                try? stdoutPipe.fileHandleForReading.close()

                if rateResult != nil {
                    continuation.resume(returning: RPCBundle(account: acctResult, rateLimits: rateResult))
                } else {
                    continuation.resume(throwing: NSError(domain: "CodexProvider", code: -1, userInfo: [NSLocalizedDescriptionKey: "Codex app-server 响应较慢（已保留上次状态）"]))
                }
            }
        }
    }

    private static func latestCodexActivityMtime() -> Date? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths = [
            "\(home)/.codex/history.jsonl",
            "\(home)/.codex/state_5.sqlite-wal",
            "\(home)/.codex/state_5.sqlite"
        ]
        var newest: Date?
        for p in paths {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: p),
               let m = attrs[.modificationDate] as? Date {
                if newest == nil || m > newest! { newest = m }
            }
        }
        return newest
    }

    private static func checkIsWorking() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let dbPath = "\(home)/.codex/thread_history_1.sqlite"
        guard FileManager.default.fileExists(atPath: dbPath) else { return false }

        var db: OpaquePointer?
        guard sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            return false
        }
        defer { sqlite3_close(db) }

        let sql = "SELECT status FROM thread_turns ORDER BY rollout_ordinal DESC LIMIT 5;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return false
        }
        defer { sqlite3_finalize(stmt) }

        while sqlite3_step(stmt) == SQLITE_ROW {
            if let cStr = sqlite3_column_text(stmt, 0) {
                let status = String(cString: cStr).lowercased()
                if status == "in_progress" || status == "running" || status == "pending" || status == "streaming" {
                    return true
                }
            }
        }
        return false
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let s = any as? String { return Double(s) }
        return nil
    }

    static func dateValue(_ any: Any?) -> Date? {
        QuotaSnapshot.parseValidResetDate(from: any)
    }

    private static func windowLabel(mins: Int?, fallback: String) -> String {
        guard let mins else { return fallback }
        if mins >= 10080 { return "7d 周额度" }
        if mins >= 1440 { return "\(mins / 1440)d 额度" }
        if mins >= 60 { return "\(mins / 60)h 会话额度" }
        return "\(mins)m 额度"
    }
}
