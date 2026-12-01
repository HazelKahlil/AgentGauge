import AppKit
import CommonCrypto
import CryptoKit
import Foundation
import SQLite3
import XCTest
@testable import AgentGaugeCore

final class BrowserCookieImporterTests: XCTestCase {

    // MARK: - Synthetic Chromium `v10` Encryption & SQLite Fixtures

    private func encryptChromiumV10(plaintext: Data, derivedKey: Data) throws -> Data {
        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        var out = [UInt8](repeating: 0, count: plaintext.count + kCCBlockSizeAES128)
        var encryptedLen: size_t = 0
        let status = derivedKey.withUnsafeBytes { keyPtr in
            plaintext.withUnsafeBytes { plainPtr in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES128),
                    CCOptions(kCCOptionPKCS7Padding),
                    keyPtr.baseAddress,
                    kCCKeySizeAES128,
                    iv,
                    plainPtr.baseAddress,
                    plaintext.count,
                    &out,
                    out.count,
                    &encryptedLen
                )
            }
        }
        XCTAssertEqual(status, CCCryptorStatus(kCCSuccess))
        return Data("v10".utf8) + Data(out.prefix(encryptedLen))
    }

    private struct ChromiumRow {
        let host: String
        let topFrameSiteKey: String
        let name: String
        let plain: String
        let encrypted: Data
        let path: String
        let expiresUTC: Int64
        let secure: Int
        let httpOnly: Int
        let hasExpires: Int
        let sameSite: Int
    }

    private func createChromiumDB(
        at dbURL: URL,
        metaVersion: Int,
        rows: [ChromiumRow],
        keepOpenInWAL: Bool = false
    ) throws -> OpaquePointer? {
        try FileManager.default.createDirectory(at: dbURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(dbURL.path, &db), SQLITE_OK)
        let handle = try XCTUnwrap(db)

        if keepOpenInWAL {
            XCTAssertEqual(sqlite3_exec(handle, "PRAGMA journal_mode=WAL;", nil, nil, nil), SQLITE_OK)
        }
        let schema = """
        CREATE TABLE meta (key LONGVARCHAR NOT NULL UNIQUE PRIMARY KEY, value LONGVARCHAR);
        INSERT INTO meta (key, value) VALUES ('version', '\(metaVersion)');
        CREATE TABLE cookies (
            creation_utc INTEGER NOT NULL,
            host_key TEXT NOT NULL,
            top_frame_site_key TEXT NOT NULL DEFAULT '',
            name TEXT NOT NULL,
            value TEXT NOT NULL,
            encrypted_value BLOB NOT NULL,
            path TEXT NOT NULL,
            expires_utc INTEGER NOT NULL,
            is_secure INTEGER NOT NULL,
            is_httponly INTEGER NOT NULL,
            last_access_utc INTEGER NOT NULL DEFAULT 0,
            has_expires INTEGER NOT NULL,
            is_persistent INTEGER NOT NULL DEFAULT 1,
            priority INTEGER NOT NULL DEFAULT 1,
            samesite INTEGER NOT NULL DEFAULT -1
        );
        """
        XCTAssertEqual(sqlite3_exec(handle, schema, nil, nil, nil), SQLITE_OK)

        let insertSQL = """
        INSERT INTO cookies (creation_utc, host_key, top_frame_site_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly, has_expires, samesite)
        VALUES (1, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
        """
        let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for row in rows {
            var stmt: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(handle, insertSQL, -1, &stmt, nil), SQLITE_OK)
            let s = try XCTUnwrap(stmt)
            sqlite3_bind_text(s, 1, row.host, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(s, 2, row.topFrameSiteKey, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(s, 3, row.name, -1, SQLITE_TRANSIENT)
            sqlite3_bind_text(s, 4, row.plain, -1, SQLITE_TRANSIENT)
            _ = row.encrypted.withUnsafeBytes { ptr in
                sqlite3_bind_blob(s, 5, ptr.baseAddress, Int32(row.encrypted.count), SQLITE_TRANSIENT)
            }
            sqlite3_bind_text(s, 6, row.path, -1, SQLITE_TRANSIENT)
            sqlite3_bind_int64(s, 7, row.expiresUTC)
            sqlite3_bind_int(s, 8, Int32(row.secure))
            sqlite3_bind_int(s, 9, Int32(row.httpOnly))
            sqlite3_bind_int(s, 10, Int32(row.hasExpires))
            sqlite3_bind_int(s, 11, Int32(row.sameSite))
            XCTAssertEqual(sqlite3_step(s), SQLITE_DONE)
            sqlite3_finalize(s)
        }

        if keepOpenInWAL {
            return handle
        }
        sqlite3_close(handle)
        return nil
    }

    // MARK: - 1. Exact RFC 6265 Request-Host Scoping (Never Touches Sibling Subdomains or Other Products)

    func testExactAllowedHostKeysExcludesSiblingSubdomainsAndOtherProducts() {
        let geminiKeys = Set(BrowserCookieImporter.exactAllowedHostKeys(
            forRequestHosts: AgentID.gemini.allowedCookieRequestHosts,
            domainSuffixes: AgentID.gemini.cookieDomainSuffixes
        ))
        XCTAssertTrue(geminiKeys.contains("gemini.google.com"))
        XCTAssertTrue(geminiKeys.contains(".gemini.google.com"))
        XCTAssertTrue(geminiKeys.contains(".google.com"))
        XCTAssertFalse(geminiKeys.contains("google.com"), "Host-only apex cookie must not be sent to gemini.google.com")
        XCTAssertFalse(geminiKeys.contains("mail.google.com"))
        XCTAssertFalse(geminiKeys.contains(".mail.google.com"))
        XCTAssertFalse(geminiKeys.contains("docs.google.com"))

        XCTAssertFalse(BrowserCookieImporter.canSendCookie(
            cookieDomain: "mail.google.com",
            toAnyRequestHost: AgentID.gemini.allowedCookieRequestHosts,
            domainSuffixes: AgentID.gemini.cookieDomainSuffixes
        ))
        XCTAssertFalse(BrowserCookieImporter.canSendCookie(
            cookieDomain: ".grok.com",
            toAnyRequestHost: AgentID.cursor.allowedCookieRequestHosts,
            domainSuffixes: AgentID.cursor.cookieDomainSuffixes
        ))
        XCTAssertFalse(BrowserCookieImporter.canSendCookie(
            cookieDomain: ".x.ai",
            toAnyRequestHost: AgentID.cursor.allowedCookieRequestHosts,
            domainSuffixes: AgentID.cursor.cookieDomainSuffixes
        ))
        XCTAssertEqual(AgentID.grokbot.cookieDomainSuffixes, [])
    }

    // MARK: - 2. Strict Chrome `v24` SHA-256 Host Digest Verification, Partition Filtering & Single Active Profile

    func testChromeV24StrictDigestVerificationPartitionFilteringAndSingleProfileAuthority() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ag-chrome-v24-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let key = try XCTUnwrap(BrowserCookieImporter.deriveChromiumKey(safeStoragePassword: "unit-test-safe-storage-secret"))
        let now = Date(timeIntervalSince1970: 1_796_160_000)
        let futureChromeUTC = Int64((now.timeIntervalSince1970 + 86_400 + 11_644_473_600.0) * 1_000_000.0)

        let chromeRoot = home.appendingPathComponent("Library/Application Support/Google/Chrome", isDirectory: true)
        try FileManager.default.createDirectory(at: chromeRoot, withIntermediateDirectories: true)

        // 1) Verify v24 strictly rejects unprefixed or wrong-host-digest ciphertexts!
        let unprefixedInV24 = try encryptChromiumV10(plaintext: Data("legacy_without_sha256".utf8), derivedKey: key)
        XCTAssertNil(
            BrowserCookieImporter.decryptChromiumCookieValue(
                encryptedValue: unprefixedInV24,
                plainValue: "",
                hostKey: ".google.com",
                derivedKey: key,
                dbMetaVersion: 24
            ),
            "v24 MUST reject ciphertexts lacking the exact 32-byte SHA256(host_key) prefix"
        )
        // Legacy <24 DB accepts unprefixed plaintext
        XCTAssertEqual(
            BrowserCookieImporter.decryptChromiumCookieValue(
                encryptedValue: unprefixedInV24,
                plainValue: "",
                hostKey: ".google.com",
                derivedKey: key,
                dbMetaVersion: 20
            ),
            "legacy_without_sha256"
        )

        // 2) `Local State` sets `Profile 1` as `last_used`. Even if `Default` has an account, ONLY `Profile 1` is consulted!
        let localState = #"{"profile":{"last_used":"Profile 1"}}"#
        try Data(localState.utf8).write(to: chromeRoot.appendingPathComponent("Local State"))

        let googleDigest = Data(SHA256.hash(data: Data(".google.com".utf8)))
        let mailDigest = Data(SHA256.hash(data: Data("mail.google.com".utf8)))
        let validPSID = try encryptChromiumV10(plaintext: googleDigest + Data("psid_profile1".utf8), derivedKey: key)
        let partitionedPSID = try encryptChromiumV10(plaintext: googleDigest + Data("partitioned_wrong_acct".utf8), derivedKey: key)
        let mailCookie = try encryptChromiumV10(plaintext: mailDigest + Data("gmail_only".utf8), derivedKey: key)

        let liveWAL = try createChromiumDB(
            at: chromeRoot.appendingPathComponent("Profile 1/Cookies"),
            metaVersion: 24,
            rows: [
                ChromiumRow(host: ".google.com", topFrameSiteKey: "", name: "__Secure-1PSID", plain: "", encrypted: validPSID, path: "/", expiresUTC: futureChromeUTC, secure: 1, httpOnly: 1, hasExpires: 1, sameSite: 1),
                ChromiumRow(host: ".google.com", topFrameSiteKey: "https://other.site", name: "__Secure-1PSID", plain: "", encrypted: partitionedPSID, path: "/", expiresUTC: futureChromeUTC, secure: 1, httpOnly: 1, hasExpires: 1, sameSite: 0),
                ChromiumRow(host: "mail.google.com", topFrameSiteKey: "", name: "COMPASS", plain: "", encrypted: mailCookie, path: "/", expiresUTC: futureChromeUTC, secure: 1, httpOnly: 1, hasExpires: 1, sameSite: 0)
            ],
            keepOpenInWAL: true
        )
        defer { if let liveWAL { sqlite3_close(liveWAL) } }

        let importer = BrowserCookieImporter()
        let extracted = importer.extractDefaultBrowserSession(
            targetURL: try XCTUnwrap(AgentID.gemini.webLoginURL),
            requestHosts: AgentID.gemini.allowedCookieRequestHosts,
            domainSuffixes: AgentID.gemini.cookieDomainSuffixes,
            defaultBrowserBundleID: "com.google.Chrome",
            homeDirectory: home,
            allowInteractiveKeychain: false,
            keyProvider: { svc, _, _ in svc == "Chrome Safe Storage" ? key : nil },
            now: now
        )

        guard case .foundSession(let browserName, let cookies) = extracted else {
            return XCTFail("Expected Profile 1 session, got \(extracted)")
        }
        XCTAssertEqual(browserName, "Google Chrome")
        XCTAssertEqual(cookies.count, 1)
        XCTAssertEqual(cookies.first?.name, "__Secure-1PSID")
        XCTAssertEqual(cookies.first?.value, "psid_profile1")
    }

    // MARK: - 3. Single-Browser Authority (No Cross-Browser / Cross-Profile Fallback on Logout) & Firefox Container Filtering

    func testDefaultBrowserLogoutNeverFallsBackToSecondaryBrowserOrContainerCookies() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ag-ff-iso-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let now = Date(timeIntervalSince1970: 1_796_160_000)

        // Chrome `Default` is logged OUT
        let key = try XCTUnwrap(BrowserCookieImporter.deriveChromiumKey(safeStoragePassword: "secret"))
        _ = try createChromiumDB(
            at: home.appendingPathComponent("Library/Application Support/Google/Chrome/Default/Cookies"),
            metaVersion: 24,
            rows: []
        )

        // Firefox has Account B signed in AND a container cookie with non-empty `originAttributes`
        let ffBase = home.appendingPathComponent("Library/Application Support/Firefox", isDirectory: true)
        let ffProf = ffBase.appendingPathComponent("Profiles/main.default-release", isDirectory: true)
        try FileManager.default.createDirectory(at: ffProf, withIntermediateDirectories: true)
        let profilesINI = """
        [Profile0]
        Name=default-release
        IsRelative=1
        Path=Profiles/main.default-release
        Default=1
        """
        try Data(profilesINI.utf8).write(to: ffBase.appendingPathComponent("profiles.ini"))

        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(ffProf.appendingPathComponent("cookies.sqlite").path, &db), SQLITE_OK)
        let handle = try XCTUnwrap(db)
        let createSQL = """
        CREATE TABLE moz_cookies (
            id INTEGER PRIMARY KEY,
            originAttributes TEXT NOT NULL DEFAULT '',
            host TEXT,
            name TEXT,
            value TEXT,
            path TEXT,
            expiry INTEGER,
            isSecure INTEGER,
            isHttpOnly INTEGER,
            sameSite INTEGER
        );
        INSERT INTO moz_cookies (originAttributes, host, name, value, path, expiry, isSecure, isHttpOnly, sameSite)
        VALUES ('', '.claude.ai', 'sessionKey', 'firefox_unpartitioned_ok', '/', \(Int64(now.timeIntervalSince1970 + 7200)), 1, 1, 1);
        INSERT INTO moz_cookies (originAttributes, host, name, value, path, expiry, isSecure, isHttpOnly, sameSite)
        VALUES ('^userContextId=2', '.claude.ai', 'sessionKey', 'firefox_container_wrong', '/', \(Int64(now.timeIntervalSince1970 + 7200)), 1, 1, 1);
        """
        XCTAssertEqual(sqlite3_exec(handle, createSQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(handle)

        let importer = BrowserCookieImporter()

        // 1) When default browser is Chrome (logged out), MUST return `.readableButLoggedOut("Google Chrome")` and NEVER borrow Firefox's session!
        let whenChromeDefault = importer.extractDefaultBrowserSession(
            targetURL: try XCTUnwrap(AgentID.claude.webLoginURL),
            requestHosts: AgentID.claude.allowedCookieRequestHosts,
            domainSuffixes: AgentID.claude.cookieDomainSuffixes,
            defaultBrowserBundleID: "com.google.Chrome",
            homeDirectory: home,
            allowInteractiveKeychain: false,
            keyProvider: { _, _, _ in key },
            now: now
        )
        XCTAssertEqual(whenChromeDefault, .readableButLoggedOut(browserName: "Google Chrome"))

        // 2) When default browser is Safari (unreadable), MUST return `.unavailable` and NEVER borrow Firefox's session!
        let whenSafariDefault = importer.extractDefaultBrowserSession(
            targetURL: try XCTUnwrap(AgentID.claude.webLoginURL),
            requestHosts: AgentID.claude.allowedCookieRequestHosts,
            domainSuffixes: AgentID.claude.cookieDomainSuffixes,
            defaultBrowserBundleID: "com.apple.Safari",
            homeDirectory: home,
            allowInteractiveKeychain: false,
            keyProvider: { _, _, _ in nil },
            now: now
        )
        XCTAssertEqual(whenSafariDefault, .unavailable)

        // 3) When default browser IS Firefox, reads ONLY `originAttributes == ''` (excludes container `^userContextId=2`) using injected `now`!
        let whenFirefoxDefault = importer.extractDefaultBrowserSession(
            targetURL: try XCTUnwrap(AgentID.claude.webLoginURL),
            requestHosts: AgentID.claude.allowedCookieRequestHosts,
            domainSuffixes: AgentID.claude.cookieDomainSuffixes,
            defaultBrowserBundleID: "org.mozilla.firefox",
            homeDirectory: home,
            allowInteractiveKeychain: false,
            keyProvider: { _, _, _ in nil },
            now: now
        )
        guard case .foundSession(let browserName, let cookies) = whenFirefoxDefault else {
            return XCTFail("Expected Firefox default session, got \(whenFirefoxDefault)")
        }
        XCTAssertEqual(browserName, "Firefox")
        XCTAssertEqual(cookies.map(\.value), ["firefox_unpartitioned_ok"])
    }

    // MARK: - 4. Default-Browser Login Sync Rejects Stale WebKit Session on `.unavailable` & Wakes Even After Poll Window Ends

    @MainActor
    func testBrowserLoginSyncNeverAcceptsStaleWebKitWhenUnavailableAndSupportsLateAppReactivation() async throws {
        let suiteName = "AgentGaugeBrowserSyncTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let store = AgentGaugeStore(defaults: defaults)
        store.enabledAgents.insert(.gemini)

        var openedURLs: [URL] = []
        var currentSyncOutcome: BrowserCookieSyncOutcome = .unavailable
        var readPageCalls = 0

        store.startBrowserLoginSync(
            for: .gemini,
            openBrowser: { url in
                await MainActor.run { openedURLs.append(url) }
            },
            syncCookies: { _, _, _, _ in
                await MainActor.run { currentSyncOutcome }
            },
            readPage: { _, _, _ in
                await MainActor.run { readPageCalls += 1 }
                let ok = #"{"loggedIn":true,"isLoginRedirect":false,"email":"fresh@example.invalid","planTier":"Google AI Pro","windows":[{"key":"current","label":"当前用量窗口","remaining":76}]}"#
                return .payload(Data(ok.utf8))
            },
            sessionStamp: { _ in 888 },
            pollDelaysNs: [15_000_000] // Single fast poll tick that finishes while syncOutcome is `.unavailable`
        )

        // Wait for initial polling loop to exhaust while browser sync is `.unavailable`
        for _ in 0..<120 where openedURLs.isEmpty {
            try await Task.sleep(for: .milliseconds(25))
        }
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(openedURLs, [try XCTUnwrap(AgentID.gemini.webLoginURL)])
        XCTAssertEqual(readPageCalls, 0, "When browser cookie sync is .unavailable, must NOT read stale WebKit cookies")
        XCTAssertNil(store.snapshots[.gemini]?.remainingPercent)
        XCTAssertFalse(WebUsageFetcher.shared.hasOpenLoginWindows)

        // Now user finishes logging in on Chrome AFTER the initial polling window ended, and switches back to AgentGauge!
        currentSyncOutcome = .syncedSession(browserName: "Google Chrome", cookies: [
            ImportedCookieRecord(domain: ".google.com", path: "/", name: "__Secure-1PSID", value: "tok", expiresAt: nil, isSecure: true, isHTTPOnly: true)
        ])
        await store.handleAppDidBecomeActiveForPendingLogins()

        XCTAssertEqual(readPageCalls, 1)
        XCTAssertEqual(store.snapshots[.gemini]?.remainingPercent ?? -1, 76.0, accuracy: 0.001)
        XCTAssertEqual(store.snapshots[.gemini]?.accountEmail, "fresh@example.invalid")
    }

    // MARK: - 5. Channel Isolation, Corrupt Row Rejection & Firefox Unreadable `[Install...]` Fail-Closed

    func testChannelIsolationDualValueRejectionAndFirefoxUnreadableInstallDefault() throws {
        // 1) `com.google.Chrome.dev` maps strictly to `Google/Chrome Dev` (never `Google Chrome Canary`)
        let devEntry = try XCTUnwrap(BrowserCookieImporter.standardSources.first { $0.bundleIDs.contains("com.google.Chrome.dev") })
        let stableEntry = try XCTUnwrap(BrowserCookieImporter.standardSources.first { $0.bundleIDs.contains("com.google.Chrome") })
        if case .chromium(_, _, let relPath, let devSvc) = devEntry,
           case .chromium(_, _, _, let stableSvc) = stableEntry {
            XCTAssertEqual(relPath, "Library/Application Support/Google/Chrome Dev")
            XCTAssertEqual(devSvc, stableSvc)
        } else {
            XCTFail("Expected Chromium source for Chrome Dev")
        }

        // 2) Row with BOTH `value` and `encrypted_value` non-empty MUST be rejected
        let key = try XCTUnwrap(BrowserCookieImporter.deriveChromiumKey(safeStoragePassword: "secret"))
        let digest = Data(SHA256.hash(data: Data(".google.com".utf8)))
        let enc = try encryptChromiumV10(plaintext: digest + Data("enc_val".utf8), derivedKey: key)
        XCTAssertNil(
            BrowserCookieImporter.decryptChromiumCookieValue(
                encryptedValue: enc,
                plainValue: "plain_conflict",
                hostKey: ".google.com",
                derivedKey: key,
                dbMetaVersion: 24
            )
        )

        // 3) Firefox `[Install...]` pointing to a missing/unreadable profile MUST return `nil` (never fall back to `Profile0`!)
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("ag-ff-inst-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let ffBase = home.appendingPathComponent("Library/Application Support/Firefox", isDirectory: true)
        let otherProf = ffBase.appendingPathComponent("Profiles/other.default", isDirectory: true)
        try FileManager.default.createDirectory(at: otherProf, withIntermediateDirectories: true)
        try Data().write(to: otherProf.appendingPathComponent("cookies.sqlite"))
        let ini = """
        [Install4F96D1932A9F858E]
        Default=Profiles/missing.default-release
        Locked=1

        [Profile0]
        Name=default
        IsRelative=1
        Path=Profiles/other.default
        Default=1
        """
        try Data(ini.utf8).write(to: ffBase.appendingPathComponent("profiles.ini"))
        XCTAssertNil(
            BrowserCookieImporter.activeFirefoxCookieDatabase(
                homeDirectory: home,
                appSupportRelativePath: "Library/Application Support/Firefox"
            )
        )

        // 4) Firefox with multiple `[Install...]` sections where one omits `Default` key MUST fail closed (`nil`)
        let iniMissingDefaultKey = """
        [InstallA]
        Locked=1

        [InstallB]
        Default=Profiles/other.default
        """
        try Data(iniMissingDefaultKey.utf8).write(to: ffBase.appendingPathComponent("profiles.ini"))
        XCTAssertNil(
            BrowserCookieImporter.activeFirefoxCookieDatabase(
                homeDirectory: home,
                appSupportRelativePath: "Library/Application Support/Firefox"
            )
        )

        // 5) Chromium without `Local State` having both `Default` and custom `Work` or hidden `.Work` profile directory MUST fail closed (`nil`)
        for secondName in ["Work", ".Work"] {
            let crDir = home.appendingPathComponent("ChromiumCustom-\(secondName)", isDirectory: true)
            for p in ["Default", secondName] {
                let d = crDir.appendingPathComponent(p, isDirectory: true).appendingPathComponent("Network", isDirectory: true)
                try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
                try Data().write(to: d.appendingPathComponent("Cookies"))
            }
            XCTAssertNil(
                BrowserCookieImporter.activeChromiumCookieDatabase(
                    homeDirectory: home,
                    userDataRelativePath: "ChromiumCustom-\(secondName)"
                )
            )
        }
    }

    // MARK: - 6. Redirect Cancellation vs Real Network Failure Classification

    func testBenignRedirectInterruptionClassification() {
        let nsCancelled = NSError(domain: NSURLErrorDomain, code: NSURLErrorCancelled)
        let wkInterrupted = NSError(domain: "WebKitErrorDomain", code: 102)
        let realTimeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        XCTAssertTrue(WebUsageFetcher.isBenignRedirectInterruption(nsCancelled))
        XCTAssertTrue(WebUsageFetcher.isBenignRedirectInterruption(wkInterrupted))
        XCTAssertFalse(WebUsageFetcher.isBenignRedirectInterruption(realTimeout))
    }

    // MARK: - 7. Immediate Sync Without Redundant Browser Launch, Existing WebKit Session Preservation & Env Sanitizer

    @MainActor
    func testBrowserLoginSyncPullsImmediatelyWithoutOpeningBrowserWhenAlreadySignedIn() async throws {
        let suiteName = "AgentGaugeImmediateSyncTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let store = AgentGaugeStore(defaults: defaults)
        store.enabledAgents.insert(.gemini)

        var openedURLs: [URL] = []
        store.startBrowserLoginSync(
            for: .gemini,
            useEphemeralBrowserStore: false,
            openBrowser: { url in
                await MainActor.run { openedURLs.append(url) }
            },
            syncCookies: { _, _, _, _ in
                .syncedSession(browserName: "Google Chrome", cookies: [
                    ImportedCookieRecord(domain: ".google.com", path: "/", name: "__Secure-1PSID", value: "tok", expiresAt: nil, isSecure: true, isHTTPOnly: true)
                ])
            },
            readPage: { _, _, _ in
                let ok = #"{"loggedIn":true,"isLoginRedirect":false,"email":"ultra@example.invalid","planTier":"Google AI Ultra","windows":[{"key":"current","label":"当前用量窗口","remaining":99,"resetText":"8:42 AM"}]}"#
                return .payload(Data(ok.utf8))
            },
            sessionStamp: { _ in 901 }
        )

        for _ in 0..<120 where store.snapshots[.gemini]?.remainingPercent == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        XCTAssertTrue(openedURLs.isEmpty, "When default browser already has a valid signed-in session, must sync directly without bouncing out to browser")
        XCTAssertEqual(store.snapshots[.gemini]?.remainingPercent ?? -1, 99.0, accuracy: 0.001)
        XCTAssertEqual(store.snapshots[.gemini]?.planTier, "Google AI Ultra")
    }

    @MainActor
    func testExistingNativeWebSessionPreservedWhenBrowserHasNoCookieForProduct() async throws {
        let suiteName = "AgentGaugeWorkBuddyPreserveTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        defaults.set([AgentID.workbuddy.rawValue], forKey: "AgentGauge.webAuthVerified")

        let store = AgentGaugeStore(defaults: defaults)
        let snap = await store.refreshProvider(
            WorkBuddyProvider(),
            forceWebProbe: true,
            checkingLogin: false,
            requireBrowserCookieSync: false,
            useEphemeralBrowserStore: true,
            allowInteractiveKeychain: false,
            syncBrowserCookies: { _, _, _, _ in .noActiveSessionInBrowser(browserName: "Google Chrome") },
            readPage: { _, _, _ in
                let ok = #"{"loggedIn":true,"isLoginRedirect":false,"remaining":50.97,"creditsRem":3093,"creditsTot":6068,"planTier":"体验版"}"#
                return .payload(Data(ok.utf8))
            },
            sessionStamp: { _ in 777 }
        )

        XCTAssertEqual(snap?.creditsRemaining, 3093)
        XCTAssertEqual(store.snapshots[.workbuddy]?.creditsRemaining, 3093)
        XCTAssertFalse(store.snapshots[.workbuddy]?.requiresWebLogin ?? true)
    }

    func testSubprocessEnvSanitizerStripsDeadSandboxProxyMissingCertsAndHostVars() throws {
        // Bind a real ephemeral listening socket on 127.0.0.1
        let listenSock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        XCTAssertGreaterThanOrEqual(listenSock, 0)
        defer { Darwin.close(listenSock) }

        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = 0
        addr.sin_addr.s_addr = inet_addr("127.0.0.1")
        let bindRC = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(listenSock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        XCTAssertEqual(bindRC, 0)
        XCTAssertEqual(Darwin.listen(listenSock, 4), 0)

        var boundAddr = sockaddr_in()
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(listenSock, $0, &addrLen)
            }
        }
        let livePort = UInt16(bigEndian: boundAddr.sin_port)

        // Allocate and immediately close a second socket to obtain a guaranteed closed loopback port
        let closedSock = Darwin.socket(AF_INET, SOCK_STREAM, 0)
        var closedAddr = addr
        _ = withUnsafePointer(to: &closedAddr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(closedSock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        var boundClosed = sockaddr_in()
        var closedLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &boundClosed) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.getsockname(closedSock, $0, &closedLen)
            }
        }
        let deadPort = UInt16(bigEndian: boundClosed.sin_port)
        Darwin.close(closedSock)

        let existingCert = FileManager.default.temporaryDirectory.appendingPathComponent("valid-ca-\(UUID().uuidString).pem")
        try Data("CERT".utf8).write(to: existingCert)
        defer { try? FileManager.default.removeItem(at: existingCert) }

        let cleaned = SubprocessEnvSanitizer.sanitizedEnvironment(from: [
            "HTTP_PROXY": "http://127.0.0.1:\(deadPort)",
            "HTTPS_PROXY": "http://127.0.0.1:\(livePort)",
            "SSL_CERT_FILE": "/tmp/non-existent-cert-\(UUID().uuidString).pem",
            "CURL_CA_BUNDLE": existingCert.path,
            "AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP": "1",
            "ANTIGRAVITY_AGENT": "1",
            "HOME": "/Users/tester"
        ])

        XCTAssertNil(cleaned["HTTP_PROXY"], "Dead loopback proxy must be stripped")
        XCTAssertEqual(cleaned["HTTPS_PROXY"], "http://127.0.0.1:\(livePort)", "Live local proxy must be preserved")
        XCTAssertNil(cleaned["SSL_CERT_FILE"], "Deleted temporary cert file must be stripped")
        XCTAssertEqual(cleaned["CURL_CA_BUNDLE"], existingCert.path, "Existing CA bundle must be preserved")
        XCTAssertNil(cleaned["AGY_REQUIRE_AUTHENTICATED_UI_BOOTSTRAP"])
        XCTAssertNil(cleaned["ANTIGRAVITY_AGENT"])
        XCTAssertEqual(cleaned["HOME"], "/Users/tester")
    }

    @MainActor
    func testDiskPermissionBlockOpensFullDiskAccessInsteadOfBouncingToBrowser() async throws {
        let suiteName = "AgentGaugeFDABlockTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }
        let store = AgentGaugeStore(defaults: defaults)
        store.enabledAgents.insert(.gemini)

        var openedURLs: [URL] = []
        var openedPrivacySettings = false

        store.startBrowserLoginSync(
            for: .gemini,
            checkDiskPermissionBlock: { "Google Chrome" },
            openPrivacySettings: {
                MainActor.assumeIsolated { openedPrivacySettings = true }
            },
            openBrowser: { url in
                await MainActor.run { openedURLs.append(url) }
            }
        )

        XCTAssertTrue(openedPrivacySettings, "Must open Full Disk Access settings when macOS blocks reading Chrome folder")
        XCTAssertTrue(openedURLs.isEmpty, "Must NOT bounce user out to browser page when disk permission is blocked")
        XCTAssertEqual(defaults.stringArray(forKey: "AgentGauge.pendingFDAAutoSync"), [AgentID.gemini.rawValue])
        XCTAssertTrue(store.snapshots[.gemini]?.errorMessage?.contains("完全磁盘访问权限") == true)
    }
}
