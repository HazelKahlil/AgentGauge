import Foundation
import XCTest
@testable import NousCore

final class ExpandedProvidersAndMonitoringTests: XCTestCase {

    // MARK: - 1. 90-Service Catalog & Strict Domain Isolation

    func testNinetyServiceCatalogCompletenessAndDisjointBundleIDs() {
        XCTAssertEqual(AgentID.allCases.count, 90, "Catalog must cover all 90 AI services & gateways")

        var codingCount = 0
        var modelCount = 0
        var gatewayCount = 0
        var seenBundleIDs: [String: AgentID] = [:]

        for id in AgentID.allCases {
            XCTAssertFalse(id.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(id) missing displayName")
            XCTAssertFalse(id.shortName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "\(id) missing shortName")
            XCTAssertTrue(id.defaultAccentHex.hasPrefix("#") && id.defaultAccentHex.count == 7, "\(id) invalid defaultAccentHex \(id.defaultAccentHex)")

            let provider = ProviderRegistry.provider(for: id)
            XCTAssertEqual(provider.agentID, id, "ProviderRegistry mismatch for \(id)")

            switch id.category {
            case .codingAgent: codingCount += 1
            case .modelVendor: modelCount += 1
            case .apiGateway: gatewayCount += 1
            }

            for bid in id.bundleIdentifiers {
                if let prior = seenBundleIDs[bid] {
                    XCTFail("Duplicate bundleIdentifier \(bid) shared by \(prior.rawValue) and \(id.rawValue)")
                }
                seenBundleIDs[bid] = id
            }
        }

        XCTAssertEqual(codingCount, 37)
        XCTAssertEqual(modelCount, 34)
        XCTAssertEqual(gatewayCount, 19)
    }

    func testStrictCrossProductIsolationAcrossNewSlots() {
        // Consumer Gemini != Antigravity != Gemini CLI
        XCTAssertNotEqual(AgentID.gemini.rawValue, AgentID.geminicli.rawValue)
        XCTAssertTrue(AgentID.gemini.usesWebKitSessionForQuota)
        XCTAssertFalse(AgentID.geminicli.usesWebKitSessionForQuota)
        XCTAssertFalse(AgentID.antigravity.usesWebKitSessionForQuota)

        // Consumer Grok != Grok Bot != Grok CLI
        XCTAssertTrue(AgentID.grok.usesWebKitSessionForQuota)
        XCTAssertFalse(AgentID.grokbot.usesWebKitSessionForQuota)
        XCTAssertFalse(AgentID.grokcli.usesWebKitSessionForQuota)

        // Zhipu CN != Z.ai Intl
        XCTAssertEqual(AgentID.chatglm.siteOptions.isEmpty, true)
        XCTAssertNotEqual(AgentID.chatglm.webLoginURL, AgentID.zai.webLoginURL)

        // SiliconFlow Intl != SiliconFlow CN
        XCTAssertNotEqual(AgentID.siliconflow.webLoginURL, AgentID.siliconflowcn.webLoginURL)

        // Multi-site providers expose at least 2 isolated sites
        for multiSite in [AgentID.minimax, .qoder, .stepfun, .helmcode, .qwen, .kimi] {
            XCTAssertGreaterThanOrEqual(multiSite.siteOptions.count, 2, "\(multiSite) must expose multi-site options")
        }

        // Self-hosted gateways require gatewayURL + API Key
        for gw in [AgentID.sub2api, .newapi, .litellm, .bifrost, .llmproxy] {
            XCTAssertTrue(gw.authKind.requiresGatewayURL, "\(gw) must require gatewayURL")
            XCTAssertTrue(gw.authKind.acceptsAPIKey, "\(gw) must accept API Key")
            XCTAssertEqual(gw.category, .apiGateway)
        }
    }

    // MARK: - 2. Security Vault, Gateway Validator, Redaction, Cookie & LevelDB/Snappy Infra

    func testCredentialStore0600PermissionsAndPerSiteIsolation() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ag-cred-vault-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let fileURL = tmpDir.appendingPathComponent("credentials.json")
        let store = ProviderCredentialStore(fileURL: fileURL)

        store.setAPIKey("sk-global-minimax-key", for: .minimax, siteID: "global")
        store.setAPIKey("sk-china-minimax-key", for: .minimax, siteID: "china")
        store.setSelectedSiteID("china", for: .minimax)
        store.setGatewayURL("https://gw.example.invalid/v1/", for: .litellm)
        store.setManualCookie("session=abc123def456", for: .augment)

        let attrs = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue ?? 0
        XCTAssertEqual(perms & 0o777, 0o600, "Credential vault MUST be written with 0600 permissions")

        // Reload from disk with a fresh instance
        let reloaded = ProviderCredentialStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.selectedSiteID(for: .minimax), "china")
        XCTAssertTrue(reloaded.apiKey(for: .minimax, siteID: "global") == "sk-global-minimax-key", "Site key mismatch (redacted)")
        XCTAssertTrue(reloaded.apiKey(for: .minimax, siteID: "china") == "sk-china-minimax-key", "Site key mismatch (redacted)")
        XCTAssertEqual(reloaded.gatewayURL(for: .litellm), "https://gw.example.invalid/v1/")
        XCTAssertTrue(reloaded.manualCookie(for: .augment) == "session=abc123def456", "Cookie mismatch (redacted)")

        let redactionSecrets = reloaded.allSecretTokensForRedaction()
        XCTAssertTrue(redactionSecrets.contains("sk-global-minimax-key"))
        XCTAssertTrue(redactionSecrets.contains("sk-china-minimax-key"))
        XCTAssertTrue(redactionSecrets.contains("session=abc123def456"))

