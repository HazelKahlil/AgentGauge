import Foundation

/// Shared HTTP client, JSON extraction, browser-cookie loader, and CLI runner used by all
/// direct-protocol and profiled providers. Automatically routes every HTTP call through
/// `NoRedirectSessionDelegate` and records redacted telemetry in `QuotaResponseLog.current`.
public enum ProviderOutcome<Value: Sendable>: Sendable {
    case success(Value)
    case failure(QuotaSnapshot)

    public struct FailureError: Error, Sendable {
        public let snapshot: QuotaSnapshot
    }

    public func get() throws -> Value {
        switch self {
        case .success(let value): return value
        case .failure(let snapshot): throw FailureError(snapshot: snapshot)
        }
    }
}

public enum ProviderHTTPClient {
    public struct HTTPResponse: Sendable {
        public let statusCode: Int
        public let data: Data
        public let headers: [String: String] // lowercased keys

        public func header(_ name: String) -> String? {
            headers[name.lowercased()]
        }

        public var jsonObject: [String: Any]? {
            (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        }

        public var jsonAny: Any? {
            try? JSONSerialization.jsonObject(with: data)
        }

        public var utf8Text: String {
            String(decoding: data, as: UTF8.self)
        }
    }

    public static let noRedirectSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 7.0
        cfg.timeoutIntervalForResource = 11.0
        cfg.httpMaximumConnectionsPerHost = 6
        cfg.httpShouldSetCookies = false
        cfg.httpCookieStorage = nil
        cfg.urlCache = nil
        cfg.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: cfg, delegate: NoRedirectSessionDelegate.shared, delegateQueue: nil)
    }()

    public static let standardBrowserUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/135.0.0.0 Safari/537.36"

    public static func send(
        _ request: URLRequest,
        session: URLSession = ProviderHTTPClient.noRedirectSession,
        requestSecrets: [String] = []
    ) async -> Result<HTTPResponse, Error> {
        let start = Date()
        let method = request.httpMethod ?? "GET"
        let url = request.url ?? URL(string: "https://invalid.local")!
        do {
            let (data, response) = try await session.data(for: request)
            let ms = Int(Date().timeIntervalSince(start) * 1000.0)
            let http = response as? HTTPURLResponse
            let status = http?.statusCode ?? 0
            var lowerHeaders: [String: String] = [:]
            if let all = http?.allHeaderFields {
                for (k, v) in all {
                    lowerHeaders[String(describing: k).lowercased()] = String(describing: v)
                }
            }
            QuotaResponseLog.current?.recordHTTP(
                method: method,
                url: url,
                statusCode: status,
                durationMs: ms,
                contentType: lowerHeaders["content-type"],
                body: data,
                requestSecrets: requestSecrets
            )
            return .success(HTTPResponse(statusCode: status, data: data, headers: lowerHeaders))
        } catch {
            let ms = Int(Date().timeIntervalSince(start) * 1000.0)
            QuotaResponseLog.current?.recordHTTP(
                method: method,
                url: url,
                statusCode: nil,
                durationMs: ms,
                note: error.localizedDescription,
                requestSecrets: requestSecrets
            )
            return .failure(error)
        }
    }

    public static func makeRequest(
        url: URL,
        method: String = "GET",
        bearer: String? = nil,
        cookie: String? = nil,
        extraHeaders: [String: String] = [:],
        jsonBody: Any? = nil,
        rawBody: Data? = nil,
        timeout: TimeInterval = 10.0
    ) -> URLRequest {
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = method
        req.httpShouldHandleCookies = false
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearer, !bearer.isEmpty {
            let clean = bearer.hasPrefix("Bearer ") ? bearer : "Bearer \(bearer)"
            req.setValue(clean, forHTTPHeaderField: "Authorization")
        }
        if let cookie, !cookie.isEmpty {
            req.setValue(cookie, forHTTPHeaderField: "Cookie")
        }
        if let jsonBody, let data = try? JSONSerialization.data(withJSONObject: jsonBody) {
            req.httpBody = data
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let rawBody {
            req.httpBody = rawBody
        }
        for (k, v) in extraHeaders {
            req.setValue(v, forHTTPHeaderField: k)
        }
        return req
    }

    /// Resolves a Cookie header for direct HTTP API calls:
    /// 1) User-pasted manual Cookie in `ProviderCredentialStore` (scoped to site when multi-site)
    /// 2) Active default browser cookies via `BrowserCookieImporter` (respecting `ProviderRefreshContext.allowInteractiveKeychain`)
    public static func resolveCookieHeader(
        for agentID: AgentID,
        url: URL,
        domainSuffixes: [String],
        requestHosts: [String]? = nil,
        filterNames: [String]? = nil,
        siteID: String? = nil
    ) async -> (header: String, cookies: [ImportedCookieRecord], sourceLabel: String)? {
        if let manual = ProviderCredentialStore.shared.manualCookie(for: agentID, siteID: siteID) {
            QuotaResponseLog.current?.registerSecret(manual)
            let parsed = parseManualCookieRecords(manual, defaultDomain: url.host ?? "")
            return (manual, parsed, "手动 Cookie")
        }

        let allowInteractive = ProviderRefreshContext.allowInteractiveKeychain
        let forcePrompt = ProviderRefreshContext.forcePromptAfterDenial
        if let extracted = await BrowserCookieImporter.shared.extractCookieHeader(
            for: url,
            domainSuffixes: domainSuffixes,
            requestHosts: requestHosts,
            filterNames: filterNames,
            allowInteractiveKeychain: allowInteractive,
            forcePromptAfterDenial: forcePrompt
        ) {
            QuotaResponseLog.current?.registerSecret(extracted.header)
            return (extracted.header, extracted.cookies, extracted.browserName ?? "默认浏览器")
        }
        return nil
    }

    public static func parseManualCookieRecords(_ header: String, defaultDomain: String) -> [ImportedCookieRecord] {
        header.split(separator: ";").compactMap { pair in
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2 else { return nil }
            let name = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
            let value = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return nil }
            return ImportedCookieRecord(
                domain: defaultDomain,
                path: "/",
                name: name,
                value: value,
                expiresAt: nil,
                isSecure: true,
                isHTTPOnly: false
            )
        }
    }

    // MARK: - Honest Failure & Balance Snapshot Builders

    public static func unavailable(
        _ agentID: AgentID,
        message: String,
        source: String? = nil,
        requiresWebLogin: Bool = false,
        isWorking: Bool = false
    ) -> QuotaSnapshot {
        QuotaSnapshot(
            agentID: agentID,
            remainingPercent: nil,
            isWorking: isWorking,
            sourceDescription: source ?? agentID.shortName,
            requiresWebLogin: requiresWebLogin,
            errorMessage: message
        )
    }

    public static func authRejected(
        _ agentID: AgentID,
        isAPIKey: Bool,
        statusCode: Int? = nil,
        detail: String? = nil
    ) -> QuotaSnapshot {
        let codeHint = statusCode.map { "（HTTP \($0)）" } ?? ""
        let msg: String
        if let detail, !detail.isEmpty {
            msg = detail
        } else if isAPIKey {
            msg = "API Key 无效或已失效\(codeHint)，请在详情页重新填写"
        } else {
            msg = "浏览器会话已过期\(codeHint)，请点击「登录同步」重新登录"
        }
        return unavailable(
            agentID,
            message: msg,
            source: "\(agentID.shortName) 未认证",
            requiresWebLogin: !isAPIKey && agentID.supportsBrowserLoginSync
        )
    }

    public static func currencySnapshot(
        agentID: AgentID,
        planTier: String,
        windowLabel: String,
        currency: String = "USD",
        balance: Double,
        granted: Double = 0,
        subtitleExtra: String? = nil,
        accountEmail: String? = nil,
        accountHandle: String? = nil,
        resetsAt: Date? = nil,
        windows extraWindows: [QuotaWindow] = [],
        sourceDescription: String,
        isWorking: Bool = false
    ) -> QuotaSnapshot {
        let upper = currency.uppercased()
        let isCNY = upper == "CNY" || upper == "RMB" || upper == "¥"
        let isEUR = upper == "EUR" || upper == "€"
        let symbol = isCNY ? "¥" : (isEUR ? "€" : "$")
        let halfScale: Double = isCNY ? 20.0 : 5.0
        var snap = CurrencyBalanceGauge.makeSnapshot(
            agentID: agentID,
            planTier: planTier,
            windowLabel: windowLabel,
            symbol: symbol,
            totalBalance: max(0, balance),
            grantedBalance: max(0, granted),
            halfScale: halfScale,
            isAvailable: balance > 0.0001,
            isWorking: isWorking,
            sourceDescription: sourceDescription
        )
        if accountEmail != nil || accountHandle != nil || resetsAt != nil || !extraWindows.isEmpty || subtitleExtra != nil {
            let mergedSub: String? = {
                if let extra = subtitleExtra, !extra.isEmpty {
                    if let base = snap.subtitle, !base.isEmpty { return "\(base) · \(extra)" }
                    return extra
                }
                return snap.subtitle
            }()
            let mergedWins = extraWindows.isEmpty ? snap.windows : (extraWindows + snap.windows)
            let primaryRem = extraWindows.first?.remainingPercent ?? snap.remainingPercent
            snap = QuotaSnapshot(
                agentID: agentID,
                remainingPercent: primaryRem,
                creditsRemaining: snap.creditsRemaining,
                creditsTotal: snap.creditsTotal,
                balanceDisplay: extraWindows.isEmpty ? snap.balanceDisplay : nil,
                dockBalanceShort: extraWindows.isEmpty ? snap.dockBalanceShort : nil,
                accountEmail: accountEmail,
                accountHandle: accountHandle,
                planTier: snap.planTier,
                primaryLabel: mergedWins.first?.label ?? snap.primaryLabel,
                resetsAt: resetsAt ?? extraWindows.first?.resetsAt,
                resetText: snap.resetText,
                windows: mergedWins,
                subtitle: mergedSub,
                isWorking: isWorking,
                sourceDescription: sourceDescription
            )
        }
        return snap
    }

    // MARK: - Safe JSON Coercion Helpers (Handles String-or-Number Payloads)

    public static func doubleValue(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            let cleaned = s.replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "$", with: "")
                .replacingOccurrences(of: "¥", with: "")
                .replacingOccurrences(of: "%", with: "")
            if let d = Double(cleaned), d.isFinite { return d }
        }
        return nil
    }

    public static func intValue(_ raw: Any?) -> Int? {
        doubleValue(raw).map { Int($0.rounded()) }
    }

    public static func boolValue(_ raw: Any?) -> Bool? {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return n.boolValue }
        }
        if let s = (raw as? String)?.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
            if s == "true" || s == "1" { return true }
            if s == "false" || s == "0" { return false }
        }
        return nil
    }

    public static func stringValue(_ raw: Any?) -> String? {
        if let s = (raw as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        return nil
    }

    public static func dict(_ root: [String: Any]?, _ path: String...) -> [String: Any]? {
        var cur: Any? = root
        for key in path {
            guard let d = cur as? [String: Any] else { return nil }
            cur = d[key]
        }
        return cur as? [String: Any]
    }

    public static func value(_ root: [String: Any]?, _ path: String...) -> Any? {
        var cur: Any? = root
        for key in path {
            guard let d = cur as? [String: Any] else { return nil }
            cur = d[key]
        }
        return cur
    }

    public static func firstDouble(_ dict: [String: Any], keys: [String]) -> Double? {
        for k in keys {
            if let v = doubleValue(dict[k]) { return v }
        }
        return nil
    }

    public static func firstString(_ dict: [String: Any], keys: [String]) -> String? {
        for k in keys {
            if let v = stringValue(dict[k]) { return v }
        }
        return nil
    }

    /// Computes remaining percentage from `(used, limit)` safely in `0...100`.
    public static func remainingPercent(used: Double, limit: Double) -> Double {
        guard limit > 0 else { return 0 }
        let pct = (1.0 - (used / limit)) * 100.0
        return max(0, min(100, pct))
    }

    /// Computes remaining percentage from `(remaining, limit)` safely in `0...100`.
    public static func remainingPercent(remaining: Double, limit: Double) -> Double {
        guard limit > 0 else { return 0 }
        let pct = (remaining / limit) * 100.0
        return max(0, min(100, pct))
    }

    /// Runs a CLI binary with bounded timeout, sanitized environment, and deterministic reaping via `SubprocessReaper`.
    public static func runCLI(
        executableNames: [String],
        extraSearchPaths: [String] = [],
        arguments: [String],
        timeout: TimeInterval = 5.0
    ) -> (exitCode: Int32, stdout: Data, stderr: Data)? {
        guard let bin = findExecutable(names: executableNames, extraPaths: extraSearchPaths) else {
            return nil
        }
        return runExecutable(path: bin, arguments: arguments, timeout: timeout)
    }

    public static func findExecutable(names: [String], extraPaths: [String] = []) -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var dirs = extraPaths + [
            "\(home)/.local/bin",
            "\(home)/.cargo/bin",
            "\(home)/.npm-global/bin",
            "\(home)/.bun/bin",
            "\(home)/go/bin",
            "/opt/homebrew/bin",
            "/usr/local/bin",
            "/usr/bin",
            "/bin"
        ]
        if let envPath = ProcessInfo.processInfo.environment["PATH"] {
            dirs.append(contentsOf: envPath.split(separator: ":").map(String.init))
        }
        var seen = Set<String>()
        for name in names {
            if name.hasPrefix("/"), fm.isExecutableFile(atPath: name) {
                return name
            }
            for dir in dirs where seen.insert("\(dir)/\(name)").inserted {
                let candidate = "\(dir)/\(name)"
                if fm.isExecutableFile(atPath: candidate) {
                    return candidate
                }
            }
        }
        return nil
    }

    public static func runExecutable(
        path: String,
        arguments: [String],
        timeout: TimeInterval = 5.0,
        stdinData: Data? = nil,
        maxBytes: Int = 524_288
    ) -> (exitCode: Int32, stdout: Data, stderr: Data)? {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: path)
        proc.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        proc.standardOutput = outPipe
        proc.standardError = errPipe

        var inPipe: Pipe?
        if stdinData != nil {
            let p = Pipe()
            proc.standardInput = p
            inPipe = p
        } else {
            proc.standardInput = FileHandle.nullDevice
        }

        var env = SubprocessEnvSanitizer.sanitizedEnvironment(from: ProcessInfo.processInfo.environment)
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["HOME"] = home
        let basePath = env["PATH"] ?? "/usr/bin:/bin"
        env["PATH"] = "\(home)/.local/bin:\(home)/.cargo/bin:\(home)/.npm-global/bin:/opt/homebrew/bin:/usr/local/bin:\(basePath)"
        proc.environment = env

        do {
            try proc.run()
        } catch {
            return nil
        }

        if let stdinData, let writer = inPipe?.fileHandleForWriting {
            try? writer.write(contentsOf: stdinData)
            try? writer.close()
        }

        let outFD = outPipe.fileHandleForReading.fileDescriptor
        let errFD = errPipe.fileHandleForReading.fileDescriptor
        for fd in [outFD, errFD] {
            let flags = fcntl(fd, F_GETFL)
            if flags >= 0 { _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK) }
        }

        var outData = Data()
        var errData = Data()
        var buf = [UInt8](repeating: 0, count: 16_384)
        let deadline = Date().addingTimeInterval(timeout)

        func drain(_ fd: Int32, into dst: inout Data, limit: Int) {
            while dst.count < limit {
                let n = Darwin.read(fd, &buf, buf.count)
                if n > 0 { dst.append(buf, count: n) } else { break }
            }
        }

        while Date() < deadline {
            drain(outFD, into: &outData, limit: maxBytes)
            drain(errFD, into: &errData, limit: 65_536)
            if !proc.isRunning {
                drain(outFD, into: &outData, limit: maxBytes)
                drain(errFD, into: &errData, limit: 65_536)
                break
            }
            Thread.sleep(forTimeInterval: 0.01)
        }

        if proc.isRunning {
            SubprocessReaper.terminateAndReap(proc, killChildrenOfScriptPID: proc.processIdentifier)
            return nil
        }
        proc.waitUntilExit()
        drain(outFD, into: &outData, limit: maxBytes)
        drain(errFD, into: &errData, limit: 65_536)
        return (proc.terminationStatus, outData, errData)
    }

    public static func formatCompactNumber(_ value: Double) -> String {
        let absV = abs(value)
        if absV >= 1_000_000_000 { return String(format: "%.2fB", value / 1_000_000_000) }
        if absV >= 1_000_000 { return String(format: "%.1fM", value / 1_000_000) }
        if absV >= 10_000 { return String(format: "%.1fk", value / 1_000) }
        if absV >= 1_000 { return String(format: "%.0f", value) }
        if abs(value.rounded() - value) < 0.01 { return String(format: "%.0f", value) }
        return String(format: "%.2f", value)
    }

    public static func formatMoney(_ value: Double, currency: String = "USD") -> String {
        let upper = currency.uppercased()
        let sym = (upper == "CNY" || upper == "RMB" || upper == "¥") ? "¥" : (upper == "EUR" ? "€" : "$")
        return String(format: "%@%.2f", sym, value)
    }
}
