import Foundation

/// Owner-only (`0600`) persistent credential, gateway URL, site selection, and optional manual Cookie store.
/// Stored at `~/Library/Application Support/AgentGauge/credentials.json` (never in UserDefaults, never in git).
/// Keys for multi-site providers (e.g. MiniMax intl vs China) are strictly isolated per `(agentID, siteID)`.
public final class ProviderCredentialStore: @unchecked Sendable {
    public static let shared = ProviderCredentialStore()

    public struct Entry: Codable, Sendable, Equatable {
        public var apiKey: String?
        public var gatewayURL: String?
        public var manualCookie: String?
        public var selectedSiteID: String?
        /// Per-site isolated API keys (e.g. `["intl": "...", "china": "..."]`).
        public var siteAPIKeys: [String: String]?
        /// Per-site isolated manual Cookie headers.
        public var siteManualCookies: [String: String]?

        public init(
            apiKey: String? = nil,
            gatewayURL: String? = nil,
            manualCookie: String? = nil,
            selectedSiteID: String? = nil,
            siteAPIKeys: [String: String]? = nil,
            siteManualCookies: [String: String]? = nil
        ) {
            self.apiKey = apiKey
            self.gatewayURL = gatewayURL
            self.manualCookie = manualCookie
            self.selectedSiteID = selectedSiteID
            self.siteAPIKeys = siteAPIKeys
            self.siteManualCookies = siteManualCookies
        }

        public var isEmpty: Bool {
            (apiKey?.isEmpty ?? true)
                && (gatewayURL?.isEmpty ?? true)
                && (manualCookie?.isEmpty ?? true)
                && (selectedSiteID?.isEmpty ?? true)
                && (siteAPIKeys?.isEmpty ?? true)
                && (siteManualCookies?.isEmpty ?? true)
        }
    }

    private struct DiskPayload: Codable {
        var version: Int = 1
        var entries: [String: Entry] = [:]
    }

    private let lock = NSLock()
    private let fileURL: URL
    private var entries: [String: Entry]

