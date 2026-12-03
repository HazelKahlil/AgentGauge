import AppKit
import CommonCrypto
import CryptoKit
import Foundation
import Security
import SQLite3
import WebKit

public struct ImportedCookieRecord: Sendable, Equatable {
    public let domain: String
    public let path: String
    public let name: String
    public let value: String
    public let expiresAt: Date?
    public let isSecure: Bool
    public let isHTTPOnly: Bool
    public let sameSite: String?

    public init(
        domain: String,
        path: String,
        name: String,
        value: String,
        expiresAt: Date?,
        isSecure: Bool,
        isHTTPOnly: Bool,
        sameSite: String? = nil
    ) {
        self.domain = domain
        self.path = path.isEmpty ? "/" : path
        self.name = name
        self.value = value
        self.expiresAt = expiresAt
        self.isSecure = isSecure
        self.isHTTPOnly = isHTTPOnly
        self.sameSite = sameSite
    }

    public func toHTTPCookie() -> HTTPCookie? {
        guard !name.isEmpty, !domain.isEmpty else { return nil }
        var props: [HTTPCookiePropertyKey: Any] = [
            .domain: domain,
            .path: path.isEmpty ? "/" : path,
            .name: name,
            .value: value
        ]
        if let expiresAt {
            props[.expires] = expiresAt
        } else {
            props[.discard] = "TRUE"
        }
        if isSecure {
            props[.secure] = "TRUE"
        }
        if isHTTPOnly {
            props[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
        }
        if let sameSite {
            props[.sameSitePolicy] = HTTPCookieStringPolicy(rawValue: sameSite)
        }
        return HTTPCookie(properties: props)
    }
}

public enum BrowserCookieSyncOutcome: Sendable, Equatable {
    /// Extracted a valid authenticated session from the user's default browser (evaluated inside an ephemeral WebKit store).
    case syncedSession(browserName: String, cookies: [ImportedCookieRecord])
    /// The user's default browser store was readable, and its active profile has no session for this product.
    case noActiveSessionInBrowser(browserName: String)
    /// Default browser is unsupported, unreadable, Keychain access was skipped/denied, or the caller was cancelled.
    case unavailable
}

public enum DefaultBrowserLauncher {
    /// Resolves the system's default HTTPS browser bundle URL without letting vendor Universal Links hijack the URL.
    public static func defaultBrowserApplicationURL(workspace: NSWorkspace = .shared) -> URL? {
        guard let probe = URL(string: "https://default-browser.invalid/") else { return nil }
        return workspace.urlForApplication(toOpen: probe)
    }

    public static func defaultBrowserBundleIdentifier(workspace: NSWorkspace = .shared) -> String? {
        guard let appURL = defaultBrowserApplicationURL(workspace: workspace) else { return nil }
        return Bundle(url: appURL)?.bundleIdentifier
    }

    public static func openInDefaultBrowser(_ url: URL, workspace: NSWorkspace = .shared) async throws {
        guard url.scheme?.lowercased() == "https" else {
            throw CocoaError(.fileReadUnsupportedScheme, userInfo: [
                NSLocalizedDescriptionKey: "仅支持通过 HTTPS 打开官方登录页面。"
            ])
        }
        guard let browserURL = defaultBrowserApplicationURL(workspace: workspace) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [
                NSLocalizedDescriptionKey: "系统未找到可打开 HTTPS 网页的默认浏览器。"
            ])
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        _ = try await workspace.open([url], withApplicationAt: browserURL, configuration: config)
    }
}

/// Synchronizes strictly host-scoped, unpartitioned session cookies from the user's active profile in
/// their system default HTTPS browser into `WKWebsiteDataStore`.
public final class BrowserCookieImporter: @unchecked Sendable {
    public static let shared = BrowserCookieImporter()

    public enum BrowserSource: Sendable, Equatable {
        case chromium(name: String, bundleIDs: [String], userDataRelativePath: String, keychainService: String)
        case firefox(name: String, bundleIDs: [String], appSupportRelativePath: String)
        case safari(name: String, bundleIDs: [String], binaryCookieRelativePaths: [String])

        var displayName: String {
            switch self {
            case .chromium(let name, _, _, _), .firefox(let name, _, _), .safari(let name, _, _):
                return name
            }
        }

        var bundleIDs: [String] {
            switch self {
            case .chromium(_, let ids, _, _), .firefox(_, let ids, _), .safari(_, let ids, _):
                return ids
            }
        }
    }

    private static func storageService(_ brand: String) -> String {
        brand + " Safe Storage"
    }

