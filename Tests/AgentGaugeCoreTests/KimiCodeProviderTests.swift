import AppKit
import Foundation
import WebKit
import XCTest
@testable import AgentGaugeCore

@MainActor
private final class KimiWebFixturePage: NSObject, WKNavigationDelegate {
    let web: WKWebView
    var loaded = false

    init(html: String, url: URL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        web = WKWebView(frame: NSRect(x: 0, y: 0, width: 640, height: 400), configuration: config)
        super.init()
        web.navigationDelegate = self
        web.loadHTMLString(html, baseURL: url)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
    }

    func evaluate(_ script: String) async throws -> WebFetchOutcome {
        let deadline = ContinuousClock.now + .seconds(5)
        while !loaded && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard loaded else { throw URLError(.timedOut) }
        let out = try await web.callAsyncJavaScript("return await " + script, arguments: [:], in: nil, contentWorld: .page)
        return .payload(Data(try XCTUnwrap(out as? String).utf8))
    }
}

final class KimiCodeProviderTests: XCTestCase {

    // MARK: - 1. Direct `/coding/v1/usages` String-Numeric Payload

    func testParseDirectCodingUsagesWithStringNumbers() throws {
        let json = """
        {
          "user": {
            "userId": "u_test_001",
            "email": "coder@example.invalid",
            "region": "REGION_OVERSEA",
            "membership": {
              "level": "LEVEL_ADVANCED"
            }
          },
          "usage": {
            "limit": "100",
            "used": "2",
            "remaining": "98",
            "resetTime": "2026-12-08T09:16:08.532635Z"
          },
          "limits": [
            {
              "window": {
                "duration": 300,
                "timeUnit": "TIME_UNIT_MINUTE"
              },
              "detail": {
                "limit": "100",
                "used": "7",
                "remaining": "93",
                "resetTime": "2026-12-01T14:16:08.532635Z"
              }
            }
          ]
        }
        """

        let snap = try XCTUnwrap(
            KimiCodeProvider.parseUsagePayload(
                Data(json.utf8),
                isWorking: true,
                sourceDescription: "Kimi Code OAuth"
            )
        )

        XCTAssertEqual(snap.agentID, .kimicode)
        XCTAssertEqual(snap.remainingPercent ?? -1, 93.0, accuracy: 0.001)
        XCTAssertEqual(snap.accountEmail, "coder@example.invalid")
        XCTAssertEqual(snap.planTier, "Kimi Code Advanced")
        XCTAssertEqual(snap.compactPlanBadge, "Advanced")
        XCTAssertEqual(snap.primaryLabel, "5 小时限额")
        XCTAssertEqual(snap.windows.count, 2)
        XCTAssertTrue(snap.windows[0].isPrimary)
        XCTAssertFalse(snap.windows[1].isPrimary)
        XCTAssertNotNil(snap.resetsAt)
        XCTAssertTrue(snap.isWorking)
    }

    // MARK: - 2. Strict `FEATURE_CODING` Scope Isolation & Bottleneck Law

