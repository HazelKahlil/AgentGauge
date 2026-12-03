import Foundation

/// Validates and normalizes base URLs for self-hosted LLM gateways (`sub2api`, `New API`, `LiteLLM`, `Bifrost`, `LLM Proxy`).
/// Enforces HTTPS everywhere except loopback, `.local`, RFC1918 private LAN, and link-local addresses,
/// and rejects embedded userinfo, queries, or fragments so credentials are never leaked over plain HTTP or redirects.
public enum GatewayURLValidator {
    public enum ValidationError: LocalizedError, Equatable, Sendable {
        case empty
        case invalidSyntax
        case insecureRemoteHTTP
        case forbiddenURLComponents

        public var errorDescription: String? {
            switch self {
            case .empty:
                return "请填写网关地址（例如 https://gateway.example.com）"
            case .invalidSyntax:
                return "网关地址格式无效，请检查域名或端口"
            case .insecureRemoteHTTP:
                return "公网地址必须使用 HTTPS（仅允许本机或内网 IP 使用 HTTP）"
            case .forbiddenURLComponents:
                return "网关地址不可包含用户名/密码、查询参数（?）或锚点（#）"
            }
        }
    }

    /// Normalizes a user-pasted gateway base URL:
    /// - Adds `https://` (or `http://` for local/private hosts) if scheme omitted
    /// - Strips trailing slashes and any configured path suffixes (e.g. `/v1`, `/v1/usage`)
    /// - Validates scheme + host security boundary
    public static func normalize(
        _ raw: String,
        stripSuffixes: [String] = []
    ) -> Result<URL, ValidationError> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.empty) }

        let withScheme: String
        if trimmed.contains("://") {
            withScheme = trimmed
        } else {
            let hostCandidate = trimmed.split(separator: "/").first.map(String.init) ?? trimmed
            let bareHost = extractHostName(fromAuthority: hostCandidate)
            let scheme = isLocalOrPrivateHost(bareHost) ? "http" : "https"
            withScheme = "\(scheme)://\(trimmed)"
        }

        guard var comps = URLComponents(string: withScheme),
              let scheme = comps.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let rawHost = comps.host, !rawHost.isEmpty else {
            return .failure(.invalidSyntax)
        }

        if comps.user != nil || comps.password != nil || comps.query != nil || comps.fragment != nil {
            return .failure(.forbiddenURLComponents)
        }

        if scheme == "http" && !isLocalOrPrivateHost(rawHost) {
            return .failure(.insecureRemoteHTTP)
        }

        var path = comps.path
        while path.hasSuffix("/") {
            path.removeLast()
        }
        let orderedSuffixes = stripSuffixes
            .map { $0.hasPrefix("/") ? $0 : "/" + $0 }
            .sorted { $0.count > $1.count }
        for suffix in orderedSuffixes {
            if path.lowercased().hasSuffix(suffix.lowercased()) {
                path.removeLast(suffix.count)
                while path.hasSuffix("/") {
                    path.removeLast()
                }
                break
            }
        }
        comps.path = path
        guard let finalURL = comps.url else { return .failure(.invalidSyntax) }
        return .success(finalURL)
    }

    public static func isLocalOrPrivateHost(_ rawHost: String) -> Bool {
        var host = rawHost.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local") {
            return true
        }
        if host == "::1" || host == "0:0:0:0:0:0:0:1" {
            return true
        }
        if host.hasPrefix("fe80:") || host.hasPrefix("fc") || host.hasPrefix("fd") {
            // IPv6 link-local (fe80::/10) or unique-local (fc00::/7)
            if host.contains(":") { return true }
        }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        if octets.count == 4 && host.split(separator: ".").count == 4 {
            let a = octets[0], b = octets[1]
            if a == 127 { return true }                      // 127.0.0.0/8 loopback
            if a == 10 { return true }                       // 10.0.0.0/8 RFC1918
            if a == 172 && (16...31).contains(b) { return true } // 172.16.0.0/12 RFC1918
            if a == 192 && b == 168 { return true }          // 192.168.0.0/16 RFC1918
            if a == 169 && b == 254 { return true }          // 169.254.0.0/16 link-local
            if a == 100 && (64...127).contains(b) { return true } // 100.64.0.0/10 Tailscale / CGNAT
        }
        return false
    }

    private static func extractHostName(fromAuthority authority: String) -> String {
        if authority.hasPrefix("["), let end = authority.firstIndex(of: "]") {
            return String(authority[authority.startIndex...end])
        }
        if let colon = authority.lastIndex(of: ":") {
            return String(authority[..<colon])
        }
        return authority
    }
}