    public static let standardSources: [BrowserSource] = [
        .chromium(
            name: "Google Chrome",
            bundleIDs: ["com.google.Chrome"],
            userDataRelativePath: "Library/Application Support/Google/Chrome",
            keychainService: storageService("Chrome")
        ),
        .chromium(
            name: "Google Chrome Beta",
            bundleIDs: ["com.google.Chrome.beta"],
            userDataRelativePath: "Library/Application Support/Google/Chrome Beta",
            keychainService: storageService("Chrome")
        ),
        .chromium(
            name: "Google Chrome Dev",
            bundleIDs: ["com.google.Chrome.dev"],
            userDataRelativePath: "Library/Application Support/Google/Chrome Dev",
            keychainService: storageService("Chrome")
        ),
        .chromium(
            name: "Google Chrome Canary",
            bundleIDs: ["com.google.Chrome.canary"],
            userDataRelativePath: "Library/Application Support/Google/Chrome Canary",
            keychainService: storageService("Chrome")
        ),
        .chromium(
            name: "Arc",
            bundleIDs: ["company.thebrowser.Browser"],
            userDataRelativePath: "Library/Application Support/Arc/User Data",
            keychainService: "Arc Safe Storage"
        ),
        .chromium(
            name: "Microsoft Edge",
            bundleIDs: ["com.microsoft.edgemac"],
            userDataRelativePath: "Library/Application Support/Microsoft Edge",
            keychainService: "Microsoft Edge Safe Storage"
        ),
        .chromium(
            name: "Brave",
            bundleIDs: ["com.brave.Browser"],
            userDataRelativePath: "Library/Application Support/BraveSoftware/Brave-Browser",
            keychainService: "Brave Safe Storage"
        ),
        .chromium(
            name: "Brave Beta",
            bundleIDs: ["com.brave.Browser.beta"],
            userDataRelativePath: "Library/Application Support/BraveSoftware/Brave-Browser-Beta",
            keychainService: "Brave Safe Storage"
        ),
        .chromium(
            name: "Brave Nightly",
            bundleIDs: ["com.brave.Browser.nightly"],
            userDataRelativePath: "Library/Application Support/BraveSoftware/Brave-Browser-Nightly",
            keychainService: "Brave Safe Storage"
        ),
        .chromium(
            name: "Dia",
            bundleIDs: ["company.thebrowser.dia"],
            userDataRelativePath: "Library/Application Support/Dia/User Data",
            keychainService: "Dia Safe Storage"
        ),
        .chromium(
            name: "Vivaldi",
            bundleIDs: ["com.vivaldi.Vivaldi"],
            userDataRelativePath: "Library/Application Support/Vivaldi",
            keychainService: "Vivaldi Safe Storage"
        ),
        .chromium(
            name: "Chromium",
            bundleIDs: ["org.chromium.Chromium"],
            userDataRelativePath: "Library/Application Support/Chromium",
            keychainService: "Chromium Safe Storage"
        ),
        .firefox(
            name: "Firefox",
            bundleIDs: ["org.mozilla.firefox"],
            appSupportRelativePath: "Library/Application Support/Firefox"
        ),
        .firefox(
            name: "Zen",
            bundleIDs: ["app.zen-browser.zen"],
            appSupportRelativePath: "Library/Application Support/zen"
        ),
        .safari(
            name: "Safari",
            bundleIDs: ["com.apple.Safari"],
            binaryCookieRelativePaths: [
                "Library/Containers/com.apple.Safari/Data/Library/Cookies/Cookies.binarycookies",
                "Library/Cookies/Cookies.binarycookies"
            ]
        ),
        .safari(
            name: "Safari Technology Preview",
            bundleIDs: ["com.apple.SafariTechnologyPreview"],
            binaryCookieRelativePaths: [
                "Library/Containers/com.apple.SafariTechnologyPreview/Data/Library/Cookies/Cookies.binarycookies"
            ]
        )
    ]

    private let keyLock = NSLock()
    private var cachedDerivedKeys: [String: Data] = [:]
    private var deniedAtByService: [String: Date] = [:]
    private let keychainQueue = DispatchQueue(label: "com.kahlil.AgentGauge.browserKeychain", qos: .userInitiated)

    public init() {}

    // MARK: - Pure Ephemeral Session Extraction (Zero Mutations to Persistent `WKWebsiteDataStore.default()`)

    public func syncCookiesToWebKit(
        for agentID: AgentID,
        allowInteractiveKeychain: Bool,
        forcePromptAfterDenial: Bool = false,
        shouldCommit: (@MainActor @Sendable () -> Bool)? = nil
    ) async -> BrowserCookieSyncOutcome {
        guard let targetURL = agentID.webLoginURL else { return .unavailable }
        let requestHosts = agentID.allowedCookieRequestHosts
        let suffixes = agentID.cookieDomainSuffixes
        guard !requestHosts.isEmpty, !suffixes.isEmpty else { return .unavailable }

        let defaultBundleID = await MainActor.run {
            DefaultBrowserLauncher.defaultBrowserBundleIdentifier()
        }
        guard let defaultBundleID, !defaultBundleID.isEmpty else {
            return .unavailable
        }

        let extraction = await Task.detached(priority: .userInitiated) {
            self.extractDefaultBrowserSession(
                targetURL: targetURL,
                requestHosts: requestHosts,
                domainSuffixes: suffixes,
                defaultBrowserBundleID: defaultBundleID,
                allowInteractiveKeychain: allowInteractiveKeychain,
                forcePromptAfterDenial: forcePromptAfterDenial
            )
        }.value

        guard !Task.isCancelled else { return .unavailable }
        let mayProceed = await MainActor.run { shouldCommit?() ?? true }
        guard mayProceed else { return .unavailable }

        switch extraction {
        case .foundSession(let browserName, let records):
            return .syncedSession(browserName: browserName, cookies: records)
        case .readableButLoggedOut(let browserName):
            return .noActiveSessionInBrowser(browserName: browserName)
        case .unavailable:
            return .unavailable
        }
    }

    /// Direct RFC 6265 Cookie header extraction for HTTP-API cookie providers (bypasses WKWebView completely).
    public func extractCookieHeader(
        for url: URL,
        domainSuffixes: [String],
        requestHosts: [String]? = nil,
        filterNames: [String]? = nil,
        allowInteractiveKeychain: Bool = false,
        forcePromptAfterDenial: Bool = false
    ) async -> (header: String, cookies: [ImportedCookieRecord], browserName: String?)? {
        guard let host = url.host?.lowercased(), !host.isEmpty, !domainSuffixes.isEmpty else { return nil }
        let hosts = requestHosts?.isEmpty == false ? requestHosts! : [host]
        let defaultBundleID = await MainActor.run {
            DefaultBrowserLauncher.defaultBrowserBundleIdentifier()
        }
        guard let defaultBundleID, !defaultBundleID.isEmpty else { return nil }

        let extraction = await Task.detached(priority: .userInitiated) {
            self.extractDefaultBrowserSession(
                targetURL: url,
                requestHosts: hosts,
                domainSuffixes: domainSuffixes,
                defaultBrowserBundleID: defaultBundleID,
                allowInteractiveKeychain: allowInteractiveKeychain,
                forcePromptAfterDenial: forcePromptAfterDenial
            )
        }.value

        guard case .foundSession(let browserName, let records) = extraction else { return nil }
        let filtered = Self.filterCookiesForRequest(records, url: url, filterNames: filterNames)
        guard !filtered.isEmpty else { return nil }
        let header = Self.formatCookieHeader(filtered)
        guard !header.isEmpty else { return nil }
        return (header, filtered, browserName)
    }

