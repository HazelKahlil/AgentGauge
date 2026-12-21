import Foundation

/// Task-local refresh context carried from `AgentGaugeStore` into providers so direct HTTP
/// cookie providers know whether macOS Keychain prompts are permitted during the current call.
public enum ProviderRefreshContext {
    @TaskLocal public static var allowInteractiveKeychain: Bool = false
    @TaskLocal public static var forcePromptAfterDenial: Bool = false
    @TaskLocal public static var forceRefresh: Bool = false
}

/// Prevents URLSession from forwarding manually attached `Cookie` or `Authorization` headers
/// across HTTP 3xx redirects (e.g. when a logged-out endpoint redirects to an SSO / marketing host).
public final class NoRedirectSessionDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    public static let shared = NoRedirectSessionDelegate()

    public func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

/// In-memory, redacted HTTP & probe diagnostics for a single provider refresh.
/// Never written to disk; automatically strips all request/response headers and redacts
/// tokens, API keys, cookies, and secret JSON keys before keeping a bounded preview.
public final class QuotaResponseLog: @unchecked Sendable {
    @TaskLocal public static var current: QuotaResponseLog?

    public struct Entry: Sendable, Equatable, Identifiable {
        public let id: UUID
        public let timestamp: Date
        public let method: String
        public let endpoint: String
        public let statusCode: Int?
        public let durationMs: Int
        public let contentType: String?
        public let bodyPreview: String
        public let note: String?

        public init(
            id: UUID = UUID(),
            timestamp: Date = Date(),
            method: String,
            endpoint: String,
            statusCode: Int?,
            durationMs: Int,
            contentType: String? = nil,
            bodyPreview: String = "",
            note: String? = nil
        ) {
            self.id = id
            self.timestamp = timestamp
            self.method = method
            self.endpoint = endpoint
            self.statusCode = statusCode
            self.durationMs = durationMs
            self.contentType = contentType
            self.bodyPreview = bodyPreview
            self.note = note
        }
    }

    public struct Summary: Sendable, Equatable {
        public let agentID: AgentID
        public let capturedAt: Date
        public let entries: [Entry]

        public init(agentID: AgentID, capturedAt: Date = Date(), entries: [Entry]) {
            self.agentID = agentID
            self.capturedAt = capturedAt
            self.entries = entries
        }

        public var redactedReportText: String {
            let iso = ISO8601DateFormatter()
            var lines: [String] = [
                "\(AppIdentity.name) 连接诊断报告（已自动脱敏，不含 Cookie / Token / Header）",
                "服务: \(agentID.displayName) (\(agentID.rawValue))",
                "时间: \(iso.string(from: capturedAt))",
                "请求记录: \(entries.count) 条"
            ]
            for (idx, e) in entries.enumerated() {
                let status = e.statusCode.map(String.init) ?? "ERR"
                lines.append("")
                lines.append("[\(idx + 1)] \(e.method) \(e.endpoint) -> HTTP \(status) (\(e.durationMs)ms)")
                if let ct = e.contentType, !ct.isEmpty {
                    lines.append("    Content-Type: \(ct)")
                }
                if let note = e.note, !note.isEmpty {
                    lines.append("    Note: \(note)")
                }
                if !e.bodyPreview.isEmpty {
                    lines.append("    Body: \(e.bodyPreview)")
                }
            }
            return lines.joined(separator: "\n")
        }
    }

    private let lock = NSLock()
    private var entries: [Entry] = []
    private var extraSecrets: [String] = []
    private let maxEntries = 24
    private let maxBodyBytes = 4096

    public init(extraSecrets: [String] = []) {
        self.extraSecrets = extraSecrets
    }

    public func registerSecret(_ secret: String?) {
        guard let s = secret?.trimmingCharacters(in: .whitespacesAndNewlines), s.count >= 6 else { return }
        lock.lock()
        if !extraSecrets.contains(s) {
            extraSecrets.append(s)
        }
        lock.unlock()
    }

    public func recordHTTP(
        method: String,
        url: URL,
        statusCode: Int?,
        durationMs: Int,
        contentType: String? = nil,
        body: Data? = nil,
        note: String? = nil,
        requestSecrets: [String] = []
    ) {
        let allSecrets = combinedSecrets(adding: requestSecrets)
        let cleanEndpoint = Self.redactURL(url, secrets: allSecrets)
        let preview = Self.redactBody(body, maxBytes: maxBodyBytes, secrets: allSecrets)
        let cleanNote = note.map { Self.redactText($0, secrets: allSecrets) }

        let entry = Entry(
            method: method.uppercased(),
            endpoint: cleanEndpoint,
            statusCode: statusCode,
            durationMs: max(0, durationMs),
            contentType: contentType,
            bodyPreview: preview,
            note: cleanNote
        )
        lock.lock()
        if entries.count >= maxEntries {
            entries.removeFirst()
        }
        entries.append(entry)
        lock.unlock()
    }