    public static func defaultFileURL() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return appSupport
            .appendingPathComponent("AgentGauge", isDirectory: true)
            .appendingPathComponent("credentials.json")
    }

    public init(fileURL: URL = ProviderCredentialStore.defaultFileURL()) {
        self.fileURL = fileURL
        self.entries = Self.loadFromDisk(fileURL)
    }

    // MARK: - Reads

    public func entry(for agentID: AgentID) -> Entry {
        lock.lock()
        defer { lock.unlock() }
        return entries[agentID.rawValue] ?? Entry()
    }

    public func selectedSiteID(for agentID: AgentID) -> String? {
        let raw = entry(for: agentID).selectedSiteID?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let raw, !raw.isEmpty {
            return raw
        }
        return agentID.siteOptions.first?.id
    }

    public func selectedSite(for agentID: AgentID) -> ProviderSiteOption? {
        let options = agentID.siteOptions
        guard !options.isEmpty else { return nil }
        if let wanted = selectedSiteID(for: agentID),
           let match = options.first(where: { $0.id == wanted }) {
            return match
        }
        return options.first
    }

    /// Returns the stored API key for `agentID` (scoped to `siteID` when multi-site is active).
    public func apiKey(for agentID: AgentID, siteID: String? = nil) -> String? {
        let e = entry(for: agentID)
        let activeSite = siteID ?? (agentID.siteOptions.isEmpty ? nil : selectedSiteID(for: agentID))
        if let activeSite, let scoped = e.siteAPIKeys?[activeSite]?.trimmingCharacters(in: .whitespacesAndNewlines), !scoped.isEmpty {
            return scoped
        }
        if activeSite == nil || activeSite == agentID.siteOptions.first?.id {
            if let fallback = e.apiKey?.trimmingCharacters(in: .whitespacesAndNewlines), !fallback.isEmpty {
                return fallback
            }
        }
        return nil
    }

    public func gatewayURL(for agentID: AgentID) -> String? {
        let v = entry(for: agentID).gatewayURL?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (v?.isEmpty ?? true) ? nil : v
    }

    public func manualCookie(for agentID: AgentID, siteID: String? = nil) -> String? {
        let e = entry(for: agentID)
        let activeSite = siteID ?? (agentID.siteOptions.isEmpty ? nil : selectedSiteID(for: agentID))
        if let activeSite, let scoped = e.siteManualCookies?[activeSite]?.trimmingCharacters(in: .whitespacesAndNewlines), !scoped.isEmpty {
            return scoped
        }
        if activeSite == nil || activeSite == agentID.siteOptions.first?.id {
            if let fallback = e.manualCookie?.trimmingCharacters(in: .whitespacesAndNewlines), !fallback.isEmpty {
                return fallback
            }
        }
        return nil
    }

    public func hasAnyCredential(for agentID: AgentID) -> Bool {
        apiKey(for: agentID) != nil || manualCookie(for: agentID) != nil
    }

    /// Returns every non-empty secret string currently held in the vault (used solely by `QuotaResponseLog` for redaction).
    public func allSecretTokensForRedaction() -> [String] {
        lock.lock()
        let copy = entries
        lock.unlock()
        var out: [String] = []
        for (_, e) in copy {
            if let k = e.apiKey, k.count >= 6 { out.append(k) }
            if let c = e.manualCookie, c.count >= 6 { out.append(c) }
            for (_, v) in e.siteAPIKeys ?? [:] where v.count >= 6 { out.append(v) }
            for (_, v) in e.siteManualCookies ?? [:] where v.count >= 6 { out.append(v) }
        }
        return out
    }

    // MARK: - Sanitization Helpers

    /// Normalizes a pasted API key / bearer token by stripping accidental surrounding whitespace,
    /// newlines, quotes, and leading `Bearer ` prefixes (while preserving multi-line `token\norgURL` pairs such as Devin).
    public static func sanitizeAPIKey(_ raw: String?) -> String? {
        guard var s = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else {
            return nil
        }
        let quotePairs: [(Character, Character)] = [("\"", "\""), ("'", "'"), ("`", "`")]
        var changed = true
        while changed {
            changed = false
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed != s {
                s = trimmed
                changed = true
            }
            for (open, close) in quotePairs {
                if s.count >= 2, s.first == open, s.last == close {
                    s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
                    changed = true
                }
            }
            if s.lowercased().hasPrefix("authorization:") {
                s = String(s.dropFirst("authorization:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
            if s.lowercased().hasPrefix("bearer ") {
                s = String(s.dropFirst("bearer ".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                changed = true
            }
        }
        s = s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        if s.contains("\n") {
            let lines = s.split(separator: "\n", omittingEmptySubsequences: true)
                .map { $0.trimmingCharacters(in: .whitespaces) }
            // Preserve intentional multi-line credentials like Devin (`token\nhttps://app.devin.ai/org/...`)
            let looksMultiPart = lines.count >= 2 && lines.dropFirst().contains { $0.contains("://") || $0.contains("/") }
            s = looksMultiPart ? lines.joined(separator: "\n") : lines.joined()
        }
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }

    // MARK: - Writes

    public func setAPIKey(_ raw: String?, for agentID: AgentID, siteID: String? = nil) {
        let value = Self.sanitizeAPIKey(raw)
        mutate(agentID) { e in
            let activeSite = siteID ?? (agentID.siteOptions.isEmpty ? nil : (e.selectedSiteID ?? agentID.siteOptions.first?.id))
            if let activeSite {
                var map = e.siteAPIKeys ?? [:]
                map[activeSite] = value
                e.siteAPIKeys = map.isEmpty ? nil : map
                if activeSite == agentID.siteOptions.first?.id {
                    e.apiKey = value
                }
            } else {
                e.apiKey = value
            }
        }
    }

    public func setGatewayURL(_ raw: String?, for agentID: AgentID) {
        let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (cleaned?.isEmpty ?? true) ? nil : cleaned
        mutate(agentID) { $0.gatewayURL = value }
    }

    public func setManualCookie(_ raw: String?, for agentID: AgentID, siteID: String? = nil) {
        let cleaned = raw?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (cleaned?.isEmpty ?? true) ? nil : cleaned
        mutate(agentID) { e in
            let activeSite = siteID ?? (agentID.siteOptions.isEmpty ? nil : (e.selectedSiteID ?? agentID.siteOptions.first?.id))
            if let activeSite {
                var map = e.siteManualCookies ?? [:]
                map[activeSite] = value
                e.siteManualCookies = map.isEmpty ? nil : map
                if activeSite == agentID.siteOptions.first?.id {
                    e.manualCookie = value
                }
            } else {
                e.manualCookie = value
            }
        }
    }

    public func setSelectedSiteID(_ siteID: String?, for agentID: AgentID) {
        let cleaned = siteID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value = (cleaned?.isEmpty ?? true) ? nil : cleaned
        mutate(agentID) { $0.selectedSiteID = value }
    }

    public func clearAll(for agentID: AgentID) {
        lock.lock()
        entries.removeValue(forKey: agentID.rawValue)
        let snapshot = entries
        lock.unlock()
        Self.saveToDisk(snapshot, to: fileURL)
    }

    // MARK: - Persistence (`0700` dir / `0600` file, atomic write)

    private func mutate(_ agentID: AgentID, _ body: (inout Entry) -> Void) {
        lock.lock()
        var current = entries[agentID.rawValue] ?? Entry()
        body(&current)
        if current.isEmpty {
            entries.removeValue(forKey: agentID.rawValue)
        } else {
            entries[agentID.rawValue] = current
        }
        let snapshot = entries
        lock.unlock()
        Self.saveToDisk(snapshot, to: fileURL)
    }

    private static func loadFromDisk(_ url: URL) -> [String: Entry] {
        guard let data = try? Data(contentsOf: url),
              let payload = try? JSONDecoder().decode(DiskPayload.self, from: data) else {
            return [:]
        }
        return payload.entries
    }

    private static func saveToDisk(_ entries: [String: Entry], to url: URL) {
        let fm = FileManager.default
        let dir = url.deletingLastPathComponent()
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: dir.path)

            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(DiskPayload(version: 1, entries: entries))

            let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
            fm.createFile(atPath: tmp.path, contents: data, attributes: [.posixPermissions: 0o600])
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tmp.path)
            _ = try fm.replaceItemAt(url, withItemAt: tmp)
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            // Best-effort persistence; never crash UI on transient I/O errors.
        }
    }
}