    private static let analyticsCookiePrefixes: [String] = [
        "_ga", "_gid", "_gat", "_fbp", "_fbc", "_gcl_", "_hj", "_clck", "_clsk",
        "ajs_", "intercom-", "ph_", "mp_", "amplitude_", "hubspotutk", "__hstc", "__hssc"
    ]

    public static func filterCookiesForRequest(
        _ records: [ImportedCookieRecord],
        url: URL,
        filterNames: [String]? = nil
    ) -> [ImportedCookieRecord] {
        let reqPath = url.path.isEmpty ? "/" : url.path
        let isHTTPS = url.scheme?.lowercased() == "https"
        let wanted = filterNames.map { Set($0) }
        var byName: [String: ImportedCookieRecord] = [:]

        for rec in records {
            if rec.isSecure && !isHTTPS { continue }
            if !cookiePathMatches(cookiePath: rec.path, requestPath: reqPath) { continue }
            if let wanted {
                guard wanted.contains(rec.name) else { continue }
            } else {
                let lowerName = rec.name.lowercased()
                if analyticsCookiePrefixes.contains(where: { lowerName.hasPrefix($0) }) { continue }
            }
            // Prefer longer path match (RFC 6265 §5.4)
            if let existing = byName[rec.name], existing.path.count > rec.path.count {
                continue
            }
            byName[rec.name] = rec
        }
        return byName.values.sorted {
            if $0.path.count != $1.path.count { return $0.path.count > $1.path.count }
            return $0.name < $1.name
        }
    }