        reloaded.clearAll(for: .minimax)
        XCTAssertTrue(reloaded.apiKey(for: .minimax, siteID: "global") == nil, "Site key not cleared (redacted)")
        XCTAssertTrue(reloaded.apiKey(for: .minimax, siteID: "china") == nil, "Site key not cleared (redacted)")
    }

    func testGatewayURLValidatorSecurityBoundaries() throws {
        // Public HTTPS normalized & suffix stripped
        let ok = try GatewayURLValidator.normalize("https://proxy.example.invalid/api/v1/usage/", stripSuffixes: ["/v1/usage", "/v1"]).get()
        XCTAssertEqual(ok.absoluteString, "https://proxy.example.invalid/api")

        // Loopback & RFC1918 & .local HTTP allowed
        for allowed in [
            "http://127.0.0.1:4000/v1",
            "http://localhost:8080/",
            "http://10.0.0.5:3000/v1",
            "http://192.168.1.42:8000",
            "http://172.20.1.9:9000",
            "http://100.64.0.1:4000",
            "http://my-mac.local:4000"
        ] {
            if case .failure(let err) = GatewayURLValidator.normalize(allowed) {
                XCTFail("Expected private/local HTTP \(allowed) to succeed, got \(err)")
            }
        }

        // Public plain HTTP MUST be rejected
        if case .success(let u) = GatewayURLValidator.normalize("http://gateway.example.invalid/v1") {
            XCTFail("Public HTTP URL must be rejected, got \(u)")
        }

        // Embedded credentials, query strings, fragments & bad schemes MUST be rejected
        for bad in [
            "https://user:pass@proxy.example.invalid",
            "https://proxy.example.invalid/v1?api_key=secret",
            "https://proxy.example.invalid/v1#frag",
            "ftp://proxy.example.invalid",
            "file:///etc/passwd",
            ""
        ] {
            if case .success(let u) = GatewayURLValidator.normalize(bad) {
                XCTFail("Expected invalid URL \(bad) to fail, got \(u)")
            }
        }
    }

    func testQuotaResponseLogStrictSecretRedaction() async throws {
        let secretKey = "sk-live-supersecret-token-987654321"
        let jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"

        let (_, summary) = await QuotaResponseLog.capture(for: .litellm, extraSecrets: [secretKey]) {
            let url = URL(string: "https://gw.example.invalid/user/info?api_key=leak123&token=\(secretKey)&safe=1")!
            let rawBody = """
            {"access_token":"tok_abc123456","email":"alice@example.invalid","jwt":"\(jwt)","note":"Bearer \(secretKey)"}
            """
            QuotaResponseLog.current?.recordHTTP(
                method: "GET",
                url: url,
                statusCode: 401,
                durationMs: 42,
                contentType: "application/json",
                body: Data(rawBody.utf8),
                note: "Authorization: Bearer \(secretKey)"
            )
        }

        let report = summary.redactedReportText
        XCTAssertFalse(report.contains(secretKey), "Raw secret MUST be redacted")
        XCTAssertFalse(report.contains("leak123"), "Query api_key MUST be redacted")
        XCTAssertFalse(report.contains("tok_abc123456"), "JSON access_token MUST be redacted")
        XCTAssertFalse(report.contains("alice@example.invalid"), "Email MUST be redacted")
        XCTAssertFalse(report.contains("SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c"), "JWT signature MUST be redacted")
        XCTAssertTrue(report.contains("safe=1"), "Non-sensitive query parameter should be preserved")
    }

    func testChromiumLocalStorageReaderWALAndSnappyDecompression() throws {
        // 1. Snappy decompression test: literal "hello " + copy back-reference (offset 6, len 6) => "hello hello "
        var snappy = Data()
        snappy.append(12) // uncompressed length = 12
        snappy.append(UInt8((6 - 1) << 2)) // literal len 6 (tag=0)
        snappy.append(contentsOf: Array("hello ".utf8))
        // Copy-1 tag: (len - 4) << 2 | 1, followed by 1-byte offset; len=6 => (2 << 2) | 1 = 9, offset = 6
        snappy.append(9)
        snappy.append(6)
        let decompressed = ChromiumLocalStorageReader.snappyDecompress(snappy)
        XCTAssertEqual(decompressed.flatMap { String(data: $0, encoding: .utf8) }, "hello hello ")

        // 2. Synthetic LevelDB WAL `.log` with Chromium origin prefix `_https://app.devin.ai\0\1<key>` -> `\1<value>`
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ag-ldb-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)

        func encodeVarint(_ value: Int) -> Data {
            var v = UInt64(value)
            var out = Data()
            while true {
                if (v & ~0x7F) == 0 {
                    out.append(UInt8(v))
                    break
                }
                out.append(UInt8((v & 0x7F) | 0x80))
                v >>= 7
            }
            return out
        }

        // WriteBatch header: 8-byte seq (1) + 4-byte count (1)
        var batch = Data()
        var seq: UInt64 = 1
        var count: UInt32 = 1
        withUnsafeBytes(of: &seq) { batch.append(contentsOf: $0) }
        withUnsafeBytes(of: &count) { batch.append(contentsOf: $0) }

        var key = Data("_https://app.devin.ai".utf8)
        key.append(contentsOf: [0x00, 0x01])
        key.append(contentsOf: "auth_state".utf8)
        var val = Data([0x01])
        val.append(contentsOf: #"{"token":"devin_tok_999","org":"acme"}"#.utf8)

        batch.append(0x01) // kTypeValue
        batch.append(encodeVarint(key.count))
        batch.append(key)
        batch.append(encodeVarint(val.count))
        batch.append(val)

        // WAL Full record (type = 1): 4-byte crc (ignored by reader) + 2-byte LE len + 1-byte type + payload
        var wal = Data([0, 0, 0, 0])
        var len16 = UInt16(batch.count).littleEndian
        withUnsafeBytes(of: &len16) { wal.append(contentsOf: $0) }
        wal.append(0x01) // FULL record
        wal.append(batch)

        try wal.write(to: tmpDir.appendingPathComponent("000003.log"))
        let entries = ChromiumLocalStorageReader.readDirectory(tmpDir, origin: "https://app.devin.ai")
        XCTAssertEqual(entries["auth_state"]?.value, #"{"token":"devin_tok_999","org":"acme"}"#)
    }

    func testBrowserCookieHeaderRFC6265Filtering() {
        let records: [ImportedCookieRecord] = [
            ImportedCookieRecord(domain: ".example.com", path: "/", name: "session_id", value: "tok1", expiresAt: nil, isSecure: true, isHTTPOnly: true),
            ImportedCookieRecord(domain: ".example.com", path: "/", name: "_ga", value: "analytics", expiresAt: nil, isSecure: false, isHTTPOnly: false),
            ImportedCookieRecord(domain: ".example.com", path: "/admin", name: "admin_only", value: "secret", expiresAt: nil, isSecure: true, isHTTPOnly: true),
            ImportedCookieRecord(domain: ".example.com", path: "/", name: "secure_only", value: "s", expiresAt: nil, isSecure: true, isHTTPOnly: true)
        ]

        let httpsHeader = BrowserCookieImporter.formatCookieHeader(
            BrowserCookieImporter.filterCookiesForRequest(
                records,
                url: URL(string: "https://app.example.com/api/usage")!,
                filterNames: nil
            )
        )
        XCTAssertTrue(httpsHeader.contains("session_id=tok1"))
        XCTAssertTrue(httpsHeader.contains("secure_only=s"))
        XCTAssertFalse(httpsHeader.contains("_ga="), "Analytics cookies must be stripped")
        XCTAssertFalse(httpsHeader.contains("admin_only="), "Non-matching path cookie must be excluded")

        let httpFiltered = BrowserCookieImporter.filterCookiesForRequest(
            records,
            url: URL(string: "http://app.example.com/api/usage")!,
            filterNames: nil
        )
        XCTAssertTrue(httpFiltered.isEmpty, "Secure cookies must never be sent over plain HTTP")
    }

    // MARK: - 3. Dedicated Protocol & Local CLI Providers

    func testKiroACPParser() throws {
        let payload: [String: Any] = [
            "email": "dev@example.invalid",
            "planName": "Kiro Pro",
            "nextDateReset": 1_800_000_000,
            "usageBreakdownList": [
                [
                    "displayName": "Credits",
                    "usageLimitWithPrecision": 500.0,
                    "currentUsageWithPrecision": 125.0
                ]
            ]
        ]
        let snap = try XCTUnwrap(KiroProvider.parseUsageResponse(payload, isWorking: true))
        XCTAssertEqual(snap.agentID, .kiro)
        XCTAssertEqual(snap.remainingPercent ?? -1, 75.0, accuracy: 0.01)
        XCTAssertEqual(snap.creditsRemaining, 375)
        XCTAssertEqual(snap.creditsTotal, 500)
        XCTAssertEqual(snap.planTier, "Kiro Pro")
        XCTAssertEqual(snap.accountEmail, "dev@example.invalid")
        XCTAssertTrue(snap.isWorking)
    }

    func testVolcengineSigV4AndUsageParser() throws {
        let pair = try XCTUnwrap(VolcengineProvider.parseKeyPair("AKLTtest123:SKtest456"))
        XCTAssertEqual(pair.ak, "AKLTtest123")
        XCTAssertEqual(pair.sk, "SKtest456")

        let endpoint = URL(string: "https://open.volcengineapi.com/")!
        let signed = VolcengineSigV4Signer.signedRequest(
            endpoint: endpoint,
            action: "GetCodingPlanUsage",
            version: "2024-01-01",
            region: "cn-beijing",
            service: "ark",
            accessKeyID: pair.ak,
            secretAccessKey: pair.sk,
            body: Data("{}".utf8),
            now: Date(timeIntervalSince1970: 1_770_000_000)
        )
        let auth = try XCTUnwrap(signed.value(forHTTPHeaderField: "Authorization"))
        XCTAssertTrue(auth.hasPrefix("HMAC-SHA256 Credential=AKLTtest123/"))
        XCTAssertTrue(auth.contains("/cn-beijing/ark/request"))
        XCTAssertNotNil(signed.value(forHTTPHeaderField: "X-Content-Sha256"))
        XCTAssertNotNil(signed.value(forHTTPHeaderField: "X-Date"))

        let payload: [String: Any] = [
            "Result": [
                "PlanName": "方舟 Coding Plan Pro",
                "FiveHourUsage": ["Used": 40, "Limit": 100, "ResetAt": 1_800_000_000],
                "WeeklyUsage": ["Used": 80, "Limit": 100, "ResetAt": 1_800_500_000]
            ]
        ]
        let snap = try XCTUnwrap(VolcengineProvider.parseUsagePayload(payload, sourceDescription: "火山方舟 API"))
        XCTAssertEqual(snap.remainingPercent ?? -1, 20.0, accuracy: 0.01, "Bottleneck min(60%, 20%) = 20%")
        XCTAssertEqual(snap.windows.count, 2)
    }

    func testZhipuAndZaiIsolationAndMiniMaxRemains() {
        let zhipuJSON = Data("""
        {
          "code": 200,
          "success": true,
          "data": {
            "level": "Pro",
            "limits": [
              {"type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 22, "nextResetTime": 1800000000000},
              {"type": "TOKENS_LIMIT", "unit": 6, "number": 1, "percentage": 55, "nextResetTime": 1800500000000}
            ]
          }
        }
        """.utf8)
        let zhipuSnap = ZhipuAndZaiProvider.parseQuotaResponse(zhipuJSON, agentID: .chatglm)
        XCTAssertEqual(zhipuSnap.agentID, .chatglm)
        XCTAssertEqual(zhipuSnap.remainingPercent ?? -1, 45.0, accuracy: 0.01)

        let zaiAuthErr = Data(#"{"code":1001,"success":false,"msg":"invalid token"}"#.utf8)
        let zaiSnap = ZhipuAndZaiProvider.parseQuotaResponse(zaiAuthErr, agentID: .zai)
        XCTAssertNil(zaiSnap.remainingPercent)
        XCTAssertNotNil(zaiSnap.errorMessage)

        let minimaxJSON = Data("""
        {
          "base_resp": {"status_code": 0, "status_msg": "success"},
          "model_remains": [
            {"model_name": "MiniMax-M2", "current_interval_total_count": 300, "current_interval_usage_count": 120, "remains_time": 3600000},
            {"model_name": "Unused-Lane", "current_interval_total_count": 0, "current_interval_usage_count": 0}
          ]
        }
        """.utf8)
        let mmSnap = MiniMaxProvider.parseRemainsResponse(minimaxJSON, siteLabel: "MiniMax 国际站")
        XCTAssertEqual(mmSnap.agentID, .minimax)
        XCTAssertEqual(mmSnap.remainingPercent ?? -1, 40.0, accuracy: 0.01)
        XCTAssertEqual(mmSnap.windows.count, 1)
    }

    func testDevinAndWindsurfProtobufParsers() throws {
        let cred = try XCTUnwrap(DevinProvider.Credential(pasted: "tok_devin_123456\nhttps://app.devin.ai/org/my-team"))
        XCTAssertEqual(cred.token, "tok_devin_123456")
        XCTAssertEqual(cred.orgPath, "org/my-team")

        let devinJSON: [String: Any] = [
            "planName": "Devin Team",
            "dailyRemainingPercent": 75.0,
            "weeklyRemainingPercent": 90.0,
            "dailyResetAtUnix": 1_800_000_000,
            "overageBalanceMicros": 5_000_000
        ]
        let dSnap = try XCTUnwrap(DevinProvider.parsePlanJSON(devinJSON, source: "Devin API"))
        XCTAssertEqual(dSnap.remainingPercent ?? -1, 75.0, accuracy: 0.01)
        XCTAssertEqual(dSnap.planTier, "Devin Team")
        XCTAssertEqual(dSnap.windows.count, 2)

        // Build authentic Windsurf GetPlanStatus protobuf:
        // outer field 1 (planStatus):
        //   field 1 (planInfo): field 2 (string planName) = "Pro"
        //   field 14 (varint dailyRemainingPercent) = 80
        //   field 15 (varint weeklyRemainingPercent) = 90
        //   field 17 (varint dailyResetEpoch) = 1800000000
        func pbVarint(_ n: UInt64) -> Data {
            var v = n
            var out = Data()
            while true {
                if (v & ~0x7F) == 0 { out.append(UInt8(v)); break }
                out.append(UInt8((v & 0x7F) | 0x80))
                v >>= 7
            }
            return out
        }
        var planInfo = Data()
        let pname = Data("Pro".utf8)
        planInfo.append(contentsOf: pbVarint((2 << 3) | 2))
        planInfo.append(contentsOf: pbVarint(UInt64(pname.count)))
        planInfo.append(pname)

        var planStatus = Data()
        planStatus.append(contentsOf: pbVarint((1 << 3) | 2))
        planStatus.append(contentsOf: pbVarint(UInt64(planInfo.count)))
        planStatus.append(planInfo)
        planStatus.append(contentsOf: pbVarint((14 << 3) | 0))
        planStatus.append(contentsOf: pbVarint(80))
        planStatus.append(contentsOf: pbVarint((15 << 3) | 0))
        planStatus.append(contentsOf: pbVarint(90))
        planStatus.append(contentsOf: pbVarint((17 << 3) | 0))
        planStatus.append(contentsOf: pbVarint(1_800_000_000))

        var outer = Data()
        outer.append(contentsOf: pbVarint((1 << 3) | 2))
        outer.append(contentsOf: pbVarint(UInt64(planStatus.count)))
        outer.append(planStatus)

        let wSnap = try XCTUnwrap(WindsurfBrowserStorageClient.parsePlanStatusProtobuf(outer))
        XCTAssertEqual(wSnap.agentID, .windsurf)
        XCTAssertEqual(wSnap.remainingPercent ?? -1, 80.0, accuracy: 0.01)
        XCTAssertEqual(wSnap.planTier, "Windsurf Pro")
        XCTAssertEqual(wSnap.windows.count, 2)
    }

    func testQoderStepFunXiaomiAndLocalCLIProtocolParsers() throws {
        // Qoder: personal + team pools kept separate
        let qoderJSON = Data("""
        {
          "data": {
            "planName": "Qoder Pro",
            "personal": {"totalCredits": 1000, "usedCredits": 250},
            "team": {"totalCredits": 5000, "usedCredits": 1000}
          }
        }
        """.utf8)
        let qSnap = try XCTUnwrap(QoderProvider.parseCreditsResponse(qoderJSON))
        XCTAssertEqual(qSnap.windows.count, 2)
        XCTAssertEqual(qSnap.remainingPercent ?? -1, 75.0, accuracy: 0.01)

        // StepFun
        let stepSnap = try XCTUnwrap(StepFunProvider.parseStepPlanResponses(
            rateLimit: ["rateLimits": [
                ["windowType": "5h", "used": 20, "limit": 100],
                ["windowType": "weekly", "used": 50, "limit": 100]
            ]],
            status: ["planName": "Step Plan Pro"],
            sourceLabel: "阶跃星辰国内站"
        ))
        XCTAssertEqual(stepSnap.remainingPercent ?? -1, 50.0, accuracy: 0.01)
        XCTAssertEqual(stepSnap.planTier, "Step Plan Pro")

        // Xiaomi MiMo (nested data.monthUsage + prepaid balance subtitle)
        let mimoSnap = try XCTUnwrap(XiaomiMiMoProvider.parseResponses(
            detail: ["data": ["planName": "MiMo Plus", "expired": false]],
            usage: ["data": ["monthUsage": ["used": 30, "limit": 100]]],
            balance: ["data": ["availableBalance": 12.5]]
        ))
        XCTAssertEqual(mimoSnap.remainingPercent ?? -1, 70.0, accuracy: 0.01)
        XCTAssertEqual(mimoSnap.subtitle?.contains("¥12.50"), true)

        // Gemini CLI: OAuth expiry & min per-model bucket
        let futureMs = (Date().timeIntervalSince1970 + 3600) * 1000
        let oauthGood = Data(#"{"access_token":"ya29.valid","expiry_date":\#(Int(futureMs))}"#.utf8)
        XCTAssertEqual(try GeminiCLIProvider.extractAccessToken(from: oauthGood).get(), "ya29.valid")
        let oauthExpired = Data(#"{"access_token":"ya29.old","expiry_date":1000000}"#.utf8)
        if case .success = GeminiCLIProvider.extractAccessToken(from: oauthExpired) {
            XCTFail("Expired Gemini CLI OAuth token must fail")
        }
        let gcliQuota = Data("""
        {"buckets":[
          {"modelId":"gemini-2.5-pro","remainingFraction":0.42,"resetTime":"2027-01-01T00:00:00Z"},
          {"modelId":"gemini-2.5-flash","remainingFraction":0.88,"resetTime":"2027-01-01T00:00:00Z"}
        ]}
        """.utf8)
        let gcliSnap = GeminiCLIProvider.parseQuotaResponse(gcliQuota, planTier: "Gemini Code Assist")
        XCTAssertEqual(gcliSnap.agentID, .geminicli)
        XCTAssertEqual(gcliSnap.remainingPercent ?? -1, 42.0, accuracy: 0.01)

        // Grok CLI: omitted creditUsagePercent = 0% used (100% remaining)
        let grokZero = Data(#"{"subscription":{"status":"ACTIVE","tier":"SuperGrok"}}"#.utf8)
        let grokSnap = GrokCLIProvider.parseBillingResponse(grokZero)
        XCTAssertEqual(grokSnap.agentID, .grokcli)
        XCTAssertEqual(grokSnap.remainingPercent ?? -1, 100.0, accuracy: 0.01)

        // JetBrains AI XML + ISO8601 duration
        XCTAssertEqual(JetBrainsAIProvider.parseISO8601DurationSeconds("P30D"), 30 * 86_400)
        XCTAssertEqual(JetBrainsAIProvider.parseISO8601DurationSeconds("PT5H30M"), 5 * 3600 + 1800)
        let jbXML = """
        <application>
          <component name="AIAssistantQuotaManager2">
            <option name="quotaInfo" value="{&quot;type&quot;:&quot;Pro&quot;,&quot;maximum&quot;:1000,&quot;current&quot;:200,&quot;until&quot;:&quot;2027-02-01T00:00:00Z&quot;}" />
            <option name="nextRefill" value="{&quot;tariff&quot;:{&quot;duration&quot;:&quot;P30D&quot;}}" />
          </component>
        </application>
        """
        let jbSnap = try XCTUnwrap(JetBrainsAIProvider.parseQuotaXML(Data(jbXML.utf8), agentID: .intellij))
        XCTAssertEqual(jbSnap.remainingPercent ?? -1, 80.0, accuracy: 0.01)
        XCTAssertEqual(jbSnap.windows.first?.windowSeconds, 30 * 86_400)
        XCTAssertEqual(jbSnap.windows.first?.reportsLength, false, "Monthly 30-day cycle suppresses short-window burn-rate alerts")

        // OpenCode Go, Ollama Cloud HTML, Alibaba Token Plan (double-encoded Bailian JSON), DimAgent
        let ocgSnap = try XCTUnwrap(OpenCodeGoProvider.parseUsageResponse(
            Data(#"{"five_hour":{"used":25,"limit":100},"weekly":{"used":10,"limit":100}}"#.utf8),
            source: "OpenCode Go"
        ))
        XCTAssertEqual(ocgSnap.remainingPercent ?? -1, 75.0, accuracy: 0.01)

        let ollamaSnap = OllamaCloudProvider.parseSettingsHTML("<div>Session usage 35% used · resets in 3h · Weekly usage 12% used</div>")
        XCTAssertEqual(ollamaSnap.remainingPercent ?? -1, 65.0, accuracy: 0.01)

        let blSnap = try XCTUnwrap(AlibabaTokenPlanProvider.parseCLIOutput(
            Data(#"{"body":"{\"per5HourPercentage\":0.25,\"per1WeekPercentage\":0.10}"}"#.utf8)
        ))
        XCTAssertEqual(blSnap.remainingPercent ?? -1, 75.0, accuracy: 0.01)

        let dimSnap = DimAgentProvider.parseCLIOutput(
            Data("""
            {"subscription":{"product":{"name":"Dim Pro"}},"credits":{"subscription_bucket":{"status":"active","total_units":100,"used_units":40,"expires_at":"2027-02-01T00:00:00Z"}}}
            """.utf8)
        )
        XCTAssertEqual(dimSnap.remainingPercent ?? -1, 60.0, accuracy: 0.01)
        XCTAssertEqual(dimSnap.planTier, "Dim Pro")
    }

    func testSelfHostedGatewaysAndV2EXParsers() {
        // sub2api
        let s2 = Sub2APIProvider.parseUsageResponse(Data("""
        {"planName":"Enterprise","balance":25.5,"rate_limits":[{"label":"5h","used":30,"limit":100,"windowSeconds":18000}]}
        """.utf8))
        XCTAssertEqual(s2.remainingPercent ?? -1, 70.0, accuracy: 0.01)

        // New API (cents -> USD)
        let na = NewAPIProvider.parseBilling(
            subscriptionData: Data(#"{"hard_limit_usd":100.0,"has_payment_method":true}"#.utf8),
            usageData: Data(#"{"total_usage":2500.0}"#.utf8) // 2500 cents = $25
        )
        XCTAssertEqual(na.remainingPercent ?? -1, 75.0, accuracy: 0.01)

        // LiteLLM duration parser
        let dur = LiteLLMProvider.parseLiteLLMDuration("30d")
        XCTAssertEqual(dur.seconds, 30 * 86_400)
        XCTAssertTrue(dur.reportsLength)
        let badDur = LiteLLMProvider.parseLiteLLMDuration("invalid")
        XCTAssertNil(badDur.seconds)
        XCTAssertFalse(badDur.reportsLength)

        // Bifrost (budgets array + override cycles)
        let bf = BifrostProvider.parseQuotaResponse(Data("""
        {"budgets":[{"max_limit":40.0,"override_amount":10.0,"override_mode":"cycles","override_cycles_remaining":2,"current_usage":10.0,"reset_duration":"1d"}]}
        """.utf8))
        XCTAssertEqual(bf.remainingPercent ?? -1, 80.0, accuracy: 0.01)

        // LLM Proxy (providers -> quota_groups)
        let lp = LLMProxyProvider.parseQuotaStats(Data("""
        {"providers":{"openai":{"quota_groups":{"default":{"remaining_percent":60.0}}}}}
        """.utf8))
        XCTAssertEqual(lp.remainingPercent ?? -1, 60.0, accuracy: 0.01)

        // V2EX AI (active window + inactive window guard)
        let v2 = V2EXProvider.parseQuotaResponse(Data("""
        {"result":{"tier":"Pro","five_hour":{"active":true,"used":15,"limit":100,"reset_at":1800000000},"weekly":{"active":false,"used":0,"limit":500}}}
        """.utf8))
        XCTAssertEqual(v2.remainingPercent ?? -1, 85.0, accuracy: 0.01)
        XCTAssertEqual(v2.windows.last?.remainingPercent ?? -1, 100.0, accuracy: 0.01)
        XCTAssertEqual(v2.windows.last?.reportsLength, false, "Inactive V2EX window must not trigger burn-rate forecast")
    }

    // MARK: - 4. Representative Profiled Subscription, Balance & Cookie Parsers

    func testProfiledSubscriptionBalanceAndCookieParsers() throws {
        // Subscription API parsers
        let cline = APIKeySubscriptionProvider.parseClinePass(Data("""
        {"success":true,"data":{"limits":[{"type":"five_hour","percentUsed":25.0,"resetsAt":"2027-01-01T00:00:00Z"}]}}
        """.utf8))
        XCTAssertEqual(cline.remainingPercent ?? -1, 75.0, accuracy: 0.01)

        let eleven = APIKeySubscriptionProvider.parseElevenLabs(Data(#"{"tier":"creator","character_count":20000,"character_limit":100000,"next_character_count_reset_unix":1800000000}"#.utf8))
        XCTAssertEqual(eleven.remainingPercent ?? -1, 80.0, accuracy: 0.01)

        let warp = APIKeySubscriptionProvider.parseWarp(Data(#"{"data":{"user":{"user":{"requestLimitInfo":{"requestsUsedSinceLastRefresh":30,"requestLimit":150,"isUnlimited":false}}}}}"#.utf8))
        XCTAssertEqual(warp.remainingPercent ?? -1, 80.0, accuracy: 0.01)

        let synth = APIKeySubscriptionProvider.parseSynthetic(Data(#"{"rollingFiveHourLimit":{"max":100,"remaining":80,"limited":false}}"#.utf8))
        XCTAssertEqual(synth.remainingPercent ?? -1, 80.0, accuracy: 0.01)

        let hf = APIKeySubscriptionProvider.parseHuggingFace(Data(#"{"base":300,"current":240,"resetsAt":"2027-01-01T00:00:00Z"}"#.utf8))
        XCTAssertEqual(hf.remainingPercent ?? -1, 80.0, accuracy: 0.01)

        // Balance API parsers (DeepInfra negative Stripe ledger + recent, xAI team:key, SiliconFlow CN picoyuan 1e-12, Hyper HC)
        let di = APIBalanceProvider.parseDeepInfra(Data(#"{"stripe_balance":-20.0,"recent":4.50}"#.utf8))
        XCTAssertEqual(di.balanceDisplay, "$15.50")

        let xaiCred = try XCTUnwrap(APIBalanceProvider.parseXAICredential("team_abc:xai-secret-key"))
        XCTAssertEqual(xaiCred.team, "team_abc")
        XCTAssertEqual(xaiCred.key, "xai-secret-key")
        let xaiSnap = APIBalanceProvider.parseXAIAPI(Data(#"{"total":{"val":-1250}}"#.utf8))
        XCTAssertEqual(xaiSnap.balanceDisplay, "$12.50")

        let sfCN = APIBalanceProvider.parseSiliconFlowChinaPeek(Data("""
        {"code":20000,"data":{"financialInfo":{"balance":"42500000000000"}}}
        """.utf8))
        XCTAssertEqual(sfCN.balanceDisplay, "¥42.50", "SiliconFlow CN picoyuan (1e-12) must scale accurately")

        let hyper = APIBalanceProvider.parseHyper(Data(#"{"balance":18.75}"#.utf8))
        XCTAssertEqual(hyper.balanceDisplay, "18.75 HC")

        let vercel = APIBalanceProvider.parseVercelAIGateway(Data(#"{"balance":32.0,"total_used":8.0}"#.utf8))
        XCTAssertEqual(vercel.balanceDisplay, "$32.00")

        // Browser-cookie direct API parsers
        let aug = BrowserSessionAPIProvider.parseAugment(
            creditsData: Data(#"{"usageUnitsAvailable":400,"usageUnitsConsumedThisBillingCycle":100}"#.utf8),
            subscriptionData: Data(#"{"planName":"Developer"}"#.utf8)
        )
        XCTAssertEqual(aug.remainingPercent ?? -1, 75.0, accuracy: 0.01)

        let zed = BrowserSessionAPIProvider.parseZed(Data(#"{"current_usage":{"edit_predictions":{"used":125,"limit":500}}}"#.utf8))
        XCTAssertEqual(zed.remainingPercent ?? -1, 75.0, accuracy: 0.01)

        let ray = BrowserSessionAPIProvider.parseRaycastAI(Data(#"{"remaining_balance_credits":35,"total_balance_credits":50,"funding_subscription":{"tier":"pro"}}"#.utf8))
        XCTAssertEqual(ray.remainingPercent ?? -1, 70.0, accuracy: 0.01)

        let t3 = BrowserSessionAPIProvider.parseT3Chat(Data(#"{"usageFourHourPercentage":50,"usageMonthPercentage":20}"#.utf8))
        XCTAssertEqual(t3.remainingPercent ?? -1, 50.0, accuracy: 0.01)
    }

    // MARK: - 5. Burn-Rate Forecast, 44 Official Status Feeds (12 Platforms), Alerts & JSON CLI

    func testQuotaBurnRateForecastGatesAndMath() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // 1. Window with reportsLength == false MUST return nil
        let noLength = QuotaWindow(
            label: "5h",
            remainingPercent: 40,
            resetsAt: now.addingTimeInterval(3 * 3600),
            windowSeconds: 5 * 3600,
            reportsLength: false
        )
        XCTAssertNil(QuotaBurnRate.forecast(for: noLength, now: now))

        // 2. Elapsed < 3% MUST return nil (avoids wild early extrapolation)
        let tooEarly = QuotaWindow(
            label: "5h",
            remainingPercent: 80,
            resetsAt: now.addingTimeInterval(5 * 3600 - 100), // 100s / 18000s = 0.55%
            windowSeconds: 5 * 3600,
            reportsLength: true
        )
        XCTAssertNil(QuotaBurnRate.forecast(for: tooEarly, now: now))

        // 3. Slow burn that finishes AFTER reset MUST return nil
        let safePace = QuotaWindow(
            label: "5h",
            remainingPercent: 80, // used 20% in 50% of window -> projects 40% total
            resetsAt: now.addingTimeInterval(2.5 * 3600),
            windowSeconds: 5 * 3600,
            reportsLength: true
        )
        XCTAssertNil(QuotaBurnRate.forecast(for: safePace, now: now))

        // 4. Fast burn: 1h elapsed out of 5h (20% elapsed), 50% used -> 50% remaining will exhaust in 1h (before 4h reset)
        let fastBurn = QuotaWindow(
            label: "5h",
            remainingPercent: 50,
            resetsAt: now.addingTimeInterval(4 * 3600),
            windowSeconds: 5 * 3600,
            reportsLength: true
        )
        let forecast = try XCTUnwrap(QuotaBurnRate.forecast(for: fastBurn, now: now))
        XCTAssertEqual(forecast.timeToExhaustion, 3600, accuracy: 1.0)
        XCTAssertTrue(forecast.isImminent)
        XCTAssertFalse(forecast.formattedSummary.isEmpty)
    }

    func testServiceStatusMonitorAll44FeedsAndAll12PlatformParsers() throws {
        // Verify >= 44 supported official status pages and feed deduplication
        let supported = ServiceStatusMonitor.supportedAgents
        XCTAssertGreaterThanOrEqual(supported.count, 44, "Must monitor at least 44 official service status pages")

        let uniqueFeeds = Set(supported.compactMap { ServiceStatusMonitor.definition(for: $0)?.feed })
        XCTAssertLessThan(uniqueFeeds.count, supported.count, "Shared status feeds (e.g. OpenAI, Anthropic, Google Cloud) must deduplicate requests")

        // 1. Statuspage
        let sp = try XCTUnwrap(ServiceStatusMonitor.parseStatuspage(Data(#"{"components":[{"id":"1","name":"API","status":"degraded_performance"}]}"#.utf8)))
        XCTAssertEqual(sp.first?.state, .degraded)

        // 2. incident.io
        let inc = try XCTUnwrap(ServiceStatusMonitor.parseIncidentIO(Data("""
        {"summary":{"structure":{"items":[{"component":{"id":"c1","name":"ChatGPT"}}]},"ongoing_incidents":[{"affected_components":[{"component_id":"c1","status":"major_outage"}]}]}}
        """.utf8)))
        XCTAssertEqual(inc.first?.state, .majorOutage)

        // 3. Flashcat HTML (`__NEXT_DATA__`)
        let fc = try XCTUnwrap(ServiceStatusMonitor.parseFlashcat(Data(#"<html><body><script id="__NEXT_DATA__">{"props":{"components":[{"id":"ds-api","name":"DeepSeek API","status":"operational"}]}}</script></body></html>"#.utf8)))
        XCTAssertFalse(fc.isEmpty)

        // 4. Better Stack (`/index.json`)
        let bs = try XCTUnwrap(ServiceStatusMonitor.parseBetterStack(Data("""
        {"included":[{"type":"status_page_resource","id":"1","attributes":{"public_name":"Inference","status":"degraded"}}]}
        """.utf8)))
        XCTAssertEqual(bs.first?.state, .degraded)

        // 5. Instatus
        let ins = try XCTUnwrap(ServiceStatusMonitor.parseInstatus(Data(#"{"page":{"status":"UNDERMAINTENANCE"},"components":[{"id":"1","name":"Web","status":"UNDERMAINTENANCE"}]}"#.utf8)))
        XCTAssertEqual(ins.first?.state, .maintenance)

        // 6. Upptime
        let up = try XCTUnwrap(ServiceStatusMonitor.parseUpptime(Data(#"[{"slug":"api","name":"API","status":"down"}]"#.utf8)))
        XCTAssertEqual(up.first?.state, .majorOutage)

        // 7. Gatus
        let ga = try XCTUnwrap(ServiceStatusMonitor.parseGatus(Data(#"[{"name":"API","group":"Core","results":[{"success":false}]}]"#.utf8)))
        XCTAssertEqual(ga.first?.state, .majorOutage)

        // 8. UptimeRobot
        let ur = try XCTUnwrap(ServiceStatusMonitor.parseUptimeRobot(Data(#"{"psp":{"monitors":[{"id":1,"name":"Gateway","statusClass":"danger"}]}}"#.utf8)))
        XCTAssertEqual(ur.first?.state, .majorOutage)

        // 9. OpenCode
        let oc = try XCTUnwrap(ServiceStatusMonitor.parseOpenCode(Data(#"{"status":"degraded","components":[{"name":"Go","status":"degraded"}]}"#.utf8)))
        XCTAssertEqual(oc.first?.state, .degraded)

        // 10. DeepInfra
        let di = try XCTUnwrap(ServiceStatusMonitor.parseDeepInfra(Data(#"{"status":"ok","services":[{"name":"API","status":"operational"}]}"#.utf8)))
        XCTAssertEqual(di.first?.state, .operational)

        // 11. IBM Bob
        let ibm = try XCTUnwrap(ServiceStatusMonitor.parseIBMBob(Data(#"{"status":"operational","components":[{"name":"Bob","status":"operational"}]}"#.utf8)))
        XCTAssertEqual(ibm.first?.state, .operational)

        // 12. Google Cloud active incident filtered by product ID
        let gc = try XCTUnwrap(ServiceStatusMonitor.parseGoogleCloud(
            Data(#"[{"id":"inc1","affected_products":[{"id":"gemini-api"}],"severity":"high","end":null}]"#.utf8),
            productID: "gemini-api",
            productName: "Gemini API"
        ))
        XCTAssertEqual(gc.first?.state, .majorOutage)
    }

    func testQuotaAlertEngineDefaultOffDedupResetAndOutage() {
        var engine = QuotaAlertEngine()

        // Default settings MUST be OFF (opt-in)
        let defaultSettings = QuotaAlertSettings()
        XCTAssertFalse(defaultSettings.enabled)

        let reset1 = Date(timeIntervalSince1970: 1_800_000_000)
        let lowSnap = QuotaSnapshot(agentID: .claude, remainingPercent: 12, resetsAt: reset1, sourceDescription: "test")
        XCTAssertTrue(engine.evaluateSnapshot(lowSnap, settings: defaultSettings).isEmpty, "Alerts must not fire when disabled")

        var onSettings = QuotaAlertSettings(enabled: true, lowRemainingThresholdPercent: 20)
        onSettings.notifyLowQuota = true
        onSettings.notifyExhausted = true
        onSettings.notifyResetRecovery = true
        onSettings.notifyConsecutiveFailures = true
        onSettings.notifyServiceOutage = true

        // Low quota fires ONCE per cycle
        let e1 = engine.evaluateSnapshot(lowSnap, settings: onSettings)
        XCTAssertEqual(e1.map(\.kind), [.lowQuota])
        let e2 = engine.evaluateSnapshot(lowSnap, settings: onSettings)
        XCTAssertTrue(e2.isEmpty, "Duplicate low-quota alert in same cycle must be suppressed")

        // Reset recovery fires when quota rebounds >= 50%
        let fullSnap = QuotaSnapshot(agentID: .claude, remainingPercent: 100, resetsAt: reset1.addingTimeInterval(18_000), sourceDescription: "test")
        let e3 = engine.evaluateSnapshot(fullSnap, settings: onSettings)
        XCTAssertEqual(e3.map(\.kind), [.resetRecovered])

        // 3 consecutive failures trigger once
        let failSnap = QuotaSnapshot(agentID: .codex, remainingPercent: nil, sourceDescription: "test", errorMessage: "network error")
        XCTAssertTrue(engine.evaluateSnapshot(failSnap, settings: onSettings).isEmpty)
        XCTAssertTrue(engine.evaluateSnapshot(failSnap, settings: onSettings).isEmpty)
        let eFail3 = engine.evaluateSnapshot(failSnap, settings: onSettings)
        XCTAssertEqual(eFail3.map(\.kind), [.consecutiveFailures])
        XCTAssertTrue(engine.evaluateSnapshot(failSnap, settings: onSettings).isEmpty, "4th consecutive failure must not spam")

        // Outage alert dedups until resolved
        let outage = ServiceHealthReport(
            agentID: .openaiapi,
            company: "OpenAI",
            statusPageURL: URL(string: "https://status.openai.com")!,
            state: .majorOutage,
            components: [ServiceStatusComponent(id: "api", name: "API", state: .majorOutage)],
            affectedNotifyingComponents: [ServiceStatusComponent(id: "api", name: "API", state: .majorOutage)],
            checkedAt: Date()
        )
        XCTAssertEqual(engine.evaluateServiceHealth(outage, settings: onSettings).map(\.kind), [.serviceOutage])
        XCTAssertTrue(engine.evaluateServiceHealth(outage, settings: onSettings).isEmpty)
    }

    func testQuotaJSONReportRoundTripFilterAndZeroSecrets() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ag-json-report-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let cacheURL = tmpDir.appendingPathComponent("latest-snapshots.json")

        let snapshots: [AgentID: QuotaSnapshot] = [
            .claude: QuotaSnapshot(
                agentID: .claude,
                remainingPercent: 64.2,
                accountEmail: "private-user@example.invalid",
                planTier: "Max · 5x",
                sourceDescription: "Claude API"
            ),
            .deepseek: QuotaSnapshot(
                agentID: .deepseek,
                remainingPercent: nil,
                balanceDisplay: "¥28.50",
                sourceDescription: "DeepSeek API"
            )
        ]

        let report = QuotaJSONReport.build(from: snapshots, statuses: [:], enabledAgents: [.claude, .deepseek])
        XCTAssertEqual(report.totalCatalogCount, 90)
        XCTAssertEqual(report.services.count, 2)

        QuotaJSONReport.save(report, to: cacheURL)
        let loaded = try XCTUnwrap(QuotaJSONReport.load(from: cacheURL))
        XCTAssertEqual(loaded.services.count, 2)

        // Filter single agent via CLI formatter
        let filteredJSON = QuotaJSONReport.cliJSONString(cacheURL: cacheURL, filterAgentRawValue: "claude")
        XCTAssertTrue(filteredJSON.contains("\"claude\""))
        XCTAssertFalse(filteredJSON.contains("\"deepseek\""))
        XCTAssertFalse(filteredJSON.contains("private-user@example.invalid"), "JSON report MUST NEVER leak account emails or secrets")
    }

    // MARK: - 6. Icon Coverage, Credential Sanitization, DeepSeek Parser & Fast Direct-API Routing

    func testAll90AgentIconsExistAndAreValidPNGs() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // NousCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
        let iconsDir = repoRoot.appendingPathComponent("Resources/AgentIcons", isDirectory: true)

        var missing: [String] = []
        var invalid: [String] = []
        let pngMagic: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]

        for id in AgentID.allCases {
            let fileURL = iconsDir.appendingPathComponent("\(id.rawValue).png")
            guard let data = try? Data(contentsOf: fileURL), data.count >= 24 else {
                missing.append(id.rawValue)
                continue
            }
            let header = Array(data.prefix(8))
            guard header == pngMagic else {
                invalid.append("\(id.rawValue) (not PNG)")
                continue
            }
            // PNG IHDR width (bytes 16..19) & height (bytes 20..23), big-endian UInt32
            let w = data.subdata(in: 16..<20).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
            let h = data.subdata(in: 20..<24).withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
            if w < 128 || h < 128 {
                invalid.append("\(id.rawValue) (\(w)x\(h))")
            }
        }

        XCTAssertTrue(missing.isEmpty, "Missing icons in Resources/AgentIcons: \(missing.joined(separator: ", "))")
        XCTAssertTrue(invalid.isEmpty, "Invalid icons in Resources/AgentIcons: \(invalid.joined(separator: ", "))")
    }

    func testCredentialSanitizerStripsWhitespaceQuotesAndBearerPrefix() {
        XCTAssertEqual(ProviderCredentialStore.sanitizeAPIKey("  sk-deepseek-12345 \n"), "sk-deepseek-12345")
        XCTAssertEqual(ProviderCredentialStore.sanitizeAPIKey("Bearer sk-deepseek-12345"), "sk-deepseek-12345")
        XCTAssertEqual(ProviderCredentialStore.sanitizeAPIKey("Authorization: Bearer \"sk-deepseek-12345\""), "sk-deepseek-12345")
        XCTAssertEqual(ProviderCredentialStore.sanitizeAPIKey("`sk-quoted-999`"), "sk-quoted-999")
        XCTAssertEqual(ProviderCredentialStore.sanitizeAPIKey("  bearer   sk-lower-abc\t"), "sk-lower-abc")
        XCTAssertEqual(ProviderCredentialStore.sanitizeAPIKey("tok_devin_123\nhttps://app.devin.ai/org/acme"), "tok_devin_123\nhttps://app.devin.ai/org/acme")
        XCTAssertNil(ProviderCredentialStore.sanitizeAPIKey("   \n\t  "))
        XCTAssertNil(ProviderCredentialStore.sanitizeAPIKey("\"\""))
    }

    func testDeepSeekBalanceParserHandlesNumericAndMultiCurrency() throws {
        // Multi-currency payload: USD is 0.00, CNY has ¥28.50 (as numeric & string fields) -> must select CNY
        let multiCurrency = Data("""
        {
          "is_available": true,
          "balance_infos": [
            {"currency": "USD", "total_balance": "0.00", "granted_balance": "0.00", "topped_up_balance": "0.00"},
            {"currency": "CNY", "total_balance": 28.5, "granted_balance": "3.50", "topped_up_balance": "25.00"}
          ]
        }
        """.utf8)
        let snap = try XCTUnwrap(DeepSeekProvider.parseDeepSeekBalance(multiCurrency, isWorking: false))
        XCTAssertEqual(snap.agentID, .deepseek)
        XCTAssertEqual(snap.balanceDisplay, "¥28.50")
        XCTAssertEqual(snap.dockBalanceShort, "¥29")
        XCTAssertNotNil(snap.remainingPercent)
        XCTAssertTrue(snap.subtitle?.contains("可用余额 ¥28.50") == true)
        XCTAssertTrue(snap.subtitle?.contains("含赠金 ¥3.50") == true)

        // Zero balance must report 0% and exhausted, never fake 100%
        let exhausted = Data("""
        {
          "is_available": false,
          "balance_infos": [
            {"currency": "CNY", "total_balance": "0.00", "granted_balance": "0.00", "topped_up_balance": "0.00"}
          ]
        }
        """.utf8)
        let zeroSnap = try XCTUnwrap(DeepSeekProvider.parseDeepSeekBalance(exhausted, isWorking: false))
        XCTAssertEqual(zeroSnap.remainingPercent, 0.0)
        XCTAssertEqual(zeroSnap.windows.first?.isExhausted, true)
    }

    func testCredentialStorePersistsSanitizedKeyWithoutMutationLeak() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ag-cred-sanitize-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let fileURL = tmpDir.appendingPathComponent("credentials.json")
        let store = ProviderCredentialStore(fileURL: fileURL)

        store.setAPIKey("  Authorization: Bearer \"sk-deepseek-clean-001\"\n", for: .deepseek)
        XCTAssertTrue(store.apiKey(for: .deepseek) == "sk-deepseek-clean-001", "Sanitized key mismatch (redacted)")

        let reloaded = ProviderCredentialStore(fileURL: fileURL)
        XCTAssertTrue(reloaded.apiKey(for: .deepseek) == "sk-deepseek-clean-001", "Sanitized key mismatch (redacted)")
    }
}
