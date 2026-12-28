import Foundation
import SQLite3
import XCTest
@testable import NousCore

final class TokenSpendTests: XCTestCase {

    // MARK: - 1. Claude Code Deduplication, 1h Cache Write & Long-Context Tier

    func testClaudeCodeStreamingDedupAndCrossFileClaim() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let projA = tmp.appendingPathComponent(".claude/projects/projA", isDirectory: true)
        let projB = tmp.appendingPathComponent(".claude/projects/projB", isDirectory: true)
        try FileManager.default.createDirectory(at: projA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: projB, withIntermediateDirectories: true)

        // File 1 (earlier): 3 streaming chunks for msg_1 (last chunk must win, timestamp stays earliest),
        // plus one `<synthetic>` error placeholder (must be skipped), plus one 1h-cache write message.
        let file1 = """
        {"type":"assistant","timestamp":"2026-12-01T10:00:00Z","message":{"id":"msg_1","model":"claude-opus-4-6","usage":{"input_tokens":100,"cache_creation_input_tokens":500,"cache_read_input_tokens":1000,"output_tokens":5}}}
        {"type":"assistant","timestamp":"2026-12-01T10:00:02Z","message":{"id":"msg_1","model":"claude-opus-4-6","usage":{"input_tokens":100,"cache_creation_input_tokens":500,"cache_read_input_tokens":1000,"output_tokens":42}}}
        {"type":"assistant","timestamp":"2026-12-01T10:00:05Z","message":{"id":"msg_1","model":"claude-opus-4-6","usage":{"input_tokens":100,"cache_creation_input_tokens":500,"cache_read_input_tokens":1000,"output_tokens":80,"cache_creation":{"ephemeral_1h_input_tokens":400,"ephemeral_5m_input_tokens":100}}}}
        {"type":"assistant","timestamp":"2026-12-01T10:01:00Z","message":{"id":"msg_err","model":"<synthetic>","usage":{"input_tokens":999,"output_tokens":999}}}
        """
        try file1.write(to: projA.appendingPathComponent("session-orig.jsonl"), atomically: true, encoding: .utf8)

        // File 2 (later resumed transcript): repeats msg_1 (cross-file duplicate MUST be dropped) + adds msg_2 (>200K context)
        let file2 = """
        {"type":"assistant","timestamp":"2026-12-01T10:05:00Z","message":{"id":"msg_1","model":"claude-opus-4-6","usage":{"input_tokens":100,"cache_creation_input_tokens":500,"cache_read_input_tokens":1000,"output_tokens":80}}}
        {"type":"assistant","timestamp":"2026-12-01T10:06:00Z","message":{"id":"msg_2","model":"claude-opus-4-6","usage":{"input_tokens":10000,"cache_creation_input_tokens":0,"cache_read_input_tokens":210000,"output_tokens":1000}}}
        """
        try file2.write(to: projB.appendingPathComponent("session-resumed.jsonl"), atomically: true, encoding: .utf8)

        let res = TokenSpendReaders.scanClaudeCode(home: tmp)
        XCTAssertEqual(res.filesScanned, 2)
        XCTAssertEqual(res.events.count, 2, "Should count msg_1 once and msg_2 once, skipping <synthetic> and all duplicates")
        XCTAssertEqual(res.duplicatesDropped, 3, "2 intra-file streaming chunks + 1 cross-file resumed duplicate")

        let m1 = try XCTUnwrap(res.events.first(where: { $0.tokens.output == 80 }))
        XCTAssertEqual(m1.tokens.input, 100)
        XCTAssertEqual(m1.tokens.cacheWrite, 500)
        XCTAssertEqual(m1.tokens.cacheWrite1h, 400)
        XCTAssertEqual(m1.tokens.cacheWrite - m1.tokens.cacheWrite1h, 100)
        XCTAssertEqual(m1.tokens.cacheRead, 1000)