    func testNestedGetUsagesNeverBorrowsFeatureChatAndEnforcesBottleneck() throws {
        let chatOnly = """
        {
          "usages": [
            {
              "scope": "FEATURE_CHAT",
              "detail": {
                "limit": "100",
                "used": "0",
                "remaining": "100"
              }
            }
          ]
        }
        """
        XCTAssertNil(
            KimiCodeProvider.parseUsagePayload(
                Data(chatOnly.utf8),
                isWorking: false,
                sourceDescription: "Kimi Code Web",
                requireFeatureCodingScope: true
            ),
            "BillingService/GetUsages without FEATURE_CODING MUST NEVER borrow FEATURE_CHAT quota"
        )

        // Direct `/coding/v1/usages` contract (`requireFeatureCodingScope: false`) MUST NEVER let a nested `usages` array mask exhausted top-level `usage`!
        let mixedContract = """
        {
          "usage": { "limit": "100", "used": "100", "remaining": "0" },
          "usages": [
            {
              "scope": "FEATURE_CODING",
              "detail": { "limit": "100", "used": "0", "remaining": "100" }
            }
          ]
        }
        """
        let directSnap = try XCTUnwrap(
            KimiCodeProvider.parseUsagePayload(
                Data(mixedContract.utf8),
                isWorking: false,
                sourceDescription: "Kimi Code OAuth",
                requireFeatureCodingScope: false
            )
        )
        XCTAssertEqual(directSnap.remainingPercent ?? -1, 0.0, accuracy: 0.001)

        let codingWithExhaustedWeekly = """
        {
          "usages": [
            {
              "scope": "FEATURE_CHAT",
              "detail": { "limit": "100", "used": "0", "remaining": "100" }
            },
            {
              "scope": "FEATURE_CODING",
              "detail": {
                "limit": "100",
                "used": "88",
                "remaining": "12",
                "resetTime": "2026-12-07T00:00:00Z"
              },
              "limits": [
                {
                  "window": { "duration": 5, "timeUnit": "TIME_UNIT_HOUR" },
                  "detail": {
                    "limit": "100",
                    "used": "7",
                    "remaining": "93",
                    "resetTime": "2026-12-01T15:00:00Z"
                  }
                }
              ]
            }
          ],
          "user": {
            "nickname": "NotAnEmailHandle",
            "membership": { "level": "LEVEL_ALLEGRETTO" }
          }
        }
        """

        let snap = try XCTUnwrap(
            KimiCodeProvider.parseUsagePayload(
                Data(codingWithExhaustedWeekly.utf8),
                isWorking: false,
                sourceDescription: "Kimi Code Web",
                requireFeatureCodingScope: true
            )
        )
        XCTAssertEqual(snap.remainingPercent ?? -1, 12.0, accuracy: 0.001)
        XCTAssertEqual(snap.primaryLabel, "本周限额")
        XCTAssertNil(snap.accountEmail, "Non-email nicknames MUST NOT pollute accountEmail continuity checks")
        XCTAssertEqual(snap.accountHandle, "NotAnEmailHandle")
        XCTAssertEqual(snap.displayAccountStatus, "NotAnEmailHandle")
        XCTAssertEqual(snap.planTier, "Kimi Code Allegretto")
        XCTAssertEqual(snap.compactPlanBadge, "Allegretto")
        XCTAssertTrue(snap.windows[1].isPrimary)
    }

    // MARK: - 3. Invalid Counts, Out-of-Range Duration & Pre-2000 Milliseconds

    func testRejectsCorruptCountsHugeDurationsAndPre2000Milliseconds() throws {
        // Negative used or >limit remaining MUST NOT become 100%
        for bad in [
            #"{"usage":{"limit":100,"used":-1}}"#,
            #"{"usage":{"limit":100,"remaining":120}}"#,
            #"{"usage":{"limit":100,"used":101,"remaining":100}}"#,
            #"{"usage":{"limit":100,"used":1,"remaining":100}}"#,
            #"{"usage":"N/A","limits":[{"detail":{"limit":100,"remaining":100}}]}"#,
            #"{"usage":{"limit":100,"used":-5},"limits":[{"detail":{"limit":100,"remaining":95}}]}"#,
            #"{"usage":{"limit":100,"used":10,"remaining":10}}"#,
            #"{"usage":{"limit":0,"used":0}}"#,
            #"{"usage":{"limit":100}}"#
        ] {
            XCTAssertNil(
                KimiCodeProvider.parseUsagePayload(Data(bad.utf8), isWorking: false, sourceDescription: "test"),
                "Corrupt count payload should return nil: \(bad)"
            )
        }

        // Huge duration (1e30) must not trap Int conversion
        let hugeDuration = """
        {
          "limits": [
            {
              "window": { "duration": 1e30, "timeUnit": "TIME_UNIT_MINUTE" },
              "detail": { "limit": "100", "used": "25", "remaining": "75" }
            }
          ]
        }
        """
        let hugeSnap = try XCTUnwrap(
            KimiCodeProvider.parseUsagePayload(Data(hugeDuration.utf8), isWorking: false, sourceDescription: "test")
        )
        XCTAssertEqual(hugeSnap.remainingPercent ?? -1, 75.0, accuracy: 0.001)

        // 1999-01-01 across seconds, milliseconds, numeric strings, and ISO-8601 MUST all filter to nil
        let pre2000Inputs: [Any] = [
            915_148_800,
            915_148_800_000.0,
            "915148800",
            "915148800000",
            "1999-01-01T00:00:00Z",
            "1970-01-01T00:00:00Z",
            0
        ]
        for raw in pre2000Inputs {
            XCTAssertNil(QuotaSnapshot.parseValidResetDate(from: raw), "Pre-2000 reset \(raw) MUST be rejected")
        }
        XCTAssertNotNil(QuotaSnapshot.parseValidResetDate(from: 1_796_112_000_000.0))
    }