    public func recordNote(source: String, note: String, statusCode: Int? = nil) {
        let allSecrets = combinedSecrets(adding: [])
        let entry = Entry(
            method: "PROBE",
            endpoint: source,
            statusCode: statusCode,
            durationMs: 0,
            contentType: nil,
            bodyPreview: "",
            note: Self.redactText(note, secrets: allSecrets)
        )
        lock.lock()
        if entries.count >= maxEntries {
            entries.removeFirst()
        }
        entries.append(entry)
        lock.unlock()
    }

    public func snapshot(for agentID: AgentID) -> Summary {
        lock.lock()
        let copy = entries
        lock.unlock()
        return Summary(agentID: agentID, entries: copy)
    }

    public static func capture<T: Sendable>(
        for agentID: AgentID,
        extraSecrets: [String] = [],
        isolation: isolated (any Actor)? = #isolation,
        operation: () async -> T
    ) async -> (result: T, summary: Summary) {
        let log = QuotaResponseLog(extraSecrets: extraSecrets)
        let result = await $current.withValue(log) {
            await operation()
        }
        return (result, log.snapshot(for: agentID))
    }

    private func combinedSecrets(adding inline: [String]) -> [String] {
        lock.lock()
        var list = extraSecrets
        lock.unlock()
        for s in inline where s.count >= 6 {
            list.append(s)
        }
        list.append(contentsOf: ProviderCredentialStore.shared.allSecretTokensForRedaction())
        return list
    }

    // MARK: - Strict Redaction

    private static let sensitiveQueryKeys: Set<String> = [
        "key", "api_key", "apikey", "token", "access_token", "refresh_token",
        "secret", "password", "auth", "authorization", "cookie", "session", "signature", "sig"
    ]

    public static func redactURL(_ url: URL, secrets: [String] = []) -> String {
        guard var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return redactText(url.absoluteString, secrets: secrets)
        }
        comps.user = nil
        comps.password = nil
        if let items = comps.queryItems, !items.isEmpty {
            comps.queryItems = items.map { item in
                let lower = item.name.lowercased()
                if sensitiveQueryKeys.contains(lower) || lower.contains("token") || lower.contains("key") || lower.contains("secret") {
                    return URLQueryItem(name: item.name, value: "REDACTED")
                }
                return item
            }
        }
        return redactText(comps.string ?? url.absoluteString, secrets: secrets)
    }

    public static func redactBody(_ data: Data?, maxBytes: Int = 4096, secrets: [String] = []) -> String {
        guard let data, !data.isEmpty else { return "" }
        let clipped = data.count > maxBytes ? data.prefix(maxBytes) : data
        let suffix = data.count > maxBytes ? "… [truncated \(data.count)B]" : ""
        let raw = String(decoding: clipped, as: UTF8.self)
        return redactText(raw, secrets: secrets) + suffix
    }

    public static func redactText(_ input: String, secrets: [String] = []) -> String {
        var text = input
        // 1. Replace any exact known secret string (and URL-encoded variant)
        for secret in secrets where secret.count >= 6 {
            text = text.replacingOccurrences(of: secret, with: "[REDACTED]")
            if let encoded = secret.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
               encoded != secret, encoded.count >= 6 {
                text = text.replacingOccurrences(of: encoded, with: "[REDACTED]")
            }
        }
        // 2. Redact JSON secret-bearing keys (access_token, refresh_token, api_key, cookie, secret, password, jwt, etc.)
        let secretKeyPattern = #""([A-Za-z0-9_\-]*(?:token|secret|password|passwd|api_?key|cookie|authorization|session_?id|private_?key|jwt)[A-Za-z0-9_\-]*)"\s*:\s*"[^"]*""#
        text = text.replacingOccurrences(
            of: secretKeyPattern,
            with: "\"$1\":\"[REDACTED]\"",
            options: [.regularExpression, .caseInsensitive]
        )
        // 3. Redact Bearer tokens & common API key prefixes
        let tokenPatterns = [
            #"Bearer\s+[A-Za-z0-9._\-~+/]+=*"#,
            #"\b(?:sk-[A-Za-z0-9_\-]{12,}|eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]*|ghp_[A-Za-z0-9]{16,}|gho_[A-Za-z0-9]{16,}|hf_[A-Za-z0-9]{12,}|wk-1\.[A-Za-z0-9_\-]{12,}|sgamp_user_[A-Za-z0-9_\-]{8,}|vck_[A-Za-z0-9_\-]{10,}|cpk_[A-Za-z0-9_\-]{10,})\b"#
        ]
        for pat in tokenPatterns {
            text = text.replacingOccurrences(of: pat, with: "[REDACTED]", options: .regularExpression)
        }
        // 4. Redact email addresses in diagnostic bodies so exported reports stay shareable
        text = text.replacingOccurrences(
            of: #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}"#,
            with: "[EMAIL_REDACTED]",
            options: .regularExpression
        )
        return text
    }
}