        let m2 = try XCTUnwrap(res.events.first(where: { $0.tokens.output == 1000 }))
        let lc = try XCTUnwrap(m2.tokens.longContext200k)
        XCTAssertEqual(lc.input + lc.cacheWrite + lc.cacheRead + lc.output, 221_000, "Single request with 220K input context must be tagged for >200K tier")
    }

    func testClaude1hCacheWritePricedAtTwoXBaseInput() {
        let pricing = TokenSpendPricing.resolve("claude-opus-4-6")!.pricing
        // 1M 5m cache write = $6.25; 1M 1h cache write = 2.0 * $5.0 = $10.0
        let tokens = TokenBreakdown(input: 0, cacheWrite: 2_000_000, cacheWrite1h: 1_000_000, cacheRead: 0, output: 0)
        let cost = pricing.costBreakdown(for: tokens)
        XCTAssertEqual(cost.cacheWrite, 16.25, accuracy: 0.0001)
        XCTAssertEqual(cost.total, 16.25, accuracy: 0.0001)
    }

    // MARK: - 2. Codex Monotonic Differencing, Inclusive Cache Subtraction & Fork Replay Guards

    func testCodexMonotonicDiffInclusiveCacheZeroDeltaAndForkAnchor() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let dir = tmp.appendingPathComponent(".codex/sessions/2026/12/01", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        // Parent rollout:
        // - Turn 1: total input=10000 (cached=8000 -> fresh=2000), out=500
        // - Duplicate identical heartbeat snapshot (zero delta -> counted as duplicate!)
        // - Turn 2: total input=25000 (cached=20000 -> dIn=15000, dCached=12000 -> fresh=3000), out=1200 (dOut=700)
        let parentJSONL = """
        {"timestamp":"2026-12-01T08:00:00Z","type":"session_meta","payload":{"id":"sess_parent","model":"gpt-5.4"}}
        {"timestamp":"2026-12-01T08:00:01Z","type":"turn_context","payload":{"model":"gpt-5.4"}}
        {"timestamp":"2026-12-01T08:00:05Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500,"total_tokens":10500},"last_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500}}}}
        {"timestamp":"2026-12-01T08:00:06Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500,"total_tokens":10500},"last_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500}}}}
        {"timestamp":"2026-12-01T08:01:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":25000,"cached_input_tokens":20000,"output_tokens":1200,"total_tokens":26200},"last_token_usage":{"input_tokens":15000,"cached_input_tokens":12000,"output_tokens":700}}}}
        """
        try parentJSONL.write(to: dir.appendingPathComponent("rollout-parent.jsonl"), atomically: true, encoding: .utf8)

        // Forked child rollout:
        // - Replays a `rollout-*` turn (must be dropped)
        // - First real child turn carries inherited parent totals (25000/20000/1200) + child delta (4000/3000/300):
        //   Must ONLY count child delta (fresh=1000, cached=3000, out=300)!
        let forkJSONL = """
        {"timestamp":"2026-12-01T08:02:00Z","type":"session_meta","payload":{"id":"sess_fork","forked_from_id":"sess_parent","model":"gpt-5.4"}}
        {"timestamp":"2026-12-01T08:02:01Z","type":"event_msg","payload":{"type":"task_started","turn_id":"rollout-replay-1"}}
        {"timestamp":"2026-12-01T08:02:02Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":25000,"cached_input_tokens":20000,"output_tokens":1200,"total_tokens":26200},"last_token_usage":{"input_tokens":15000,"cached_input_tokens":12000,"output_tokens":700}}}}
        {"timestamp":"2026-12-01T08:02:05Z","type":"event_msg","payload":{"type":"task_started","turn_id":"turn-child-1"}}
        {"timestamp":"2026-12-01T08:02:10Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":29000,"cached_input_tokens":23000,"output_tokens":1500,"total_tokens":30500},"last_token_usage":{"input_tokens":4000,"cached_input_tokens":3000,"output_tokens":300}}}}
        """
        try forkJSONL.write(to: dir.appendingPathComponent("rollout-fork.jsonl"), atomically: true, encoding: .utf8)

        let res = TokenSpendReaders.scanCodex(home: tmp)
        XCTAssertEqual(res.filesScanned, 2)
        XCTAssertEqual(res.events.reduce(0) { $0 + $1.eventCount }, 3, "2 parent turns (15m rolled-up) + 1 child delta turn")
        XCTAssertEqual(res.duplicatesDropped, 1, "1 zero-delta duplicate heartbeat snapshot")
        XCTAssertGreaterThanOrEqual(res.forkReplaysDropped, 1, "Fork replay turn must be dropped & recorded")

        let sum = res.events.reduce(TokenBreakdown()) { $0 + $1.tokens }
        XCTAssertEqual(sum.input, 2000 + 3000 + 1000, "Fresh input must exclude cached_input_tokens")
        XCTAssertEqual(sum.cacheRead, 8000 + 12000 + 3000)
        XCTAssertEqual(sum.output, 500 + 700 + 300)
    }

    // MARK: - 3. Gemini CLI Cache Overlap Verification

    func testGeminiCLICacheOverlapDetection() {
        // Case A: input=1000 INCLUDES cached=700 (total=1100 == input + output, NOT input + cached + output)
        // Case B: input=300 DISJOINT from cached=700 (total=1100 == input + cached + output)
        let json = """
        {
          "messages": [
            {
              "id": "g1",
              "type": "gemini",
              "timestamp": "2026-12-01T09:00:00Z",
              "model": "gemini-2.5-pro",
              "tokens": {"input": 1000, "cached": 700, "output": 100, "thoughts": 0, "total": 1100}
            },
            {
              "id": "g2",
              "type": "gemini",
              "timestamp": "2026-12-01T09:01:00Z",
              "model": "gemini-2.5-pro",
              "tokens": {"input": 300, "cached": 700, "output": 100, "thoughts": 0, "total": 1100}
            }
          ]
        }
        """
        let events = TokenSpendReaders.parseGeminiSessionJSON(Data(json.utf8), stem: "session-test")
        XCTAssertEqual(events.count, 2)
        XCTAssertEqual(events[0].tokens.input, 300, "Inclusive cached must be subtracted from input")
        XCTAssertEqual(events[0].tokens.cacheRead, 700)
        XCTAssertEqual(events[1].tokens.input, 300, "Disjoint cached must NOT be subtracted again")
        XCTAssertEqual(events[1].tokens.cacheRead, 700)
    }

    // MARK: - 4. OpenCode SQLite Schema & Dedup

    func testOpenCodeSQLiteV1ReasoningAndDedup() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let dir = tmp.appendingPathComponent(".local/share/opencode", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("opencode.db")

        try createSQLite(at: dbURL, sql: """
        CREATE TABLE session_message (id TEXT PRIMARY KEY, type TEXT, data TEXT);
        CREATE TABLE message (id TEXT PRIMARY KEY, time_created INTEGER, data TEXT);
        INSERT INTO session_message VALUES (
            'oc_1', 'assistant',
            '{"role":"assistant","modelID":"deepseek-v4-pro","time":{"created":1796112000000},"tokens":{"input":2000,"output":400,"reasoning":100,"total":3500,"cache":{"read":1000,"write":0}}}'
        );
        INSERT INTO message VALUES (
            'oc_1', 1796112000000,
            '{"role":"assistant","modelID":"deepseek-v4-pro","time":{"created":1796112000000},"tokens":{"input":2000,"output":400,"reasoning":100,"total":3500,"cache":{"read":1000,"write":0}}}'
        );
        INSERT INTO message VALUES (
            'oc_user', 1796112005000,
            '{"role":"user","modelID":"deepseek-v4-pro","time":{"created":1796112005000},"tokens":{"input":9999,"output":9999}}'
        );
        """)

        let res = TokenSpendReaders.scanOpenCode(home: tmp)
        XCTAssertEqual(res.filesScanned, 1)
        XCTAssertEqual(res.events.count, 1, "Only assistant role rows should be counted and v1/v2 duplicate id dropped")
        XCTAssertEqual(res.duplicatesDropped, 1, "v1 message row duplicating v2 session_message id must be dropped")
        let ev = try XCTUnwrap(res.events.first)
        XCTAssertEqual(ev.modelID, "deepseek-v4-pro")
        XCTAssertEqual(ev.tokens.input, 2000)
        XCTAssertEqual(ev.tokens.cacheRead, 1000)
        // input(2000) + output(400) + cacheRead(1000) + reasoning(100) == total(3500) -> reasoning is disjoint and included in output
        XCTAssertEqual(ev.tokens.output, 500)
    }

    // MARK: - 5. Hermes Conservative Cache Non-Double-Count Guard

    func testHermesConservativeGuardPreventsCachedSessionDoubleCount() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let dir = tmp.appendingPathComponent(".hermes", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dbURL = dir.appendingPathComponent("state.db")

        try createSQLite(at: dbURL, sql: """
        CREATE TABLE sessions (
            id TEXT PRIMARY KEY,
            started_at REAL,
            model TEXT,
            input_tokens INTEGER,
            output_tokens INTEGER,
            cache_read_tokens INTEGER,
            cache_write_tokens INTEGER
        );
        CREATE TABLE session_model_usage (
            session_id TEXT,
            model TEXT,
            input_tokens INTEGER,
            output_tokens INTEGER,
            cache_read_tokens INTEGER,
            cache_write_tokens INTEGER
        );
        INSERT INTO sessions VALUES ('s1', 1796112000, 'deepseek-v4-flash', 5000, 1000, 0, 0);
        INSERT INTO sessions VALUES ('s2', 1796112600, 'deepseek-v4-flash', 8000, 500, 6000, 1000);
        INSERT INTO session_model_usage VALUES ('s2', 'deepseek-v4-flash', 8000, 500, 6000, 1000);
        """)

        let res = TokenSpendReaders.scanHermes(home: tmp)
        XCTAssertEqual(res.events.count, 2, "s2 covered by session_model_usage must NOT be double-counted in sessions pass")
        let s1 = try XCTUnwrap(res.events.first(where: { $0.tokens.cacheRead == 0 }))
        XCTAssertEqual(s1.tokens.input, 5000)
        XCTAssertEqual(s1.tokens.output, 1000)

        let s2 = try XCTUnwrap(res.events.first(where: { $0.tokens.cacheRead > 0 }))
        XCTAssertEqual(s2.tokens.input, 8000, "Hermes stores disjoint fresh input_tokens alongside cache_read_tokens")
        XCTAssertEqual(s2.tokens.cacheRead, 6000)
        XCTAssertEqual(s2.tokens.cacheWrite, 1000)
        XCTAssertEqual(s2.tokens.output, 500)
        XCTAssertEqual(s2.tokens.unclassified, 0)
    }

    // MARK: - 6. models.dev Parser First-Party Priority & Mid-Dated Alias Normalization

    func testModelsDevFirstPartyPriorityAndMidDatedAlias() throws {
        let payload = """
        {
          "openrouter": {
            "models": {
              "claude-opus-5-5": {"name": "Reseller Opus 5.5", "cost": {"input": 99.0, "output": 199.0}}
            }
          },
          "anthropic": {
            "models": {
              "claude-opus-5-5": {
                "name": "Claude Opus 5.5",
                "cost": {
                  "input": 4.0, "output": 20.0, "cache_read": 0.2, "cache_write": 5.0,
                  "context_over_200k": {"input": 8.0, "output": 30.0, "cache_read": 0.4, "cache_write": 10.0}
                }
              }
            }
          },
          "xai": {
            "models": {
              "grok-4.20-0309-reasoning": {
                "name": "Grok 4.20 (Reasoning)",
                "cost": {"input": 1.25, "output": 2.5, "cache_read": 0.2}
              }
            }
          }
        }
        """
        let catalog = try XCTUnwrap(TokenSpendPricingCatalog.parseModelsDevJSON(Data(payload.utf8)))

        // First-party Anthropic MUST win over reseller OpenRouter
        let opus = try XCTUnwrap(TokenSpendPricing.resolve("claude-opus-5-5", extraCatalog: catalog))
        XCTAssertEqual(opus.pricing.displayName, "Claude Opus 5.5")
        XCTAssertEqual(opus.pricing.inputPerMillion, 4.0, accuracy: 0.0001)
        XCTAssertEqual(opus.pricing.longContextTier?.thresholdTokens, 200_000)

        // Mid-dated xAI snapshot must also resolve dateless `grok-4.20-reasoning`
        let grok = try XCTUnwrap(TokenSpendPricing.resolve("grok-4.20-reasoning", extraCatalog: catalog))
        XCTAssertEqual(grok.pricing.displayName, "Grok 4.20 (Reasoning)")
        XCTAssertEqual(grok.pricing.inputPerMillion, 1.25, accuracy: 0.0001)

        // Truly unknown model MUST remain nil (no silent guesswork!)
        XCTAssertNil(TokenSpendPricing.resolve("mimo-v99-unknown-test", extraCatalog: catalog))
    }

    // MARK: - 7. Single-Arithmetic Aggregator Invariants & Currency Formatting

    func testAggregatorSingleArithmeticInvariantsAndFormatting() {
        let now = Date(timeIntervalSince1970: 1_796_299_200) // 2026-12-03 12:00:00Z
        let events = [
            TokenSpendEvent(
                timestamp: now.addingTimeInterval(-3600),
                client: .claudeCode,
                modelID: "claude-opus-4-6",
                tokens: TokenBreakdown(input: 500_000, cacheWrite: 200_000, cacheWrite1h: 100_000, cacheRead: 2_000_000, output: 100_000)
            ),
            TokenSpendEvent(
                timestamp: now.addingTimeInterval(-86_400 * 2),
                client: .codex,
                modelID: "gpt-5.4",
                tokens: TokenBreakdown(input: 1_000_000, cacheWrite: 0, cacheRead: 4_000_000, output: 200_000)
            ),
            TokenSpendEvent(
                timestamp: now.addingTimeInterval(-86_400 * 1),
                client: .kimiCode,
                modelID: "kimi (unnamed)",
                tokens: TokenBreakdown(input: 100_000, cacheWrite: 0, cacheRead: 0, output: 50_000)
            ),
        ]
        let bundle = TokenSpendAggregator.ScanBundle(
            scannedAt: now,
            scanDurationMs: 42,
            clientResults: [
                TokenSpendReaders.ClientScanResult(client: .claudeCode, events: [events[0]], filesScanned: 1, rawEvents: 3, duplicatesDropped: 2),
                TokenSpendReaders.ClientScanResult(client: .codex, events: [events[1]], filesScanned: 1, rawEvents: 1, duplicatesDropped: 0),
                TokenSpendReaders.ClientScanResult(client: .kimiCode, events: [events[2]], filesScanned: 1, rawEvents: 1, duplicatesDropped: 0),
            ]
        )

        let report = TokenSpendAggregator.buildReport(from: bundle, span: .sevenDays, now: now)
        let clientCostSum = report.clients.reduce(0.0) { $0 + $1.cost.total }
        let modelCostSum = report.models.reduce(0.0) { $0 + $1.cost.total }
        let dayCostSum = report.days.reduce(0.0) { $0 + $1.cost.total }

        XCTAssertEqual(clientCostSum, report.totalCost.total, accuracy: 0.0001)
        XCTAssertEqual(modelCostSum, report.totalCost.total, accuracy: 0.0001)
        XCTAssertEqual(dayCostSum, report.totalCost.total, accuracy: 0.0001)
        XCTAssertEqual(report.unpricedTokens, 150_000)
        XCTAssertEqual(report.unpricedModels, ["kimi (unnamed)"])
        XCTAssertGreaterThan(report.totalCost.cacheSavings, 0)

        // Grouped currency formatting
        XCTAssertEqual(TokenSpendCurrency.usd.format(2819.4), "$2,819")
        XCTAssertEqual(TokenSpendCurrency.usd.format(636.12), "$636.1")
        XCTAssertEqual(TokenSpendCurrency.usd.format(59.06), "$59.06")
        XCTAssertEqual(TokenSpendCurrency.usd.format(32_040, compact: true), "$32.0k")
        XCTAssertEqual(TokenSpendCurrency.cny.format(100.0, cnyPerUSD: 7.25), "¥725.0")
        XCTAssertEqual(TokenSpendSpan.allTime.compactLabel, "All")
    }

    // MARK: - 8. Gemini 4 Carbon Audit Regression Guards (P0 / P1 / P2)

    func testOpenAIDatedSnapshotsVertexAtBedrockRegionAndZeroOverrideGuards() throws {
        // OpenAI `-YYYY-MM-DD` must NOT be corrupted to `-YYYY`
        let gpt54 = try XCTUnwrap(TokenSpendPricing.resolve("gpt-5.4-2026-03-05"))
        XCTAssertEqual(gpt54.canonicalKey, "gpt-5.4")
        XCTAssertGreaterThan(gpt54.pricing.inputPerMillion, 0)

        let o3 = try XCTUnwrap(TokenSpendPricing.resolve("o3-2025-04-16"))
        XCTAssertEqual(o3.canonicalKey, "o3")

        // Vertex `@YYYYMMDD` & Bedrock regional prefixes (`apac.anthropic.`, `au.anthropic.`)
        let vertex = try XCTUnwrap(TokenSpendPricing.resolve("claude-opus-4-6@20260205"))
        XCTAssertEqual(vertex.canonicalKey, "claude-opus-4-6")

        let bedrock = try XCTUnwrap(TokenSpendPricing.resolve("apac.anthropic.claude-sonnet-4-6"))
        XCTAssertEqual(bedrock.canonicalKey, "claude-sonnet-4-6")

        // Live `$0 / $0` placeholder MUST NOT overwrite non-zero curated rate,
        // and missing live `longContextTier` MUST inherit curated tier!
        let badLive: [String: ModelAPIPricing] = [
            "gpt-5.4": ModelAPIPricing(displayName: "GPT-5.4 Free", inputPerMillion: 0, outputPerMillion: 0),
            "claude-opus-4-6": ModelAPIPricing(displayName: "Claude Opus 4.6", inputPerMillion: 5.0, outputPerMillion: 25.0, longContextTier: nil),
        ]
        let guardedGPT = try XCTUnwrap(TokenSpendPricing.resolve("gpt-5.4", extraCatalog: badLive))
        XCTAssertGreaterThan(guardedGPT.pricing.inputPerMillion, 0)

        let mergedOpus = try XCTUnwrap(TokenSpendPricing.resolve("claude-opus-4-6", extraCatalog: badLive))
        XCTAssertEqual(mergedOpus.pricing.longContextTier?.thresholdTokens, 200_000)
    }

    func testGenericStreamingLastChunkWinsAndInclusivePromptTokensSubtracted() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let dir = tmp.appendingPathComponent(".qwen/projects/demo", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let jsonl = """
        {"type":"user","timestamp":"2026-12-01T10:00:00+0800","message":{"id":"u1","role":"user","model":"qwen3-coder","usage":{"prompt_tokens":999,"completion_tokens":999}}}
        {"type":"assistant","timestamp":"2026-12-01T10:00:01+0800","message":{"id":"a1","role":"assistant","model":"qwen3-coder","usage":{"prompt_tokens":10000,"cached_tokens":7000,"completion_tokens":5}}}
        {"type":"assistant","timestamp":"2026-12-01T10:00:05+0800","message":{"id":"a1","role":"assistant","model":"qwen3-coder","usage":{"prompt_tokens":10000,"cached_tokens":7000,"completion_tokens":420}}}
        {"type":"assistant","timestamp":"2026-12-01T10:01:00+0800","message":{"id":"a2","role":"assistant","model":"<synthetic>","usage":{"prompt_tokens":500,"completion_tokens":500}}}
        """
        try jsonl.write(to: dir.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

        let res = TokenSpendReaders.scanQwenCode(home: tmp)
        XCTAssertEqual(res.events.count, 1, "Must filter user & <synthetic> and keep only 1 merged assistant reply")
        XCTAssertEqual(res.duplicatesDropped, 1)
        let ev = try XCTUnwrap(res.events.first)
        XCTAssertEqual(ev.tokens.input, 3000, "OpenAI prompt_tokens must subtract cached_tokens")
        XCTAssertEqual(ev.tokens.cacheRead, 7000)
        XCTAssertEqual(ev.tokens.output, 420, "Streaming last chunk output must win over first chunk (5)")
    }

    func testCodexOutOfOrderSnapshotDoesNotLowerHighWaterMark() {
        let jsonl = """
        {"timestamp":"2026-12-01T08:00:00Z","type":"session_meta","payload":{"id":"s1","model":"gpt-5.4"}}
        {"timestamp":"2026-12-01T08:00:05Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":100000,"cached_input_tokens":80000,"output_tokens":1000,"total_tokens":101000},"last_token_usage":{"input_tokens":100000,"cached_input_tokens":80000,"output_tokens":1000}}}}
        {"timestamp":"2026-12-01T08:00:06Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":15000,"cached_input_tokens":10000,"output_tokens":200,"total_tokens":15200},"last_token_usage":{"input_tokens":5000,"cached_input_tokens":3000,"output_tokens":50}}}}
        {"timestamp":"2026-12-01T08:00:10Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":120000,"cached_input_tokens":95000,"output_tokens":1500,"total_tokens":121500},"last_token_usage":{"input_tokens":20000,"cached_input_tokens":15000,"output_tokens":500}}}}
        """
        let parsed = TokenSpendReaders.parseCodexJSONL(Data(jsonl.utf8))
        XCTAssertEqual(parsed.events.count, 2, "Out-of-order stale snapshot must be skipped without lowering high-water mark")
        let sum = parsed.events.reduce(TokenBreakdown()) { $0 + $1.tokens }
        XCTAssertEqual(sum.input, 20000 + 5000)
        XCTAssertEqual(sum.cacheRead, 80000 + 15000)
        XCTAssertEqual(sum.output, 1000 + 500)
    }

    func testIncrementalFileCacheColdEqualsWarmAndSQLiteWALInvalidates() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let cacheURL = tmp.appendingPathComponent("test-cache.bplist")

        // Create Claude + Codex + OpenCode fixtures under temp home
        let claudeDir = tmp.appendingPathComponent(".claude/projects/p1", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeDir, withIntermediateDirectories: true)
        try """
        {"type":"assistant","timestamp":"2026-12-01T10:00:00Z","message":{"id":"c1","model":"claude-opus-4-6","usage":{"input_tokens":1000,"cache_creation_input_tokens":0,"cache_read_input_tokens":5000,"output_tokens":200}}}
        """.write(to: claudeDir.appendingPathComponent("s.jsonl"), atomically: true, encoding: .utf8)

        let ocDir = tmp.appendingPathComponent(".local/share/opencode", isDirectory: true)
        try FileManager.default.createDirectory(at: ocDir, withIntermediateDirectories: true)
        let ocDB = ocDir.appendingPathComponent("opencode.db")
        try createSQLite(at: ocDB, sql: """
        PRAGMA journal_mode=WAL;
        CREATE TABLE message (id TEXT PRIMARY KEY, time_created INTEGER, data TEXT);
        INSERT INTO message VALUES ('m1', 1796112000000, '{"role":"assistant","modelID":"deepseek-v4-pro","time":{"created":1796112000000},"tokens":{"input":1000,"output":200,"cache":{"read":500,"write":0}}}');
        """)

        // Cold scan (populates disk cache)
        let cold = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: cacheURL)
        let coldReport = TokenSpendAggregator.buildReport(from: cold, span: .allTime, now: Date(timeIntervalSince1970: 1_796_299_200))

        // Warm scan (reads disk cache)
        let warm = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: cacheURL)
        let warmReport = TokenSpendAggregator.buildReport(from: warm, span: .allTime, now: Date(timeIntervalSince1970: 1_796_299_200))

        XCTAssertEqual(coldReport.totalTokens, warmReport.totalTokens)
        XCTAssertEqual(coldReport.totalCost.total, warmReport.totalCost.total, accuracy: 0.0001)
        XCTAssertEqual(coldReport.eventsCount, warmReport.eventsCount)

        // Mutate SQLite in WAL mode (new row in `-wal` without checkpointing main `.db`) -> cache MUST invalidate!
        try createSQLite(at: ocDB, sql: """
        INSERT INTO message VALUES ('m2', 1796115600000, '{"role":"assistant","modelID":"deepseek-v4-pro","time":{"created":1796115600000},"tokens":{"input":2000,"output":300,"cache":{"read":0,"write":0}}}');
        """)
        let afterWAL = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: cacheURL)
        let afterReport = TokenSpendAggregator.buildReport(from: afterWAL, span: .allTime, now: Date(timeIntervalSince1970: 1_796_299_200))
        XCTAssertEqual(afterReport.eventsCount, coldReport.eventsCount + 1, "SQLite WAL write must invalidate cached OpenCode DB")
        XCTAssertEqual(afterReport.totalTokens.input, coldReport.totalTokens.input + 2000)
    }

    func testKimiDualDirectoryDedupAndLongStreakPlusFutureTimestampGuard() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let d1 = tmp.appendingPathComponent(".kimi-code/sessions/s1", isDirectory: true)
        let d2 = tmp.appendingPathComponent(".kimi/sessions/s1", isDirectory: true)
        try FileManager.default.createDirectory(at: d1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: d2, withIntermediateDirectories: true)
        let rec = """
        {"type":"usage.record","time":1796112000,"model":"kimi-k2.5","usage":{"inputOther":500,"inputCacheCreation":0,"inputCacheRead":1000,"output":100}}
        """
        try rec.write(to: d1.appendingPathComponent("wire.jsonl"), atomically: true, encoding: .utf8)
        try rec.write(to: d2.appendingPathComponent("wire.jsonl"), atomically: true, encoding: .utf8)

        let kimi = TokenSpendReaders.scanKimiCode(home: tmp)
        XCTAssertEqual(kimi.events.count, 1, "Identical usage.record copied across .kimi-code and .kimi must dedup globally")
        XCTAssertEqual(kimi.duplicatesDropped, 1)

        // Streak > 112 days + future timestamp guard
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = Date(timeIntervalSince1970: 1_796_299_200)
        let todayStart = cal.startOfDay(for: now)
        var events: [TokenSpendEvent] = (0..<125).map { d in
            TokenSpendEvent(
                timestamp: cal.date(byAdding: .day, value: -d, to: todayStart)!.addingTimeInterval(3600),
                client: .codex,
                modelID: "gpt-5.4",
                tokens: TokenBreakdown(input: 1000, output: 100)
            )
        }
        // Add a future clock-skew event (+5 days) — must be excluded so `sum(days) == totalCost` holds!
        events.append(TokenSpendEvent(
            timestamp: cal.date(byAdding: .day, value: 5, to: todayStart)!.addingTimeInterval(3600),
            client: .codex,
            modelID: "gpt-5.4",
            tokens: TokenBreakdown(input: 999_000, output: 99_000)
        ))
        let bundle = TokenSpendAggregator.ScanBundle(
            scannedAt: now, scanDurationMs: 1,
            clientResults: [TokenSpendReaders.ClientScanResult(client: .codex, events: events, filesScanned: 1, rawEvents: events.count)]
        )
        let report = TokenSpendAggregator.buildReport(from: bundle, span: .allTime, now: now, calendar: cal)
        XCTAssertEqual(report.currentStreakDays, 125, "Streak must not be artificially capped at 112-day heatmap window")
        let dayCostSum = report.days.reduce(0.0) { $0 + $1.cost.total }
        XCTAssertEqual(dayCostSum, report.totalCost.total, accuracy: 0.0001, "Future timestamp must not break sum(days) == totalCost")
    }

    // MARK: - 9. v2.1.0 Codex DB Recovery, Multi-Account Ledger, Grok/WorkBuddy & 2026 Pricing

    func testCodexStateDBRecoveryZeroDoubleCountAndMultiAccountSeparation() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let sessDir = tmp.appendingPathComponent(".codex/sessions/2026/12/01", isDirectory: true)
        let backupsDir = tmp.appendingPathComponent(".codex/backups", isDirectory: true)
        try FileManager.default.createDirectory(at: sessDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: backupsDir, withIntermediateDirectories: true)

        let liveID = "11111111-1111-1111-1111-111111111111"
        let liveRolloutURL = sessDir.appendingPathComponent("rollout-2026-12-01T08-00-00-\(liveID).jsonl")
        let liveJSONL = """
        {"timestamp":"2026-12-01T08:00:00Z","type":"session_meta","payload":{"id":"\(liveID)","model":"gpt-6.2-sol"}}
        {"timestamp":"2026-12-01T08:00:05Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500,"total_tokens":10500},"last_token_usage":{"input_tokens":10000,"cached_input_tokens":8000,"output_tokens":500}}}}
        """
        try liveJSONL.write(to: liveRolloutURL, atomically: true, encoding: .utf8)

        // Live state_5.sqlite has:
        // - `liveID` (overlaps live rollout -> MUST NOT double-count, only inherit account acct-alpha)
        // - `pruned-a` (rollout rotated off disk, 5B tokens, acct-alpha)
        // - `pruned-b` (rollout rotated off disk, 3B tokens, acct-beta)
        let liveDB = tmp.appendingPathComponent(".codex/state_5.sqlite")
        try createSQLite(at: liveDB, sql: """
        CREATE TABLE threads (
            id TEXT PRIMARY KEY, rollout_path TEXT, created_at INTEGER, updated_at INTEGER,
            tokens_used INTEGER, model TEXT, creator_account_id TEXT, creator_user_id TEXT
        );
        INSERT INTO threads VALUES ('\(liveID)', '\(liveRolloutURL.path)', 1796112000, 1796112005, 10500, 'gpt-6.2-sol', 'acct-alpha', NULL);
        INSERT INTO threads VALUES ('22222222-2222-2222-2222-222222222222', '/deleted/rollout-a.jsonl', 1796000000, 1796000500, 5000000000, 'gpt-6.1-terra', 'acct-alpha', NULL);
        INSERT INTO threads VALUES ('33333333-3333-3333-3333-333333333333', '/deleted/rollout-b.jsonl', 1795900000, 1795900500, 3000000000, 'gpt-5.6-sol', 'acct-beta', NULL);
        """)

        // Backup DB has duplicate `pruned-a` (MUST skip!) + unique `backup-only` (2B tokens, acct-beta)
        let bakDB = backupsDir.appendingPathComponent("state_5-old.sqlite")
        try createSQLite(at: bakDB, sql: """
        CREATE TABLE threads (
            id TEXT PRIMARY KEY, rollout_path TEXT, created_at INTEGER, updated_at INTEGER,
            tokens_used INTEGER, model TEXT, creator_account_id TEXT, creator_user_id TEXT
        );
        INSERT INTO threads VALUES ('22222222-2222-2222-2222-222222222222', '/deleted/rollout-a.jsonl', 1796000000, 1796000500, 5000000000, 'gpt-6.1-terra', 'acct-alpha', NULL);
        INSERT INTO threads VALUES ('44444444-4444-4444-4444-444444444444', '/deleted/rollout-c.jsonl', 1795800000, 1795800500, 2000000000, 'gpt-5.5', 'acct-beta', NULL);
        """)

        let res = TokenSpendReaders.scanCodex(home: tmp)
        let total = res.events.reduce(0) { $0 + $1.tokens.total }
        XCTAssertEqual(total, 10_500 + 5_000_000_000 + 3_000_000_000 + 2_000_000_000, "Must recover all DB + backup threads with ZERO double-counting of live rollout or duplicate backup rows")

        let bundle = TokenSpendAggregator.ScanBundle(
            scannedAt: Date(timeIntervalSince1970: 1_796_299_200),
            scanDurationMs: 5,
            clientResults: [res]
        )
        let report = TokenSpendAggregator.buildReport(from: bundle, span: .allTime, now: Date(timeIntervalSince1970: 1_796_299_200))
        XCTAssertEqual(report.accounts.count, 2, "Two distinct Codex creator_account_id groups must stay cleanly separated")
        let alpha = try XCTUnwrap(report.accounts.first(where: { $0.accountKey.contains("acct-alpha") }))
        let beta = try XCTUnwrap(report.accounts.first(where: { $0.accountKey.contains("acct-beta") }))
        XCTAssertEqual(alpha.tokens.total, 5_000_010_500)
        XCTAssertEqual(beta.tokens.total, 5_000_000_000)

        // Filtering by account must isolate that account's exact totals
        let alphaOnly = TokenSpendAggregator.buildReport(from: bundle, span: .allTime, accountFilter: alpha.accountKey, now: Date(timeIntervalSince1970: 1_796_299_200))
        XCTAssertEqual(alphaOnly.totalTokens.total, 5_000_010_500)
    }

    func testWorkBuddyGrokReadersAnd2026ModelPricingResolution() throws {
        // 1. WorkBuddy inclusive cache subtraction + messageId streaming dedup
        let wbJSONL = """
        {"id":"r1","timestamp":1796112000000,"type":"function_call","providerData":{"messageId":"wb_m1","model":"deepseek-v4.1-flash"},"message":{"usage":{"input_tokens":32167,"output_tokens":100,"total_tokens":32267,"cache_read_input_tokens":8064}}}
        {"id":"r2","timestamp":1796112005000,"type":"function_call","providerData":{"messageId":"wb_m1","model":"deepseek-v4.1-flash"},"message":{"usage":{"input_tokens":32167,"output_tokens":402,"total_tokens":32569,"cache_read_input_tokens":8064}}}
        """
        let wb = TokenSpendReaders.parseWorkBuddyJSONL(Data(wbJSONL.utf8))
        XCTAssertEqual(wb.events.count, 1)
        XCTAssertEqual(wb.intraDups, 1)
        XCTAssertEqual(wb.events[0].tokens.input, 32167 - 8064)
        XCTAssertEqual(wb.events[0].tokens.cacheRead, 8064)
        XCTAssertEqual(wb.events[0].tokens.output, 402)
        XCTAssertEqual(wb.events[0].tokens.total, 32569)

        // 2. Grok streaming chunk dedup per turnStartMs
        let grokJSONL = """
        {"timestamp":1796112000,"params":{"_meta":{"turnStartMs":1796112000000,"promptId":"p1","totalTokens":4686,"agentTimestampMs":1796112001000}}}
        {"timestamp":1796112002,"params":{"_meta":{"turnStartMs":1796112000000,"promptId":"p1","totalTokens":38253,"agentTimestampMs":1796112002000}}}
        {"timestamp":1796112010,"params":{"_meta":{"turnStartMs":1796112010000,"promptId":"p2","totalTokens":41000,"agentTimestampMs":1796112011000}}}
        """
        let grok = TokenSpendReaders.parseGrokUpdatesJSONL(Data(grokJSONL.utf8), sessionID: "s1", defaultModel: "grok-4.7-build-fast")
        XCTAssertEqual(grok.events.count, 2)
        XCTAssertEqual(grok.chunkDups, 1)
        XCTAssertEqual(grok.events.reduce(0) { $0 + $1.tokens.total }, 38253 + 41000)

        // 3. 2026 model pricing alias normalization (dot<->dash, -tiered, -fast)
        XCTAssertNotNil(TokenSpendPricing.resolve("deepseek-v4.1-flash"))
        XCTAssertNotNil(TokenSpendPricing.resolve("gemini-4-hydrogen-tiered-high"))
        XCTAssertNotNil(TokenSpendPricing.resolve("grok-4.7-build-fast"))
        XCTAssertNotNil(TokenSpendPricing.resolve("gpt-6.2-sol"))
        XCTAssertNotNil(TokenSpendPricing.resolve("claude-opus-5-5-high"))
    }

    func testPersistentLedgerPreservesRotatedSessionsAndYTDFormatting() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let cacheURL = tmp.appendingPathComponent("ledger.bplist")

        let proj = tmp.appendingPathComponent(".claude/projects/p1", isDirectory: true)
        try FileManager.default.createDirectory(at: proj, withIntermediateDirectories: true)
        let f1 = proj.appendingPathComponent("s1.jsonl")
        try """
        {"type":"assistant","timestamp":"2026-12-01T10:00:00Z","message":{"id":"m_old","model":"claude-opus-4-6","usage":{"input_tokens":5000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":500}}}
        """.write(to: f1, atomically: true, encoding: .utf8)

        // First scan caches s1.jsonl
        let b1 = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: cacheURL)
        let r1 = TokenSpendAggregator.buildReport(from: b1, span: .thisYear, now: Date(timeIntervalSince1970: 1_796_299_200))
        XCTAssertEqual(r1.totalTokens.total, 5500)

        // Simulate client rotating/deleting s1.jsonl off disk and adding s2.jsonl -> s1 MUST stay preserved in ledger!
        try FileManager.default.removeItem(at: f1)
        let f2 = proj.appendingPathComponent("s2.jsonl")
        try """
        {"type":"assistant","timestamp":"2026-12-02T10:00:00Z","message":{"id":"m_new","model":"claude-opus-4-6","usage":{"input_tokens":3000,"cache_creation_input_tokens":0,"cache_read_input_tokens":0,"output_tokens":200}}}
        """.write(to: f2, atomically: true, encoding: .utf8)

        let b2 = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: cacheURL)
        let r2 = TokenSpendAggregator.buildReport(from: b2, span: .thisYear, now: Date(timeIntervalSince1970: 1_796_299_200))
        XCTAssertEqual(r2.totalTokens.total, 5500 + 3200, "Rotated historical session must be preserved without double-counting")

        // Chinese 亿 formatting helper
        XCTAssertEqual(TokenSpendReport.formatChineseYi(68_820_000_000), "688.2 亿")
        XCTAssertNil(TokenSpendReport.formatChineseYi(50_000_000))
    }

    func testAntigravityClosedWALSQLiteDBReadsCleanly() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }
        let convDir = tmp.appendingPathComponent(".gemini/antigravity/conversations", isDirectory: true)
        try FileManager.default.createDirectory(at: convDir, withIntermediateDirectories: true)
        let dbURL = convDir.appendingPathComponent("closed-wal-conv.db")

        func encodeVarint(_ value: UInt64) -> [UInt8] {
            var v = value
            var out: [UInt8] = []
            repeat {
                var byte = UInt8(v & 0x7F)
                v >>= 7
                if v != 0 { byte |= 0x80 }
                out.append(byte)
            } while v != 0
            return out
        }
        func protoVarint(_ field: UInt64, _ value: UInt64) -> [UInt8] {
            encodeVarint((field << 3) | 0) + encodeVarint(value)
        }
        func protoBytes(_ field: UInt64, _ payload: [UInt8]) -> [UInt8] {
            encodeVarint((field << 3) | 2) + encodeVarint(UInt64(payload.count)) + payload
        }

        // Build a real Antigravity `gen_metadata.data` protobuf:
        // msg.1 (chat): .4 (usage: fresh=1_200_000, cacheRead=300_000, out=45_000), .9.4 (timestamp), .19 (model)
        let usage = protoVarint(2, 1_200_000) + protoVarint(5, 300_000) + protoVarint(9, 45_000)
        let ts = protoVarint(1, 1_796_731_200)
        let chat = protoBytes(4, usage)
            + protoBytes(9, protoBytes(4, ts))
            + protoBytes(19, Array("gemini-4-neon".utf8))
        let blobHex = protoBytes(1, chat).map { String(format: "%02X", $0) }.joined()

        // Create a WAL-mode SQLite DB and cleanly close it (no -shm/-wal files, matching idle Antigravity DBs).
        try createSQLite(at: dbURL, sql: """
            PRAGMA journal_mode=WAL;
            CREATE TABLE gen_metadata (idx INTEGER PRIMARY KEY, data BLOB);
            INSERT INTO gen_metadata VALUES (0, X'\(blobHex)');
            PRAGMA wal_checkpoint(TRUNCATE);
            """)
        try? FileManager.default.removeItem(atPath: dbURL.path + "-shm")
        try? FileManager.default.removeItem(atPath: dbURL.path + "-wal")
        XCTAssertFalse(FileManager.default.fileExists(atPath: dbURL.path + "-shm"))

        let bundle = TokenSpendAggregator.scanLocal(
            home: tmp,
            environment: [:],
            cacheURL: tmp.appendingPathComponent("wal-cache.bplist")
        )
        let report = TokenSpendAggregator.buildReport(from: bundle, span: .allTime, now: Date(timeIntervalSince1970: 1_797_000_000))
        XCTAssertEqual(report.totalTokens.total, 1_545_000, "Closed WAL-mode Antigravity SQLite DB must not be dropped with SQLITE_CANTOPEN")
        XCTAssertEqual(report.clients.first?.client, .antigravityIDE)
    }

    func testSwitchingToUnusedAccountPreservesOldAccountHistoryAndNeverDropsYTD() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let registry = TokenSpendAccountRegistry(fileURL: tmp.appendingPathComponent("accounts-registry.json"))
        let cacheURL = tmp.appendingPathComponent("spend-ledger.bplist")
        let codexDir = tmp.appendingPathComponent(".codex", isDirectory: true)
        let sessionsDir = codexDir.appendingPathComponent("sessions/2026/12/01", isDirectory: true)
        let cockpitDir = tmp.appendingPathComponent(".antigravity_cockpit", isDirectory: true)
        try FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cockpitDir, withIntermediateDirectories: true)

        func makeFakeJWT(email: String, accountID: String, userID: String, plan: String) -> String {
            let header = Data(#"{"alg":"none","typ":"JWT"}"#.utf8).base64EncodedString()
            let payloadJSON = """
            {"email":"\(email)","https://api.openai.com/auth":{"chatgpt_account_id":"\(accountID)","chatgpt_user_id":"\(userID)","chatgpt_plan_type":"\(plan)"}}
            """
            let body = Data(payloadJSON.utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-")
                .replacingOccurrences(of: "/", with: "_")
                .replacingOccurrences(of: "=", with: "")
            return "\(header).\(body).sig"
        }

        // Cockpit multi-platform `account_store.sqlite` holds a 3rd historical Plus account
        try createSQLite(at: cockpitDir.appendingPathComponent("account_store.sqlite"), sql: """
            CREATE TABLE account_platform_state (platform TEXT PRIMARY KEY, current_account_id TEXT);
            CREATE TABLE account_records (
                platform TEXT, id TEXT, account_json TEXT, email TEXT, display_name TEXT,
                plan_type TEXT, auth_mode TEXT, created_at REAL, last_used REAL, sort_order INTEGER, updated_at REAL
            );
            INSERT INTO account_records VALUES (
                'codex', 'rec-plus', '{"account_id":"acct-plus-uuid","user_id":"user-plus-1","email":"plus@kalamos.dev","plan_type":"plus"}',
                'plus@kalamos.dev', 'Plus User', 'plus', 'oauth', 1776000000, 1782000000, 0, 1782000000
            );
            """)

        // Account A (`work@kalamos.dev`) is initially active with 1 live rollout + 1 attributed DB thread + 1 legacy NULL-creator DB thread
        let jwtA = makeFakeJWT(email: "work@kalamos.dev", accountID: "acct-work-uuid", userID: "user-work-1", plan: "free")
        try """
        {"tokens":{"account_id":"acct-work-uuid","id_token":"\(jwtA)"}}
        """.write(to: codexDir.appendingPathComponent("auth.json"), atomically: true, encoding: .utf8)

        let rolloutA = sessionsDir.appendingPathComponent("rollout-2026-12-01T10-00-00-aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa.jsonl")
        try """
        {"timestamp":"2026-12-01T10:00:00Z","type":"session_meta","payload":{"id":"aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"}}
        {"timestamp":"2026-12-01T10:00:01Z","type":"turn_context","payload":{"model":"gpt-6.1-sol"}}
        {"timestamp":"2026-12-01T10:00:02Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10000,"cached_input_tokens":2000,"output_tokens":500,"total_tokens":10500},"last_token_usage":{"input_tokens":10000,"cached_input_tokens":2000,"output_tokens":500,"total_tokens":10500}}}}
        """.write(to: rolloutA, atomically: true, encoding: .utf8)

        let stateDB = codexDir.appendingPathComponent("state_5.sqlite")
        try createSQLite(at: stateDB, sql: """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT, created_at INTEGER, updated_at INTEGER,
                tokens_used INTEGER, model TEXT, creator_account_id TEXT, creator_user_id TEXT
            );
            INSERT INTO threads VALUES ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '\(rolloutA.path)', 1796119200, 1796119260, 10500, 'gpt-6.1-sol', 'acct-work-uuid', 'user-work-1');
            INSERT INTO threads VALUES ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '/rotated/old-a.jsonl', 1795000000, 1795000500, 5000000000, 'gpt-6.1-sol', 'acct-work-uuid', 'user-work-1');
            INSERT INTO threads VALUES ('cccccccc-cccc-cccc-cccc-cccccccccccc', '/rotated/legacy-null.jsonl', 1785000000, 1785000500, 3000000000, 'codex (archived)', NULL, NULL);
            """)

        let now = Date(timeIntervalSince1970: 1_797_070_000)
        let bundle1 = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: cacheURL, registry: registry)
        let report1 = TokenSpendAggregator.buildReport(from: bundle1, span: .thisYear, now: now)
        let expectedInitial = 10_500 + 5_000_000_000 + 3_000_000_000
        XCTAssertEqual(report1.totalTokens.total, expectedInitial)
        let initialCost = report1.totalCost.total
        XCTAssertGreaterThan(initialCost, 0)

        // Now user switches ChatGPT/Codex to brand-new unused Account B (`unused@kalamos.dev`, 0 prompts),
        // AND even if the client/switcher wipes `state_5.sqlite` threads on switch, YTD MUST NOT DROP and NULL history MUST NOT TELEPORT!
        let jwtB = makeFakeJWT(email: "unused@kalamos.dev", accountID: "acct-unused-uuid", userID: "user-unused-2", plan: "free")
        try """
        {"tokens":{"account_id":"acct-unused-uuid","id_token":"\(jwtB)"}}
        """.write(to: codexDir.appendingPathComponent("auth.json"), atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(at: stateDB)
        try createSQLite(at: stateDB, sql: """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT, created_at INTEGER, updated_at INTEGER,
                tokens_used INTEGER, model TEXT, creator_account_id TEXT, creator_user_id TEXT
            );
            """)

        let bundle2 = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: cacheURL, registry: registry)
        let report2 = TokenSpendAggregator.buildReport(from: bundle2, span: .thisYear, now: now)
        XCTAssertEqual(report2.totalTokens.total, expectedInitial, "Switching away from old account must NEVER reduce YTD tokens")
        XCTAssertEqual(report2.totalCost.total, initialCost, accuracy: 0.0001, "Switching away from old account must NEVER reduce YTD spend")

        let workAcc = try XCTUnwrap(report2.accounts.first(where: { $0.displayLabel == "work@kalamos.dev" }))
        let unusedAcc = try XCTUnwrap(report2.accounts.first(where: { $0.displayLabel == "unused@kalamos.dev" }))
        let plusAcc = try XCTUnwrap(report2.accounts.first(where: { $0.displayLabel == "plus@kalamos.dev" }))

        XCTAssertFalse(workAcc.isActive)
        XCTAssertEqual(workAcc.tokens.total, expectedInitial, "Old account must retain 100% of its historical + NULL-creator threads")
        XCTAssertTrue(unusedAcc.isActive)
        XCTAssertEqual(unusedAcc.tokens.total, 0, "Newly switched unused account must truthfully show 0 tokens rather than stealing historical threads")
        XCTAssertEqual(plusAcc.planTier, "Plus")

        // When filtering to Codex, the newly switched active account (even with 0 usage) sorts #1 so user immediately sees it
        let codexReport = TokenSpendAggregator.buildReport(from: bundle2, span: .thisYear, clientFilter: .codex, now: now)
        XCTAssertEqual(codexReport.accounts.first?.accountKey, unusedAcc.accountKey)

        // When clicking the 0-usage switched account, `unfilteredSpanTotalTokens` still preserves the full YTD ledger
        let filteredUnused = TokenSpendAggregator.buildReport(from: bundle2, span: .thisYear, accountFilter: unusedAcc.accountKey, now: now)
        XCTAssertEqual(filteredUnused.totalTokens.total, 0)
        XCTAssertEqual(filteredUnused.unfilteredSpanTotalTokens, expectedInitial)
        XCTAssertEqual(filteredUnused.accounts.count, 3)

        // Finally, when the new account sends a prompt, YTD strictly adds new usage on top of preserved old usage
        let rolloutB = sessionsDir.appendingPathComponent("rollout-2026-12-12T10-05-00-dddddddd-dddd-dddd-dddd-dddddddddddd.jsonl")
        try """
        {"timestamp":"2026-12-12T10:05:00Z","type":"session_meta","payload":{"id":"dddddddd-dddd-dddd-dddd-dddddddddddd"}}
        {"timestamp":"2026-12-12T10:05:01Z","type":"turn_context","payload":{"model":"gpt-6.1-sol"}}
        {"timestamp":"2026-12-12T10:05:02Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":20000,"cached_input_tokens":0,"output_tokens":5000,"total_tokens":25000},"last_token_usage":{"input_tokens":20000,"cached_input_tokens":0,"output_tokens":5000,"total_tokens":25000}}}}
        """.write(to: rolloutB, atomically: true, encoding: .utf8)
        try createSQLite(at: stateDB, sql: """
            INSERT INTO threads VALUES ('dddddddd-dddd-dddd-dddd-dddddddddddd', '\(rolloutB.path)', 1797069900, 1797069905, 25000, 'gpt-6.1-sol', 'acct-unused-uuid', 'user-unused-2');
            """)

        let bundle3 = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: cacheURL, registry: registry)
        let report3 = TokenSpendAggregator.buildReport(from: bundle3, span: .thisYear, now: now)
        XCTAssertEqual(report3.totalTokens.total, expectedInitial + 25_000)
        XCTAssertGreaterThan(report3.totalCost.total, initialCost)
        let unusedAfterPrompt = try XCTUnwrap(report3.accounts.first(where: { $0.displayLabel == "unused@kalamos.dev" }))
        XCTAssertEqual(unusedAfterPrompt.tokens.total, 25_000)
    }

    func testCodexProfileActivityReconciliationZeroTimezoneOvercountAndPlanUpgrade() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        let registry = TokenSpendAccountRegistry(fileURL: tmp.appendingPathComponent("reg.json"))
        // Paid tier (`Plus`) must never be downgraded by a later lapsed `"free"` JWT
        let accBKey = registry.upsertProfile(client: .codex, identifier: "kahlils@sample.dev", displayLabel: "kahlils@sample.dev", planTier: "Plus", aliasRawID: "acct-b")
        _ = registry.upsertProfile(client: .codex, identifier: "kahlils@sample.dev", displayLabel: "kahlils@sample.dev", planTier: "free", markActive: true)
        XCTAssertEqual(registry.allProfiles()[accBKey]?.planTier, "Plus")

        let accAKey = registry.upsertProfile(client: .codex, identifier: "dorothee@sample.dev", displayLabel: "dorothee@sample.dev", planTier: "free", aliasRawID: "acct-a")
        _ = registry.upsertProfile(client: .codex, identifier: "dorothee@sample.dev", displayLabel: "dorothee@sample.dev", planTier: "prolite")
        XCTAssertEqual(registry.allProfiles()[accAKey]?.planTier, "Pro Lite")

        // Parse `/wham/profiles/me` JSON
        let profileJSONB = """
        {"profile":{"username":"hazelkahlil","display_name":"Kahlils"},"stats":{"lifetime_tokens":6685328921,"total_threads":5140,"daily_usage_buckets":[{"start_date":"2026-05-09","tokens":3000000000},{"start_date":"2026-09-11","tokens":3685328921}]}}
        """
        let actB = try XCTUnwrap(CodexProfileActivityStore.parseProfilesMeJSON(Data(profileJSONB.utf8), accountKey: accBKey))
        XCTAssertEqual(actB.username, "hazelkahlil")
        XCTAssertEqual(actB.lifetimeTokens, 6_685_328_921)

        let actA = CodexAccountProfileActivity(
            accountKey: accAKey,
            username: "kahlils.dev",
            displayName: "Dorothée",
            lifetimeTokens: 69_394_947_549,
            totalThreads: 9483,
            dailyTokensByDate: [
                "2026-12-06": 3_220_317,
                "2026-12-07": 69_391_727_232,
            ]
        )

        // Create local `.jsonl` on 2026-12-06 exceeding 2026-12-06's bucket (timezone boundary case) + post-cutoff 2026-12-12 `.jsonl` + legacy NULL `state_5.sqlite` row
        let codexDir = tmp.appendingPathComponent(".codex", isDirectory: true)
        let sessDir = codexDir.appendingPathComponent("sessions/2026/12", isDirectory: true)
        try FileManager.default.createDirectory(at: sessDir, withIntermediateDirectories: true)

        let rDec6 = sessDir.appendingPathComponent("rollout-2026-12-06T08-00-00-11111111-1111-1111-1111-111111111111.jsonl")
        try """
        {"timestamp":"2026-12-06T08:00:00Z","type":"session_meta","payload":{"id":"11111111-1111-1111-1111-111111111111"}}
        {"timestamp":"2026-12-06T08:00:01Z","type":"turn_context","payload":{"model":"gpt-6.1-sol"}}
        {"timestamp":"2026-12-06T08:00:02Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":10000000,"cached_input_tokens":0,"output_tokens":0,"total_tokens":10000000},"last_token_usage":{"input_tokens":10000000,"cached_input_tokens":0,"output_tokens":0,"total_tokens":10000000}}}}
        """.write(to: rDec6, atomically: true, encoding: .utf8)

        let rDec12 = sessDir.appendingPathComponent("rollout-2026-12-12T04-00-00-22222222-2222-2222-2222-222222222222.jsonl")
        try """
        {"timestamp":"2026-12-12T04:00:00Z","type":"session_meta","payload":{"id":"22222222-2222-2222-2222-222222222222"}}
        {"timestamp":"2026-12-12T04:00:01Z","type":"turn_context","payload":{"model":"gpt-6.1-sol"}}
        {"timestamp":"2026-12-12T04:00:02Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":50000,"cached_input_tokens":0,"output_tokens":0,"total_tokens":50000},"last_token_usage":{"input_tokens":50000,"cached_input_tokens":0,"output_tokens":0,"total_tokens":50000}}}}
        """.write(to: rDec12, atomically: true, encoding: .utf8)

        try createSQLite(at: codexDir.appendingPathComponent("state_5.sqlite"), sql: """
            CREATE TABLE threads (
                id TEXT PRIMARY KEY, rollout_path TEXT, created_at INTEGER, updated_at INTEGER,
                tokens_used INTEGER, model TEXT, creator_account_id TEXT, creator_user_id TEXT
            );
            INSERT INTO threads VALUES ('11111111-1111-1111-1111-111111111111', '\(rDec6.path)', 1796544000, 1796544010, 10000000, 'gpt-6.1-sol', 'acct-a', NULL);
            INSERT INTO threads VALUES ('22222222-2222-2222-2222-222222222222', '\(rDec12.path)', 1797048000, 1797048010, 50000, 'gpt-6.1-sol', 'acct-a', NULL);
            INSERT INTO threads VALUES ('99999999-9999-9999-9999-999999999999', '/old/null.jsonl', 1785000000, 1785000010, 38740000000, 'codex (archived)', NULL, NULL);
            """)

        let bundle = TokenSpendAggregator.scanLocal(
            home: tmp,
            environment: [:],
            cacheURL: tmp.appendingPathComponent("cache.bplist"),
            registry: registry,
            codexProfiles: [accAKey: actA, accBKey: actB]
        )
        let now = Date(timeIntervalSince1970: 1_797_070_000)
        let report = TokenSpendAggregator.buildReport(from: bundle, span: .thisYear, now: now)

        let gotA = try XCTUnwrap(report.accounts.first(where: { $0.accountKey == accAKey }))
        let gotB = try XCTUnwrap(report.accounts.first(where: { $0.accountKey == accBKey }))

        XCTAssertEqual(gotA.tokens.total, 69_394_947_549 + 50_000, "Main account must equal exact official lifetime_tokens + post-cutoff live delta, with zero NULL-row double-count or timezone inflation")
        XCTAssertGreaterThan(gotA.cost.total, 1000.0, "Main account must price BOTH .jsonl rollouts AND historical reconciled tokens")
        XCTAssertEqual(gotB.tokens.total, 6_685_328_921, "Switched account @hazelkahlil must show its exact 66.9 亿 official tokens")
        XCTAssertGreaterThan(gotB.cost.total, 1000.0, "Switched account @hazelkahlil (66.9 亿) must compute API-equivalent spend, never $0.00")
        XCTAssertEqual(report.unpricedTokens, 0, "Zero historical or reconciled Codex tokens may be left unpriced")
    }

    func testCompleteCostCoverageAcrossKimiConfigGrokAntigravityAndEffortSlashes() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 1. Legacy Kimi `wire.jsonl` resolves `default_model` -> `[models."..."].model` from `~/.kimi/config.toml`
        let kimiDir = tmp.appendingPathComponent(".kimi", isDirectory: true)
        let kimiSess = kimiDir.appendingPathComponent("sessions/p1/s1", isDirectory: true)
        try FileManager.default.createDirectory(at: kimiSess, withIntermediateDirectories: true)
        try """
        default_model = "DeepSeeker V4 Flash"

        [models."DeepSeeker V4 Flash"]
        provider = "custom"
        model = "deepseek-v4-flash"
        """.write(to: kimiDir.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        try """
        {"timestamp":1796112000,"message":{"payload":{"token_usage":{"input_other":100000,"input_cache_creation":0,"input_cache_read":900000,"output":20000}}}}
        """.write(to: kimiSess.appendingPathComponent("wire.jsonl"), atomically: true, encoding: .utf8)

        let kimiRes = TokenSpendReaders.scanKimiCode(home: tmp)
        XCTAssertEqual(kimiRes.events.count, 1)
        XCTAssertEqual(kimiRes.events[0].modelID, "deepseek-v4-flash")

        // 2. Grok turn `totalTokens` decomposes cleanly with zero unclassified tokens and positive cost
        let grokJSONL = """
        {"timestamp":1796112000,"params":{"_meta":{"turnStartMs":1796112000000,"promptId":"p1","totalTokens":1000000,"agentTimestampMs":1796112002000}}}
        """
        let grokParsed = TokenSpendReaders.parseGrokUpdatesJSONL(Data(grokJSONL.utf8), sessionID: "g1", defaultModel: "grok-4.7-build-fast")
        XCTAssertEqual(grokParsed.events.count, 1)
        XCTAssertEqual(grokParsed.events[0].tokens.total, 1_000_000)
        XCTAssertEqual(grokParsed.events[0].tokens.unclassified, 0)

        let bundle = TokenSpendAggregator.ScanBundle(
            scannedAt: Date(timeIntervalSince1970: 1_796_299_200),
            scanDurationMs: 2,
            clientResults: [
                kimiRes,
                TokenSpendReaders.ClientScanResult(client: .grok, events: grokParsed.events, filesScanned: 1, rawEvents: 1)
            ]
        )
        let rep = TokenSpendAggregator.buildReport(from: bundle, span: .allTime, now: Date(timeIntervalSince1970: 1_796_299_200))
        XCTAssertEqual(rep.unpricedTokens, 0)
        XCTAssertGreaterThan(rep.totalCost.total, 0.5)

        // 3. Effort slashes (`gpt-5.4/xhigh`), provider prefixes (`krill/grok-4.5`), Antigravity internal aliases, WorkBuddy `-free`
        let mustResolve = [
            "gpt-5.4/xhigh",
            "openai/gpt-5.4/high",
            "krill/grok-4.5",
            "codex-auto-review",
            "gpt-reserve",
            "gpt-oss-120b-medium",
            "gemini-3-flash-b",
            "gemini-3.8-flash-n",
            "gemini-flash-worker-agy",
            "gemini-pro-orchestrator",
            "gemini-pro-orchestrator-argon",
            "mimo-v2.5-pro",
            "hy3",
            "hy4-free",
            "hy4-flash-free",
            "deepseek-flash",
            "gemini-3.7-flash-high",
            "grok-4.20-reasoning",
            "glm-5.3",
            "kimi-k3.1-pro",
            "minimax-m4",
        ]
        for modelID in mustResolve {
            XCTAssertNotNil(TokenSpendPricing.resolve(modelID), "Expected pricing resolution for \(modelID)")
        }
        XCTAssertEqual(TokenSpendPricing.resolve("gpt-5.4/xhigh")?.canonicalKey, "gpt-5.4")
        XCTAssertEqual(TokenSpendCurrency.cny.format(200_000, cnyPerUSD: 7.25, compact: true), "¥1.45M")
        XCTAssertEqual(TokenSpendCurrency.cny.format(25_000, cnyPerUSD: 7.25, compact: true), "¥181k")
    }

    @MainActor
    func testPOSIXScannerSymlinkSafetyAccountDiscoveryCacheAndStoreMemoization() throws {
        let tmp = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tmp) }

        // 1. Symlinked session directory + cyclic symlink must resolve real `.jsonl` once without infinite recursion
        let externalSessions = tmp.appendingPathComponent("external-ssd/claude-p1", isDirectory: true)
        try FileManager.default.createDirectory(at: externalSessions, withIntermediateDirectories: true)
        try """
        {"type":"assistant","timestamp":"2026-12-10T10:00:00Z","message":{"id":"sym_1","model":"claude-opus-5-5","usage":{"input_tokens":1000,"cache_creation_input_tokens":0,"cache_read_input_tokens":9000,"output_tokens":200}}}
        """.write(to: externalSessions.appendingPathComponent("s1.jsonl"), atomically: true, encoding: .utf8)
        // Create cyclic symlink inside `externalSessions` -> must not loop!
        try FileManager.default.createSymbolicLink(
            at: externalSessions.appendingPathComponent("cycle_loop"),
            withDestinationURL: externalSessions
        )

        let claudeRoot = tmp.appendingPathComponent(".claude/projects", isDirectory: true)
        try FileManager.default.createDirectory(at: claudeRoot, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: claudeRoot.appendingPathComponent("linked-proj"),
            withDestinationURL: externalSessions
        )

        // 2. Account discovery fingerprint cache must return cached hit when unchanged and bust immediately on auth file change
        let reg = TokenSpendAccountRegistry(fileURL: tmp.appendingPathComponent("accounts.json"))
        let claudeAuth = tmp.appendingPathComponent(".claude.json")
        try #"{"oauthAccount":{"emailAddress":"first@kalamos.dev","organizationName":"Max"}}"#.write(
            to: claudeAuth, atomically: true, encoding: .utf8
        )
        let d1 = TokenSpendAccountRegistry.discoverLocalAccounts(home: tmp, registry: reg)
        XCTAssertEqual(d1.activeByClient[.claudeCode], "claude_code:first@kalamos.dev")

        // Cached hit (<0.05ms)
        let d2 = TokenSpendAccountRegistry.discoverLocalAccounts(home: tmp, registry: reg)
        XCTAssertEqual(d2.activeByClient[.claudeCode], "claude_code:first@kalamos.dev")

        // Mutate `.claude.json` with distinct size + content -> fingerprint changes -> cache busts immediately!
        try #"{"oauthAccount":{"emailAddress":"second-switched@kalamos.dev","organizationName":"Pro"}}"#.write(
            to: claudeAuth, atomically: true, encoding: .utf8
        )
        let d3 = TokenSpendAccountRegistry.discoverLocalAccounts(home: tmp, registry: reg)
        XCTAssertEqual(d3.activeByClient[.claudeCode], "claude_code:second-switched@kalamos.dev")
        XCTAssertEqual(d3.profiles.count, 2, "Both original and newly switched account must remain preserved")

        // 3. Full scan via POSIX `readdir` + `TokenSpendStore` `O(1)` memoized span switching
        let bundle = TokenSpendAggregator.scanLocal(home: tmp, environment: [:], cacheURL: nil, registry: reg)
        let store = TokenSpendStore()
        store.loadBundle(bundle, span: .thisYear)
        XCTAssertEqual(store.report.totalTokens.total, 10_200)
        let ytdReport1 = store.report
        store.selectedSpan = .sevenDays
        store.selectedSpan = .thisYear
        XCTAssertEqual(store.report, ytdReport1)
    }

    @MainActor
    func testBackgroundFiltersKeepOnlyLatestAccountAndReuseCachedTotals() async throws {
        let now = Date()
        let store = TokenSpendStore(backgroundReports: true)
        let events = [
            TokenSpendEvent(timestamp: now, client: .codex, modelID: "gpt-5.4",
                            tokens: TokenBreakdown(input: 100, output: 21), accountID: "codex:first"),
            TokenSpendEvent(timestamp: now, client: .codex, modelID: "gpt-5.4",
                            tokens: TokenBreakdown(input: 300, output: 23), accountID: "codex:second")
        ]
        let bundle = TokenSpendAggregator.ScanBundle(clientResults: [
            .init(client: .codex, events: events, filesScanned: 1, rawEvents: events.count)
        ])
        store.loadBundle(bundle)
        let all = store.report
        XCTAssertEqual(all.totalTokens.total, 444)
        store.accountFilter = "codex:first"
        XCTAssertTrue(store.isPreparingReport)
        store.accountFilter = "codex:second"
        XCTAssertEqual(store.report.accountFilter, "codex:second")
        XCTAssertEqual(store.report.totalTokens.total, 0, "Do not display the previous account while computing")
        for _ in 0..<200 where store.isPreparingReport { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertFalse(store.isPreparingReport)
        XCTAssertEqual(store.report.accountFilter, "codex:second")
        XCTAssertEqual(store.report.totalTokens.total, 323)
        store.accountFilter = nil
        XCTAssertFalse(store.isPreparingReport)
        XCTAssertEqual(store.report, all)

        // Replacing the input while a filter is pending invalidates the old task.
        store.accountFilter = "codex:first"
        XCTAssertTrue(store.isPreparingReport)
        store.loadBundle(.init(clientResults: [.init(client: .codex, events: [events[1]])]))
        await Task.yield()
        XCTAssertFalse(store.isPreparingReport)
        XCTAssertEqual(store.report.totalTokens.total, 0)
    }

    @MainActor
    func testRapidSpanChangesKeepTheLastCompletePeriodOnlyForTheSameScope() async throws {
        let store = TokenSpendStore(backgroundReports: true)
        let now = Date()
        let older = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: -10, to: now))
        let events = [
            TokenSpendEvent(timestamp: now, client: .codex, modelID: "gpt-5.4",
                            tokens: TokenBreakdown(input: 17), accountID: "codex:first"),
            TokenSpendEvent(timestamp: older, client: .codex, modelID: "gpt-5.4",
                            tokens: TokenBreakdown(input: 53), accountID: "codex:second")
        ]
        store.loadBundle(.init(clientResults: [
            .init(client: .codex, events: events, filesScanned: 1, rawEvents: events.count)
        ]), span: .today)

        store.selectedSpan = .allTime
        XCTAssertTrue(store.isSwitchingSpan)
        XCTAssertEqual(store.report.span, .today)
        XCTAssertEqual(store.report.totalTokens.total, 17)
        store.selectedSpan = .sevenDays
        store.selectedSpan = .thirtyDays
        store.accountFilter = "codex:second"
        XCTAssertFalse(store.isSwitchingSpan)
        XCTAssertTrue(store.isPreparingReport)
        for _ in 0..<200 where store.isPreparingReport { try await Task.sleep(for: .milliseconds(2)) }
        XCTAssertEqual(store.report.span, .thirtyDays)
        XCTAssertEqual(store.report.accountFilter, "codex:second")
        XCTAssertEqual(store.report.totalTokens.total, 53)

        // Wait for the worker to finish warming this scope, then switch
        // repeatedly without a pending report or a cross-account total.
        for _ in 0..<250 where !store.hasCachedAllSpans { try await Task.sleep(for: .milliseconds(4)) }
        XCTAssertTrue(store.hasCachedAllSpans)
        let heatmap = store.report.heatmapDays
        for index in 0..<40 {
            let span = TokenSpendSpan.allCases[index % TokenSpendSpan.allCases.count]
            store.selectedSpan = span
            XCTAssertFalse(store.isPreparingReport)
            XCTAssertEqual(store.report.span, span)
            XCTAssertEqual(store.report.heatmapDays, heatmap)
            XCTAssertEqual(store.report.accountFilter, "codex:second")
            if span == .today || span == .sevenDays { XCTAssertEqual(store.report.totalTokens.total, 0) }
            if span == .thirtyDays || span == .allTime { XCTAssertEqual(store.report.totalTokens.total, 53) }
        }
        store.accountFilter = nil
        store.selectedSpan = .today
        XCTAssertEqual(store.report.totalTokens.total, 17)
        XCTAssertNil(store.report.accountFilter)
    }

    // MARK: - Helpers

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("agentgauge-spend-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func createSQLite(at url: URL, sql: String) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var errMsg: UnsafeMutablePointer<CChar>?
        let rc = sqlite3_exec(db, sql, nil, nil, &errMsg)
        if rc != SQLITE_OK {
            let msg = errMsg.map { String(cString: $0) } ?? "unknown sqlite error"
            sqlite3_free(errMsg)
            XCTFail("SQLite exec failed: \(msg)")
        }
    }
}