    // MARK: - 4. Strict Product & Credential Isolation (`.kimi` vs `.kimicode`)

    func testStrictConfigAndEnvIsolationAcrossMoonshotAndKimiCode() throws {
        let foreignTOML = """
        [providers.ds2api]
        type = "openai_legacy"
        base_url = "http://127.0.0.1:5001/v1"
        api_key = "sk-local-proxy-only"

        [providers.xiaomi-mimo]
        type = "openai_legacy"
        base_url = "https://token-plan-sgp.xiaomimimo.com/v1"
        api_key = "sk-mimo-unrelated"

        [providers.moonshot]
        type = "openai_legacy"
        base_url = "https://api.moonshot.cn/v1"
        api_key = "sk-moonshot-open-platform"

        [providers.kimi_non_coding]
        type = "kimi"
        base_url = "https://api.kimi.com/v1"
        api_key = "sk-generic-non-coding"

        [providers.kimi-code-proxy]
        api_key = "proxy-custom-non-kimi-token"
        """
        XCTAssertNil(KimiCodeProvider.extractKimiCodeAPIKey(fromTOML: foreignTOML))
        XCTAssertNil(KimiCodeProvider.extractKimiCodeAPIKey(fromJSON: Data(#"{"kimi_code_api_key":"custom-non-kimi-token"}"#.utf8)))
        XCTAssertNil(KimiCodeProvider.resolveLocalKimiCodeAPIKey(environment: ["KIMI_CODE_API_KEY": "custom-non-kimi-token"], homeDirectories: []))
        XCTAssertNotNil(KimiCodeProvider.resolveLocalKimiCodeAPIKey(environment: ["KIMI_CODE_API_KEY": "sk-kimi-authentic-token"], homeDirectories: []))
        let isolatedHome = FileManager.default.temporaryDirectory.appendingPathComponent("ag-kimi-disc-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: isolatedHome) }
        XCTAssertNil(
            KimiCodeProvider.discoverActiveCredential(
                environment: ["KIMI_CODE_HOME": isolatedHome.path, "KIMI_CODE_API_KEY": "custom-non-kimi-token"],
                homePath: isolatedHome.path
            ),
            "discoverActiveCredential MUST reject non-sk-kimi- env keys without an official /coding base_url"
        )
        XCTAssertNotNil(
            KimiCodeProvider.discoverActiveCredential(
                environment: ["KIMI_CODE_HOME": isolatedHome.path, "KIMI_CODE_API_KEY": "sk-kimi-authentic-token"],
                homePath: isolatedHome.path
            )
        )
        XCTAssertNil(KimiCodeProvider.usagesURL(forBaseURL: "https://api.kimi.com/v1"))
        XCTAssertNil(KimiCodeProvider.usagesURL(forBaseURL: "http://api.kimi.com/coding/v1"))

        let validTOML = """
        [providers.kimi-for-coding]
        base_url = "https://api.kimi.ai/coding/v1"
        api_key = "sk-kimi-oversea-token"
        """
        let oversea = try XCTUnwrap(KimiCodeProvider.extractKimiCodeAPIKey(fromTOML: validTOML))
        XCTAssertEqual(oversea.key, "sk-kimi-oversea-token")
        XCTAssertEqual(oversea.usagesURL, KimiCodeProvider.overseaUsagesURL)

        // Explicit KIMI_CODE_HOME must NOT fall through to ~/.kimi
        let explicitDirs = KimiCodeProvider.candidateHomeDirectories(
            environment: ["KIMI_CODE_HOME": "/tmp/custom-kimi-code-home"],
            homePath: "/Users/example"
        )
        XCTAssertEqual(explicitDirs.map(\.path), ["/tmp/custom-kimi-code-home"])

        // Shared ~/.kimi/config.json with Coding key MUST NOT be picked up by Moonshot KimiProvider
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ag-kimi-iso-\(UUID().uuidString)", isDirectory: true)
        let sharedDir = tmpDir.appendingPathComponent(".kimi", isDirectory: true)
        let moonshotDir = tmpDir.appendingPathComponent(".config/moonshot", isDirectory: true)
        try FileManager.default.createDirectory(at: sharedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: moonshotDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let sharedConfig = sharedDir.appendingPathComponent("config.json")
        try Data(#"{"api_key":"sk-kimi-coding-only"}"#.utf8).write(to: sharedConfig)
        XCTAssertNil(KimiProvider.resolveMoonshotAPIKey(environment: [:], configPaths: [sharedConfig.path]))
        XCTAssertNotNil(KimiCodeProvider.extractKimiCodeAPIKey(fromJSON: try Data(contentsOf: sharedConfig)))

        let moonshotConfig = moonshotDir.appendingPathComponent("config.json")
        try Data(#"{"api_key":"sk-moonshot-balance-key","base_url":"https://api.moonshot.cn/v1"}"#.utf8).write(to: moonshotConfig)
        XCTAssertEqual(
            KimiProvider.resolveMoonshotAPIKey(environment: [:], configPaths: [sharedConfig.path, moonshotConfig.path]),
            "sk-moonshot-balance-key"
        )
        XCTAssertNil(KimiCodeProvider.extractKimiCodeAPIKey(fromJSON: try Data(contentsOf: moonshotConfig)))
    }

    // MARK: - 5. Atomic 0600 Token Persistence & Clean Headers

    func testAtomic0600PersistenceAndVersionlessHeaderFallback() async throws {
        let tmpDir = FileManager.default.temporaryDirectory.appendingPathComponent("ag-kimi-oauth-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let credFile = tmpDir.appendingPathComponent("credentials/kimi-code.json")
        let token = KimiCodeProvider.OAuthToken(
            accessToken: "acc_test",
            refreshToken: "ref_test",
            expiresAt: 1_900_000_000,
            expiresIn: 3600,
            scope: "kimi-code",
            tokenType: "Bearer"
        )
        XCTAssertTrue(KimiCodeProvider.writeTokenAtomically0600(token, to: credFile))
        let attrs = try FileManager.default.attributesOfItem(atPath: credFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o777, 0o600)
        XCTAssertEqual(KimiCodeProvider.parseOAuthToken(from: try Data(contentsOf: credFile)), token)
        XCTAssertTrue(KimiCodeProvider.isOAuthIdentityCurrent(fileURL: credFile, expectedRefreshToken: "ref_test"))
        XCTAssertFalse(KimiCodeProvider.isOAuthIdentityCurrent(fileURL: credFile, expectedRefreshToken: "ref_other"))

        // Deleting credential file (logout) MUST yield .identityInvalidated so in-flight callers never reuse stale access tokens
        try FileManager.default.removeItem(at: credFile)
        let outcomeAfterLogout = await KimiOAuthRefreshCoordinator.shared.refresh(
            fileURL: credFile,
            expectedRefreshToken: "ref_test",
            deviceID: nil,
            force: false
        )
        XCTAssertEqual(outcomeAfterLogout, .identityInvalidated)

        let headersWithoutBundle = KimiCodeProvider.identityHeaders(deviceID: "dev_123", bundleVersion: nil)
        XCTAssertEqual(headersWithoutBundle["User-Agent"], "KimiCLI")
        XCTAssertNil(headersWithoutBundle["X-Msh-Version"])
        XCTAssertEqual(headersWithoutBundle["X-Msh-Device-Id"], "dev_123")
    }

    // MARK: - 6. Real WebKit Execution of `webQuotaScript` (Route Lock + Multi-Window Bottleneck)

    @MainActor
    func testWebQuotaScriptRejectsChatRouteAndEnforcesConsoleBottleneck() async throws {
        let provider = KimiCodeProvider()

        // 1. `/chat` page saying "剩余 100%" MUST be rejected
        let chatURL = try XCTUnwrap(URL(string: "https://www.kimi.com/chat"))
        let noNetworkShim = "<script>window.fetch = async () => new Response('', { status: 503 });</script>"
        let chatSnap = await provider.fetchWebQuota(isWorking: false) { _, script, _ in
            (try? await KimiWebFixturePage(html: noNetworkShim + "<main><p>剩余 100%</p></main>", url: chatURL).evaluate(script)) ?? .transientFailure
        }
        XCTAssertNil(chatSnap.remainingPercent, "/chat page MUST NEVER be accepted as Kimi Code quota")
        XCTAssertFalse(chatSnap.requiresWebLogin)

        // 2. `/code/console` with 5h=100% AND weekly=0% (when API returns 503 or empty usages:[]) MUST return 0%, NOT 100%!
        let consoleURL = try XCTUnwrap(AgentID.kimicode.webLoginURL)
        let emptyUsagesShim = #"<script>window.fetch = async () => new Response('{"usages":[]}', { status: 200, headers: { 'Content-Type': 'application/json' } });</script>"#
        let consoleHTML = emptyUsagesShim + """
        <header><div class="account-profile">dev@example.invalid</div></header>
        <main class="console-usage">
          <div>Allegretto · 5h remaining 100% weekly remaining 0%</div>
        </main>
        """
        let bottleneckSnap = await provider.fetchWebQuota(isWorking: false) { _, script, _ in
            (try? await KimiWebFixturePage(html: consoleHTML, url: consoleURL).evaluate(script)) ?? .transientFailure
        }
        XCTAssertEqual(bottleneckSnap.remainingPercent ?? -1, 0.0, accuracy: 0.001)
        XCTAssertEqual(bottleneckSnap.accountEmail, "dev@example.invalid")
        XCTAssertEqual(bottleneckSnap.planTier, "Kimi Code Allegretto")
        XCTAssertEqual(bottleneckSnap.windows.count, 2)

        // 3. `/code/console` with unparseable `weekly remaining N/A` (in EITHER order!) or `/code/console/help` MUST fail-closed
        for naSnippet in [
            "5h remaining 100% weekly remaining N/A",
            "weekly remaining N/A 5h remaining 100%"
        ] {
            let naWeeklyHTML = emptyUsagesShim + "<main class='console-usage'><div>\(naSnippet)</div></main>"
            let naWeeklySnap = await provider.fetchWebQuota(isWorking: false) { _, script, _ in
                (try? await KimiWebFixturePage(html: naWeeklyHTML, url: consoleURL).evaluate(script)) ?? .transientFailure
            }
            XCTAssertNil(naWeeklySnap.remainingPercent, "Missing/N/A weekly percentage (\(naSnippet)) MUST fail-closed instead of showing 100%")
        }

        // Dual-percentage & parenthesized clauses ("weekly used 100% (0% remaining)" AND "weekly used (100%)") MUST both return 0%!
        for zeroSnippet in [
            "weekly used 100% (0% remaining) · 5h remaining 100%",
            "weekly used (100%) · 5h remaining 100%"
        ] {
            let dualClauseHTML = emptyUsagesShim + "<main class='console-usage'><div>\(zeroSnippet)</div></main>"
            let dualClauseSnap = await provider.fetchWebQuota(isWorking: false) { _, script, _ in
                (try? await KimiWebFixturePage(html: dualClauseHTML, url: consoleURL).evaluate(script)) ?? .transientFailure
            }
            XCTAssertEqual(dualClauseSnap.remainingPercent ?? -1, 0.0, accuracy: 0.001, "Failed snippet: \(zeroSnippet)")
        }

        // Countdown phrase ("resets in 5 hours") MUST NOT false-trigger an unparseable second 5h window
        let countdownHTML = emptyUsagesShim + "<main class='console-usage'><div>5h remaining 80% · resets in 5 hours</div></main>"
        let countdownSnap = await provider.fetchWebQuota(isWorking: false) { _, script, _ in
            (try? await KimiWebFixturePage(html: countdownHTML, url: consoleURL).evaluate(script)) ?? .transientFailure
        }
        XCTAssertEqual(countdownSnap.remainingPercent ?? -1, 80.0, accuracy: 0.001)

        let helpURL = try XCTUnwrap(URL(string: "https://www.kimi.com/code/console/help"))
        let helpHTML = emptyUsagesShim + "<main class='console-usage'><div>5h remaining 100%</div></main>"
        let helpSnap = await provider.fetchWebQuota(isWorking: false) { _, script, _ in
            (try? await KimiWebFixturePage(html: helpHTML, url: helpURL).evaluate(script)) ?? .transientFailure
        }
        XCTAssertNil(helpSnap.remainingPercent, "/code/console/help subpath MUST NOT scrape documentation percentages")

        // 4. `/code/console` showing visible sign-in button MUST prompt login
        let signInHTML = noNetworkShim + "<main><button style='display:inline-block;padding:8px'>登录</button></main>"
        let signInSnap = await provider.fetchWebQuota(isWorking: false) { _, script, _ in
            (try? await KimiWebFixturePage(html: signInHTML, url: consoleURL).evaluate(script)) ?? .transientFailure
        }
        XCTAssertNil(signInSnap.remainingPercent)
        XCTAssertTrue(signInSnap.requiresWebLogin)
    }

    // MARK: - 7. Product Boundary Metadata

    func testKimiCodeProductBoundaryAndRegistry() {
        XCTAssertEqual(AgentID.kimicode.category, .codingAgent)
        XCTAssertEqual(AgentID.kimicode.displayName, "Kimi Code")
        XCTAssertEqual(AgentID.kimicode.webLoginURL?.absoluteString, "https://www.kimi.com/code/console")
        XCTAssertNotEqual(AgentID.kimi.webLoginURL, AgentID.kimicode.webLoginURL)
        XCTAssertTrue(Set(AgentID.kimi.cookieDomainSuffixes).isDisjoint(with: ["kimi.com"]))
        XCTAssertEqual(AgentID.kimicode.bundleIdentifier, "com.kimi.code.desktop")
        XCTAssertTrue(AgentID.kimicode.matches(bundleIdentifier: "com.kimi.code.desktop"))
        let kimiCodeAppURL = URL(fileURLWithPath: "/Applications/Kimi Code.app")
        XCTAssertTrue(AgentID.kimicode.matchesApplication(at: kimiCodeAppURL, bundleIdentifier: "com.kimi.code.desktop"))
        XCTAssertFalse(AgentID.kimi.matchesApplication(at: kimiCodeAppURL, bundleIdentifier: "com.kimi.code.desktop"))
        XCTAssertTrue(Set(AgentID.kimicode.bundleIdentifiers).isDisjoint(with: Set(AgentID.kimi.bundleIdentifiers)))
        XCTAssertTrue(ProviderRegistry.allProviders().contains { $0.agentID == .kimicode })
    }

    // MARK: - 8. `/coding/v1/me` Domestic Nickname & `user_level_name` (Allegretto) Enrichment

    func testMePayloadParsesDomesticNicknameEmailAndAllegrettoTier() throws {
        // 1) Domestic CN phone-login account: no `email`, returns `nickname` + `user_level_name`
        let domesticMeJSON = """
        {
          "user": {
            "nickname": "Kahlil_CN",
            "user_level_name": "Allegretto"
          }
        }
        """
        let domesticProfile = try XCTUnwrap(KimiCodeProvider.parseMePayload(Data(domesticMeJSON.utf8)))
        XCTAssertNil(domesticProfile.email)
        XCTAssertEqual(domesticProfile.nickname, "Kahlil_CN")
        XCTAssertEqual(domesticProfile.accountLabel, "Kahlil_CN")
        XCTAssertEqual(domesticProfile.planTier, "Kimi Code Allegretto")

        // Combine with `/coding/v1/usages` payload (even if `/usages` includes coarse `LEVEL_ADVANCED`, `/me`'s `Allegretto` MUST win!)
        let usagesJSON = """
        {
          "user": { "membership": { "level": "LEVEL_ADVANCED" } },
          "usage": { "limit": 1000, "used": 200, "remaining": 800, "resetTime": "2026-12-09T00:00:00Z" },
          "limits": [
            {
              "window": { "duration": 5, "timeUnit": "TIME_UNIT_HOUR" },
              "detail": { "limit": 100, "used": 15, "remaining": 85, "resetTime": "2026-12-02T12:00:00Z" }
            }
          ]
        }
        """
        let enrichedSnap = try XCTUnwrap(
            KimiCodeProvider.parseUsagePayload(
                Data(usagesJSON.utf8),
                isWorking: false,
                sourceDescription: "Kimi Code OAuth",
                fallbackEmail: domesticProfile.email,
                fallbackHandle: domesticProfile.nickname,
                fallbackPlanTier: domesticProfile.planTier
            )
        )
        XCTAssertNil(enrichedSnap.accountEmail)
        XCTAssertEqual(enrichedSnap.accountHandle, "Kahlil_CN")
        XCTAssertEqual(enrichedSnap.planTier, "Kimi Code Allegretto")
        XCTAssertEqual(enrichedSnap.compactPlanBadge, "Allegretto")
        XCTAssertEqual(enrichedSnap.displayAccountStatus, "Kahlil_CN")
        XCTAssertTrue(enrichedSnap.hasLiveReading)
        XCTAssertFalse(enrichedSnap.requiresWebLogin)

        // 2) Overseas email account at top-level `/coding/v1/me`
        let overseasMeJSON = """
        {
          "email": "dev@kimi.ai",
          "nickname": "IgnoredWhenEmailPresent",
          "user_level_name": "Moderato"
        }
        """
        let overseasProfile = try XCTUnwrap(KimiCodeProvider.parseMePayload(Data(overseasMeJSON.utf8)))
        XCTAssertEqual(overseasProfile.email, "dev@kimi.ai")
        XCTAssertNil(overseasProfile.nickname)
        XCTAssertEqual(overseasProfile.accountLabel, "dev@kimi.ai")
        XCTAssertEqual(overseasProfile.planTier, "Kimi Code Moderato")

        // 3) Nested `data.user` `/coding/v1/me` envelope
        let nestedDataMeJSON = """
        {
          "data": {
            "user": {
              "nickname": "PhoneUser_CN",
              "user_level_name": "Vivace"
            }
          }
        }
        """
        let nestedProfile = try XCTUnwrap(KimiCodeProvider.parseMePayload(Data(nestedDataMeJSON.utf8)))
        XCTAssertNil(nestedProfile.email)
        XCTAssertEqual(nestedProfile.nickname, "PhoneUser_CN")
        XCTAssertEqual(nestedProfile.planTier, "Kimi Code Vivace")

        // 4) Email-shaped `nickname` without verified `email` MUST stay in `nickname`/`accountHandle` and NEVER pollute `accountEmail`
        let emailShapedNickJSON = #"{"user":{"nickname":"spoof@example.com","user_level_name":"Allegretto"}}"#
        let spoofProfile = try XCTUnwrap(KimiCodeProvider.parseMePayload(Data(emailShapedNickJSON.utf8)))
        XCTAssertNil(spoofProfile.email)
        XCTAssertEqual(spoofProfile.nickname, "spoof@example.com")

        // 5) API-key-only reading without `/me` profile must show connected status instead of "未识别 / 未登录"
        let bareUsagesJSON = """
        {
          "usage": { "limit": 1000, "used": 200, "remaining": 800, "resetTime": "2026-12-09T00:00:00Z" }
        }
        """
        let apiOnlySnap = try XCTUnwrap(
            KimiCodeProvider.parseUsagePayload(
                Data(bareUsagesJSON.utf8),
                isWorking: false,
                sourceDescription: "Kimi Code API"
            )
        )
        XCTAssertNil(apiOnlySnap.accountEmail)
        XCTAssertNil(apiOnlySnap.accountHandle)
        XCTAssertEqual(apiOnlySnap.planTier, "Kimi Code")
        XCTAssertTrue(apiOnlySnap.hasLiveReading)
        XCTAssertEqual(apiOnlySnap.displayAccountStatus, "已连接（Kimi Code API）")
    }
}