    public static func formatCookieHeader(_ records: [ImportedCookieRecord]) -> String {
        records.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    private static func cookiePathMatches(cookiePath: String, requestPath: String) -> Bool {
        let cp = cookiePath.isEmpty ? "/" : cookiePath
        if requestPath == cp { return true }
        if requestPath.hasPrefix(cp) {
            if cp.hasSuffix("/") { return true }
            let nextIdx = requestPath.index(requestPath.startIndex, offsetBy: cp.count)
            return nextIdx < requestPath.endIndex && requestPath[nextIdx] == "/"
        }
        return false
    }

    // MARK: - Strict Single-Default-Browser & Single-Active-Profile Extraction

    public enum ExtractionResult: Sendable, Equatable {
        case foundSession(browserName: String, cookies: [ImportedCookieRecord])
        case readableButLoggedOut(browserName: String)
        case unavailable
    }

    public func extractDefaultBrowserSession(
        targetURL: URL,
        requestHosts: [String],
        domainSuffixes: [String],
        defaultBrowserBundleID: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        sources: [BrowserSource] = BrowserCookieImporter.standardSources,
        allowInteractiveKeychain: Bool,
        forcePromptAfterDenial: Bool = false,
        keyProvider: ((String, Bool, Bool) -> Data?)? = nil,
        now: Date = Date()
    ) -> ExtractionResult {
        let normalizedBundleID = defaultBrowserBundleID.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedBundleID.isEmpty,
              let source = sources.first(where: { src in
                  src.bundleIDs.contains { $0.lowercased() == normalizedBundleID }
              }) else {
            return .unavailable
        }

        let resolveKey = keyProvider ?? { [weak self] service, interactive, force in
            self?.derivedChromiumKey(
                forKeychainService: service,
                allowInteractive: interactive,
                forceAfterDenial: force
            )
        }

        switch source {
        case .chromium(let name, _, let userDataRel, let keychainService):
            guard let dbURL = Self.activeChromiumCookieDatabase(
                homeDirectory: homeDirectory,
                userDataRelativePath: userDataRel
            ) else {
                return .unavailable
            }
            guard let derivedKey = resolveKey(keychainService, allowInteractiveKeychain, forcePromptAfterDenial) else {
                return .unavailable
            }
            guard let records = Self.readChromiumCookies(
                fromDatabaseAt: dbURL,
                requestHosts: requestHosts,
                domainSuffixes: domainSuffixes,
                derivedKey: derivedKey,
                now: now
            ) else {
                return .unavailable
            }
            let httpCookies = records.compactMap { $0.toHTTPCookie() }
            if WebUsageFetcher.sessionStamp(cookies: httpCookies, url: targetURL, now: now) != nil {
                return .foundSession(browserName: name, cookies: records)
            }
            return .readableButLoggedOut(browserName: name)

        case .firefox(let name, _, let appSupportRel):
            guard let dbURL = Self.activeFirefoxCookieDatabase(
                homeDirectory: homeDirectory,
                appSupportRelativePath: appSupportRel
            ) else {
                return .unavailable
            }
            guard let records = Self.readFirefoxCookies(
                fromDatabaseAt: dbURL,
                requestHosts: requestHosts,
                domainSuffixes: domainSuffixes,
                now: now
            ) else {
                return .unavailable
            }
            let httpCookies = records.compactMap { $0.toHTTPCookie() }
            if WebUsageFetcher.sessionStamp(cookies: httpCookies, url: targetURL, now: now) != nil {
                return .foundSession(browserName: name, cookies: records)
            }
            return .readableButLoggedOut(browserName: name)

        case .safari(let name, _, let relFiles):
            for rel in relFiles {
                let fileURL = homeDirectory.appendingPathComponent(rel)
                guard let data = try? Data(contentsOf: fileURL),
                      let records = Self.parseSafariBinaryCookies(
                          data: data,
                          requestHosts: requestHosts,
                          domainSuffixes: domainSuffixes,
                          now: now
                      ) else { continue }
                let httpCookies = records.compactMap { $0.toHTTPCookie() }
                if WebUsageFetcher.sessionStamp(cookies: httpCookies, url: targetURL, now: now) != nil {
                    return .foundSession(browserName: name, cookies: records)
                }
                return .readableButLoggedOut(browserName: name)
            }
            return .unavailable
        }
    }

    // MARK: - Single Active Profile Discovery (Chromium `Local State` & Firefox `profiles.ini`)

    public static func activeChromiumCookieDatabase(
        homeDirectory: URL,
        userDataRelativePath: String
    ) -> URL? {
        let fm = FileManager.default
        let userDataDir = homeDirectory.appendingPathComponent(userDataRelativePath, isDirectory: true)
        let localStateURL = userDataDir.appendingPathComponent("Local State")
        let profileName: String

        if fm.fileExists(atPath: localStateURL.path) {
            guard let stateData = try? Data(contentsOf: localStateURL),
                  let root = try? JSONSerialization.jsonObject(with: stateData) as? [String: Any],
                  let prof = root["profile"] as? [String: Any] else {
                return nil
            }
            let rawLast = (prof["last_used"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Default"
            guard !rawLast.isEmpty, !rawLast.contains("/"), !rawLast.contains("..") else {
                return nil
            }
            profileName = rawLast
        } else {
            let entries = (try? fm.contentsOfDirectory(at: userDataDir, includingPropertiesForKeys: [.isDirectoryKey], options: [])) ?? []
            let cookieBearingDirs = entries.filter { dir in
                fm.fileExists(atPath: dir.appendingPathComponent("Cookies").path)
                    || fm.fileExists(atPath: dir.appendingPathComponent("Network/Cookies").path)
            }.map(\.lastPathComponent)
            guard cookieBearingDirs == ["Default"] else {
                return nil
            }
            profileName = "Default"
        }

        let profileDir = userDataDir.appendingPathComponent(profileName, isDirectory: true)
        for candidate in [
            profileDir.appendingPathComponent("Cookies"),
            profileDir.appendingPathComponent("Network/Cookies")
        ] where fm.isReadableFile(atPath: candidate.path) {
            return candidate
        }
        return nil
    }

    public static func activeFirefoxCookieDatabase(
        homeDirectory: URL,
        appSupportRelativePath: String
    ) -> URL? {
        let fm = FileManager.default
        let baseDir = homeDirectory.appendingPathComponent(appSupportRelativePath, isDirectory: true)
        let iniURL = baseDir.appendingPathComponent("profiles.ini")

        if fm.fileExists(atPath: iniURL.path) {
            guard let iniText = try? String(contentsOf: iniURL, encoding: .utf8) else {
                return nil
            }
            var installSectionDefaults: [String?] = []
            var profileSections: [(path: String, isRelative: Bool, isDefault: Bool)] = []
            var currentSection = ""
            var curInstallDefault: String? = nil
            var curPath: String? = nil
            var curRelative = true
            var curDefault = false

            func flushSection() {
                let lowerSec = currentSection.lowercased()
                if lowerSec.hasPrefix("install") {
                    installSectionDefaults.append(curInstallDefault)
                } else if lowerSec.hasPrefix("profile"), let p = curPath, !p.isEmpty {
                    profileSections.append((p, curRelative, curDefault))
                }
                curInstallDefault = nil
                curPath = nil
                curRelative = true
                curDefault = false
            }

            for rawLine in iniText.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
                let line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty || line.hasPrefix(";") || line.hasPrefix("#") { continue }
                if line.hasPrefix("["), line.hasSuffix("]") {
                    flushSection()
                    currentSection = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
                    continue
                }
                guard let eq = line.firstIndex(of: "=") else { continue }
                let k = String(line[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
                let v = String(line[line.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                if currentSection.lowercased().hasPrefix("install") {
                    if k == "default" {
                        curInstallDefault = v
                    }
                } else if currentSection.lowercased().hasPrefix("profile") {
                    switch k {
                    case "path": curPath = v
                    case "isrelative": curRelative = (v != "0")
                    case "default": curDefault = (v == "1")
                    default: break
                    }
                }
            }
            flushSection()

            func resolveDB(path: String, isRelative: Bool) -> URL? {
                guard !path.contains("..") else { return nil }
                let effectiveRelative = isRelative && !path.hasPrefix("/")
                let dir = effectiveRelative ? baseDir.appendingPathComponent(path, isDirectory: true) : URL(fileURLWithPath: path, isDirectory: true)
                let db = dir.appendingPathComponent("cookies.sqlite")
                return fm.isReadableFile(atPath: db.path) ? db : nil
            }

            if !installSectionDefaults.isEmpty {
                guard !installSectionDefaults.contains(where: { ($0 ?? "").isEmpty }) else {
                    return nil
                }
                let uniquePaths = Set(installSectionDefaults.compactMap { $0 })
                guard uniquePaths.count == 1, let onlyPath = uniquePaths.first else {
                    return nil
                }
                let matchedSection = profileSections.first { $0.path == onlyPath }
                return resolveDB(path: onlyPath, isRelative: matchedSection?.isRelative ?? !onlyPath.hasPrefix("/"))
            }

            let explicitDefaults = profileSections.filter(\.isDefault)
            guard explicitDefaults.count == 1, let onlyDef = explicitDefaults.first else {
                return nil
            }
            return resolveDB(path: onlyDef.path, isRelative: onlyDef.isRelative)
        }

        // Only when `profiles.ini` is absent AND there is a single unambiguous `.default-release` profile directory
        let profilesDir = baseDir.appendingPathComponent("Profiles", isDirectory: true)
        guard let rawEntries = try? fm.contentsOfDirectory(at: profilesDir, includingPropertiesForKeys: nil, options: []) else {
            return nil
        }
        let entries = rawEntries.filter { $0.lastPathComponent != ".DS_Store" }
        guard entries.count == 1,
              let single = entries.first,
              single.lastPathComponent.hasSuffix(".default-release") else {
            return nil
        }
        let db = single.appendingPathComponent("cookies.sqlite")
        return fm.isReadableFile(atPath: db.path) ? db : nil
    }

    // MARK: - Consistent Read-Only SQLite Readers (Zero Full-DB Copy to `/tmp`!)

    public static func readChromiumCookies(
        fromDatabaseAt sourceDBURL: URL,
        requestHosts: [String],
        domainSuffixes: [String],
        derivedKey: Data,
        now: Date = Date()
    ) -> [ImportedCookieRecord]? {
        let hostKeys = exactAllowedHostKeys(forRequestHosts: requestHosts, domainSuffixes: domainSuffixes)
        guard !hostKeys.isEmpty, FileManager.default.isReadableFile(atPath: sourceDBURL.path) else {
            return nil
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(sourceDBURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 600)

        // Consistent ACID read snapshot across `meta`, `table_info`, and `cookies` (replays live WAL without copying DB!)
        guard sqlite3_exec(db, "BEGIN DEFERRED TRANSACTION;", nil, nil, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_exec(db, "ROLLBACK;", nil, nil, nil) }

        guard let metaVersion = queryMetaVersion(db: db),
              let columns = queryTableColumns(db: db, table: "cookies") else {
            return nil
        }

        let partitionClause = columns.contains("top_frame_site_key")
            ? " AND (top_frame_site_key = '' OR top_frame_site_key IS NULL)"
            : ""
        let placeholders = Array(repeating: "?", count: hostKeys.count).joined(separator: ", ")
        let sql = """
        SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, has_expires, samesite
        FROM cookies
        WHERE LOWER(host_key) IN (\(placeholders))\(partitionClause)
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, hostKey) in hostKeys.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), hostKey, -1, SQLITE_TRANSIENT)
        }

        var records: [ImportedCookieRecord] = []
        var stepRC = sqlite3_step(stmt)
        while stepRC == SQLITE_ROW {
            guard let hostPtr = sqlite3_column_text(stmt, 0),
                  let namePtr = sqlite3_column_text(stmt, 1) else {
                return nil
            }
            let hostKey = String(cString: hostPtr)
            let name = String(cString: namePtr)
            if !name.isEmpty, canSendCookie(cookieDomain: hostKey, toAnyRequestHost: requestHosts, domainSuffixes: domainSuffixes) {
                let plainValue = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                let blobBytes = sqlite3_column_blob(stmt, 3)
                let blobLen = Int(sqlite3_column_bytes(stmt, 3))
                let encryptedData = (blobBytes != nil && blobLen > 0)
                    ? Data(bytes: blobBytes!, count: blobLen)
                    : Data()

                // Fail closed if any matching cookie row fails decryption or v24 host-digest verification!
                guard let resolvedValue = decryptChromiumCookieValue(
                    encryptedValue: encryptedData,
                    plainValue: plainValue,
                    hostKey: hostKey,
                    derivedKey: derivedKey,
                    dbMetaVersion: metaVersion
                ) else {
                    return nil
                }

                let path = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? "/"
                let expiresUTC = sqlite3_column_int64(stmt, 5)
                let isSecure = sqlite3_column_int(stmt, 6) != 0
                let isHTTPOnly = sqlite3_column_int(stmt, 7) != 0
                let hasExpires = sqlite3_column_int(stmt, 8) != 0
                let sameSiteRaw = sqlite3_column_int(stmt, 9)

                var validExpiry: Date? = nil
                var isExpired = false
                if hasExpires && expiresUTC > 0 {
                    let unixSeconds = (Double(expiresUTC) / 1_000_000.0) - 11_644_473_600.0
                    let date = Date(timeIntervalSince1970: unixSeconds)
                    if date <= now {
                        isExpired = true
                    } else {
                        validExpiry = date
                    }
                }

                if !isExpired {
                    let sameSite: String? = switch sameSiteRaw {
                    case 1: "Lax"
                    case 2: "Strict"
                    default: nil
                    }
                    records.append(ImportedCookieRecord(
                        domain: hostKey,
                        path: path,
                        name: name,
                        value: resolvedValue,
                        expiresAt: validExpiry,
                        isSecure: isSecure,
                        isHTTPOnly: isHTTPOnly,
                        sameSite: sameSite
                    ))
                }
            }
            stepRC = sqlite3_step(stmt)
        }

        // Must terminate cleanly with SQLITE_DONE (never mistake SQLITE_BUSY / SQLITE_CORRUPT for logout!)
        guard stepRC == SQLITE_DONE else {
            return nil
        }
        return records
    }

    public static func readFirefoxCookies(
        fromDatabaseAt sourceDBURL: URL,
        requestHosts: [String],
        domainSuffixes: [String],
        now: Date = Date()
    ) -> [ImportedCookieRecord]? {
        let hostKeys = exactAllowedHostKeys(forRequestHosts: requestHosts, domainSuffixes: domainSuffixes)
        guard !hostKeys.isEmpty, FileManager.default.isReadableFile(atPath: sourceDBURL.path) else {
            return nil
        }

        var db: OpaquePointer?
        guard sqlite3_open_v2(sourceDBURL.path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let db else {
            if let db { sqlite3_close(db) }
            return nil
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 600)

        guard sqlite3_exec(db, "BEGIN DEFERRED TRANSACTION;", nil, nil, nil) == SQLITE_OK else {
            return nil
        }
        defer { sqlite3_exec(db, "ROLLBACK;", nil, nil, nil) }

        guard let columns = queryTableColumns(db: db, table: "moz_cookies") else {
            return nil
        }
        let originAttrClause = columns.contains("originattributes")
            ? " AND (originAttributes = '' OR originAttributes IS NULL)"
            : ""
        let placeholders = Array(repeating: "?", count: hostKeys.count).joined(separator: ", ")
        let sql = """
        SELECT host, name, value, path, expiry, isSecure, isHttpOnly, sameSite
        FROM moz_cookies
        WHERE LOWER(host) IN (\(placeholders))\(originAttrClause)
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }

        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (idx, hostKey) in hostKeys.enumerated() {
            sqlite3_bind_text(stmt, Int32(idx + 1), hostKey, -1, SQLITE_TRANSIENT)
        }

        var records: [ImportedCookieRecord] = []
        var stepRC = sqlite3_step(stmt)
        while stepRC == SQLITE_ROW {
            guard let hostPtr = sqlite3_column_text(stmt, 0),
                  let namePtr = sqlite3_column_text(stmt, 1),
                  let valPtr = sqlite3_column_text(stmt, 2) else {
                return nil
            }
            let host = String(cString: hostPtr)
            let name = String(cString: namePtr)
            let value = String(cString: valPtr)
            if !name.isEmpty, canSendCookie(cookieDomain: host, toAnyRequestHost: requestHosts, domainSuffixes: domainSuffixes) {
                let path = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? "/"
                let rawExpiry = sqlite3_column_int64(stmt, 4)
                let isSecure = sqlite3_column_int(stmt, 5) != 0
                let isHTTPOnly = sqlite3_column_int(stmt, 6) != 0
                let sameSiteRaw = sqlite3_column_int(stmt, 7)

                var validExpiry: Date? = nil
                var isExpired = false
                if rawExpiry > 0 {
                    let sec = rawExpiry > 100_000_000_000 ? (Double(rawExpiry) / 1000.0) : Double(rawExpiry)
                    let date = Date(timeIntervalSince1970: sec)
                    if date <= now {
                        isExpired = true
                    } else {
                        validExpiry = date
                    }
                }

                if !isExpired {
                    let sameSite: String? = switch sameSiteRaw {
                    case 1: "Lax"
                    case 2: "Strict"
                    default: nil
                    }
                    records.append(ImportedCookieRecord(
                        domain: host,
                        path: path,
                        name: name,
                        value: value,
                        expiresAt: validExpiry,
                        isSecure: isSecure,
                        isHTTPOnly: isHTTPOnly,
                        sameSite: sameSite
                    ))
                }
            }
            stepRC = sqlite3_step(stmt)
        }

        guard stepRC == SQLITE_DONE else {
            return nil
        }
        return records
    }

    private static func queryMetaVersion(db: OpaquePointer) -> Int? {
        var stmt: OpaquePointer?
        let sql = "SELECT value FROM meta WHERE key = 'version' LIMIT 1"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else { return nil }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW,
              let txt = sqlite3_column_text(stmt, 0) else {
            return nil
        }
        let raw = String(cString: txt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard let v = Int(raw), v >= 1 else { return nil }
        return v
    }

    private static func queryTableColumns(db: OpaquePointer, table: String) -> Set<String>? {
        guard table == "cookies" || table == "moz_cookies" else { return nil }
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table));", -1, &stmt, nil) == SQLITE_OK, let stmt else {
            return nil
        }
        defer { sqlite3_finalize(stmt) }
        var cols = Set<String>()
        var rc = sqlite3_step(stmt)
        while rc == SQLITE_ROW {
            if let cPtr = sqlite3_column_text(stmt, 1) {
                cols.insert(String(cString: cPtr).lowercased())
            }
            rc = sqlite3_step(stmt)
        }
        guard rc == SQLITE_DONE, !cols.isEmpty else { return nil }
        return cols
    }

    // MARK: - Chromium `os_crypt_mac` Key Derivation & Strict `v10` / `v24` Decryption

    public static func deriveChromiumKey(safeStoragePassword: String) -> Data? {
        let salt = Array("saltysalt".utf8)
        let passwordLen = safeStoragePassword.utf8.count
        var derived = [UInt8](repeating: 0, count: kCCKeySizeAES128)
        let status = safeStoragePassword.withCString { cStr in
            CCKeyDerivationPBKDF(
                CCPBKDFAlgorithm(kCCPBKDF2),
                cStr,
                passwordLen,
                salt,
                salt.count,
                CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1),
                1003,
                &derived,
                kCCKeySizeAES128
            )
        }
        guard status == kCCSuccess else { return nil }
        return Data(derived)
    }

    public static func decryptChromiumCookieValue(
        encryptedValue: Data,
        plainValue: String,
        hostKey: String,
        derivedKey: Data,
        dbMetaVersion: Int
    ) -> String? {
        if !plainValue.isEmpty && !encryptedValue.isEmpty {
            return nil
        }
        if !plainValue.isEmpty {
            return plainValue
        }
        if encryptedValue.isEmpty {
            return ""
        }
        guard derivedKey.count == kCCKeySizeAES128,
              encryptedValue.count > 3,
              encryptedValue.prefix(3) == Data([0x76, 0x31, 0x30]) else { // "v10"
            return nil
        }

        let ciphertext = Data(encryptedValue.dropFirst(3))
        guard !ciphertext.isEmpty, ciphertext.count % kCCBlockSizeAES128 == 0 else {
            return nil
        }

        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128) // 16 ASCII spaces
        var outBuffer = [UInt8](repeating: 0, count: ciphertext.count + kCCBlockSizeAES128)
        var decryptedCount: size_t = 0

        let cryptStatus = derivedKey.withUnsafeBytes { keyPtr in
            ciphertext.withUnsafeBytes { cipherPtr in
                CCCrypt(
                    CCOperation(kCCDecrypt),
                    CCAlgorithm(kCCAlgorithmAES128),
                    CCOptions(kCCOptionPKCS7Padding),
                    keyPtr.baseAddress,
                    kCCKeySizeAES128,
                    iv,
                    cipherPtr.baseAddress,
                    ciphertext.count,
                    &outBuffer,
                    outBuffer.count,
                    &decryptedCount
                )
            }
        }
        guard cryptStatus == kCCSuccess else { return nil }
        let decrypted = Data(outBuffer.prefix(decryptedCount))

        // Match Chromium `sqlite_persistent_cookie_store.cc` contract strictly:
        // On schema version >= 24 (Chrome 130+), the first 32 bytes MUST equal `SHA256(host_key)`.
        if dbMetaVersion >= 24 {
            let expectedDigest = Data(SHA256.hash(data: Data(hostKey.utf8)))
            guard decrypted.count >= 32, decrypted.starts(with: expectedDigest) else {
                return nil
            }
            return String(data: decrypted.dropFirst(32), encoding: .utf8)
        }

        return String(data: decrypted, encoding: .utf8)
    }

    // MARK: - Safari `Cookies.binarycookies` Parser (Checks Domain Before Decoding Value!)

    public static func parseSafariBinaryCookies(
        data: Data,
        requestHosts: [String],
        domainSuffixes: [String],
        now: Date = Date()
    ) -> [ImportedCookieRecord]? {
        guard !requestHosts.isEmpty, !domainSuffixes.isEmpty else { return [] }
        guard data.count >= 8, data.prefix(4) == Data([0x63, 0x6f, 0x6f, 0x6b]) else { // "cook"
            return nil
        }

        func readUInt32BE(at offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= data.count else { return nil }
            return data.subdata(in: offset..<(offset + 4)).withUnsafeBytes {
                UInt32(bigEndian: $0.loadUnaligned(as: UInt32.self))
            }
        }

        func readUInt32LE(in slice: Data, at offset: Int) -> UInt32? {
            guard offset >= 0, offset + 4 <= slice.count else { return nil }
            return slice.subdata(in: offset..<(offset + 4)).withUnsafeBytes {
                UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self))
            }
        }

        func readDoubleLE(in slice: Data, at offset: Int) -> Double? {
            guard offset >= 0, offset + 8 <= slice.count else { return nil }
            let bits = slice.subdata(in: offset..<(offset + 8)).withUnsafeBytes {
                UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self))
            }
            return Double(bitPattern: bits)
        }

        func readCString(in slice: Data, at offset: Int) -> String? {
            guard offset >= 0, offset < slice.count else { return nil }
            let sub = slice[slice.startIndex.advanced(by: offset)...]
            let endIdx = sub.firstIndex(of: 0) ?? sub.endIndex
            return String(data: Data(sub[..<endIdx]), encoding: .utf8)
        }

        guard let numPages = readUInt32BE(at: 4), numPages <= 65_536 else { return nil }
        var cursor = 8
        var pageSizes: [Int] = []
        pageSizes.reserveCapacity(Int(numPages))
        for _ in 0..<numPages {
            guard let sz = readUInt32BE(at: cursor) else { return nil }
            pageSizes.append(Int(sz))
            cursor += 4
        }

        var records: [ImportedCookieRecord] = []
        for sz in pageSizes {
            guard sz >= 8, cursor + sz <= data.count else { return nil }
            let page = data.subdata(in: cursor..<(cursor + sz))
            cursor += sz

            guard let numCookies = readUInt32LE(in: page, at: 4), numCookies <= 65_536 else { return nil }
            for i in 0..<Int(numCookies) {
                guard let cookieOffset = readUInt32LE(in: page, at: 8 + i * 4) else { return nil }
                let cOff = Int(cookieOffset)
                guard let cSize = readUInt32LE(in: page, at: cOff),
                      cSize >= 48,
                      cOff + Int(cSize) <= page.count else { return nil }
                let rec = page.subdata(in: cOff..<(cOff + Int(cSize)))
                guard let flags = readUInt32LE(in: rec, at: 8),
                      let urlOff = readUInt32LE(in: rec, at: 16),
                      let domain = readCString(in: rec, at: Int(urlOff)) else { continue }

                // Strictly filter domain BEFORE decoding unrelated sites' names, paths, or cookie values!
                guard canSendCookie(cookieDomain: domain, toAnyRequestHost: requestHosts, domainSuffixes: domainSuffixes) else {
                    continue
                }

                guard let expRefSec = readDoubleLE(in: rec, at: 40) else { continue }
                let expDate = Date(timeIntervalSinceReferenceDate: expRefSec)
                guard expDate > now else { continue }

                guard let nameOff = readUInt32LE(in: rec, at: 20),
                      let pathOff = readUInt32LE(in: rec, at: 24),
                      let valOff = readUInt32LE(in: rec, at: 28),
                      let name = readCString(in: rec, at: Int(nameOff)),
                      !name.isEmpty,
                      let path = readCString(in: rec, at: Int(pathOff)),
                      let value = readCString(in: rec, at: Int(valOff)) else { continue }

                records.append(ImportedCookieRecord(
                    domain: domain,
                    path: path,
                    name: name,
                    value: value,
                    expiresAt: expDate,
                    isSecure: (flags & 0x1) != 0,
                    isHTTPOnly: (flags & 0x4) != 0
                ))
            }
        }
        return records
    }

    // MARK: - Keychain Reader (`kSecUseAuthenticationUISkip` Only for Passive Mode; Direct Prompt When Authorized by User Click)

    private func derivedChromiumKey(
        forKeychainService service: String,
        allowInteractive: Bool,
        forceAfterDenial: Bool
    ) -> Data? {
        keyLock.lock()
        if let cached = cachedDerivedKeys[service] {
            keyLock.unlock()
            return cached
        }
        if !forceAfterDenial, let deniedAt = deniedAtByService[service], Date().timeIntervalSince(deniedAt) < 45.0 {
            keyLock.unlock()
            return nil
        }
        keyLock.unlock()

        if !allowInteractive {
            // Passive background mode: `kSecUseAuthenticationUISkip` guarantees zero modal UI.
            // Note: Apple Security returns `errSecItemNotFound` when skipping an ACL-gated item, so never cache denial here!
            if let password = Self.queryKeychainPassword(service: service, allowUI: false),
               let key = Self.deriveChromiumKey(safeStoragePassword: password) {
                keyLock.lock()
                cachedDerivedKeys[service] = key
                deniedAtByService.removeValue(forKey: service)
                keyLock.unlock()
                return key
            }
            return nil
        }

        // Interactive user-initiated mode (`登录同步` / `重新检测额度`): query with UI allowed on serial queue.
        // If AgentGauge is already in the item's ACL ("Always Allow"), macOS returns immediately with zero dialog!
        return keychainQueue.sync {
            keyLock.lock()
            if let cached = cachedDerivedKeys[service] {
                keyLock.unlock()
                return cached
            }
            keyLock.unlock()

            if let password = Self.queryKeychainPassword(service: service, allowUI: true),
               let key = Self.deriveChromiumKey(safeStoragePassword: password) {
                keyLock.lock()
                cachedDerivedKeys[service] = key
                deniedAtByService.removeValue(forKey: service)
                keyLock.unlock()
                return key
            }

            keyLock.lock()
            deniedAtByService[service] = Date()
            keyLock.unlock()
            return nil
        }
    }

    private static func queryKeychainPassword(service: String, allowUI: Bool) -> String? {
        var query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: service,
            kSecMatchLimit: kSecMatchLimitOne,
            kSecReturnData: true
        ]
        if !allowUI {
            query[kSecUseAuthenticationUI] = kSecUseAuthenticationUISkip
        }

        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess,
              let data = item as? Data,
              let raw = String(data: data, encoding: .utf8) else {
            return nil
        }
        let cleaned = raw.trimmingCharacters(in: .newlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    // MARK: - Exact RFC 6265 Request-Host & Parent-Domain Scoping

    /// Computes the exact finite set of lowercase `host_key` strings in a browser Cookie DB that RFC 6265 allows
    /// to be sent to `requestHosts` within `domainSuffixes` (never matches sibling subdomains like `mail.google.com`).
    public static func exactAllowedHostKeys(
        forRequestHosts requestHosts: [String],
        domainSuffixes: [String]
    ) -> [String] {
        let cleanSuffixes = normalizeDomains(domainSuffixes)
        let cleanHosts = normalizeDomains(requestHosts)
        guard !cleanSuffixes.isEmpty, !cleanHosts.isEmpty else { return [] }

        var allowed = Set<String>()
        for host in cleanHosts {
            guard isWithinSuffixes(host, suffixes: cleanSuffixes) else { continue }
            // Exact host-only cookie (`gemini.google.com`) and exact domain cookie (`.gemini.google.com`)
            allowed.insert(host)
            allowed.insert("." + host)

            // Walk ancestor domains (`google.com`) while still inside `cleanSuffixes`, allowing ONLY domain cookies (`.google.com`)
            let labels = host.split(separator: ".")
            if labels.count > 2 {
                for startIdx in 1..<(labels.count - 1) {
                    let parent = labels[startIdx...].joined(separator: ".")
                    if isWithinSuffixes(parent, suffixes: cleanSuffixes) {
                        allowed.insert("." + parent)
                    }
                }
            }
        }
        return allowed.sorted()
    }

    /// Returns `true` iff RFC 6265 allows a cookie with `cookieDomain` (where leading `.` denotes a domain cookie,
    /// and no leading `.` denotes a host-only cookie) to be sent to at least one host in `requestHosts`.
    public static func canSendCookie(
        cookieDomain rawCookieDomain: String,
        toAnyRequestHost requestHosts: [String],
        domainSuffixes: [String]
    ) -> Bool {
        let trimmed = rawCookieDomain.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let cleanSuffixes = normalizeDomains(domainSuffixes)
        let cleanHosts = normalizeDomains(requestHosts)
        guard !cleanSuffixes.isEmpty, !cleanHosts.isEmpty else { return false }

        if trimmed.hasPrefix(".") {
            let bare = trimmed.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            guard !bare.isEmpty, isWithinSuffixes(bare, suffixes: cleanSuffixes) else { return false }
            return cleanHosts.contains { reqHost in
                reqHost == bare || reqHost.hasSuffix("." + bare)
            }
        } else {
            // Host-only cookie: ONLY sent to the exact matching host!
            guard isWithinSuffixes(trimmed, suffixes: cleanSuffixes) else { return false }
            return cleanHosts.contains(trimmed)
        }
    }

    private static func normalizeDomains(_ list: [String]) -> [String] {
        Array(Set(list.compactMap { raw -> String? in
            let clean = raw.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". \t\r\n"))
            return clean.isEmpty ? nil : clean
        })).sorted()
    }

    private static func isWithinSuffixes(_ domain: String, suffixes: [String]) -> Bool {
        suffixes.contains { suf in
            domain == suf || domain.hasSuffix("." + suf)
        }
    }
}
