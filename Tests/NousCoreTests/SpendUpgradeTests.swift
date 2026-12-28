import Foundation
import XCTest
@testable import NousCore

final class SpendUpgradeTests: XCTestCase {
    func testExactAntigravityAliasesPreferSpecificLivePricesAndPreserveUnknownVariants() throws {
        let carbon = "gemini-4-carbon-ultra-a"
        let helium = "gemini-4-helium"
        let family = try XCTUnwrap(TokenSpendPricing.resolve("gemini-4-carbon"))
        let fallback = try XCTUnwrap(TokenSpendPricing.resolve(helium))
        XCTAssertEqual(fallback.canonicalKey, "gemini-helium")
        XCTAssertEqual(fallback.pricing.cacheReadPerMillion, 0.075)
        XCTAssertEqual(TokenSpendPricing.resolve(carbon)?.pricing, family.pricing)
        XCTAssertEqual(TokenSpendPricing.resolve(carbon, extraCatalog: [carbon: fallback.pricing])?.pricing,
                       fallback.pricing)
        XCTAssertEqual(TokenSpendPricing.resolve(helium, extraCatalog: ["gemini-helium": family.pricing])?.pricing,
                       family.pricing)
        XCTAssertNil(TokenSpendPricing.resolve("gemini-4-carbon-ultra-unknown"))
        XCTAssertNil(TokenSpendPricing.resolve("gemini-4-helium-unknown"))
    }

    private func home() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    func testMissingOrTruncatedAuthClearsActiveFlagWithoutLosingHistory() throws {
        let root = try home()
        let disk = root.appendingPathComponent("accounts.json")
        let auth = root.appendingPathComponent(".codex/auth.json")
        let registry = TokenSpendAccountRegistry(fileURL: disk)
        func discover() -> TokenSpendAccountRegistry.DiscoveredAccounts {
            TokenSpendAccountRegistry.discoverLocalAccounts(home: root, registry: registry)
        }
        for missing in [true, false] {
            try Data(#"{"account_id":"a"}"#.utf8).write(to: auth, options: .atomic)
            XCTAssertEqual(discover().activeByClient[.codex], "codex:a")
            if missing { try FileManager.default.removeItem(at: auth) }
            else { try Data("{".utf8).write(to: auth) }
            let scan = discover()
            XCTAssertNil(scan.activeByClient[.codex])
            XCTAssertEqual(scan.profiles["codex:a"]?.isActive, false)
            let reloaded = TokenSpendAccountRegistry(fileURL: disk)
            XCTAssertNil(reloaded.activeAccountKey(for: .codex))
            XCTAssertNotNil(reloaded.allProfiles()["codex:a"])
        }
    }

    func testAtomicReplacementWithSameSizeAndMtimeInvalidatesAuthAndUsage() throws {
        let root = try home()
        let auth = root.appendingPathComponent(".codex/auth.json")
        let registry = TokenSpendAccountRegistry(fileURL: nil)
        let cache = LockedTokenSpendFileCache(.init())
        let file = root.appendingPathComponent("usage.jsonl")
        let date = Date(timeIntervalSince1970: 1_774_000_000)
        for n in [1, 2] {
            try Data(#"{"account_id":"\#(n)"}"#.utf8).write(to: auth, options: .atomic)
            let line = #"{"timestamp":"2026-01-10T12:00:00Z","model":"qwen3-coder","usage":{"input":\#(n)}}"#
            try Data(line.utf8).write(to: file, options: .atomic)
            for url in [auth, file] {
                try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
            }
            let accounts = TokenSpendAccountRegistry.discoverLocalAccounts(home: root, registry: registry)
            XCTAssertEqual(accounts.activeByClient[.codex], "codex:\(n)")
            let result = TokenSpendReaders.scanGenericAssistantUsageJSONL(files: [file], client: .qwenCode, cache: cache)
            XCTAssertEqual(result.events.first?.tokens.total, n)
        }
    }

    func testFailedCacheWriteRetriesWithoutFurtherMutations() throws {
        let root = try home()
        let blocked = root.appendingPathComponent("blocked")
        try Data().write(to: blocked)
        let file = blocked.appendingPathComponent("ledger.bplist")
        let cache = LockedTokenSpendFileCache(.init())
        _ = cache.resolveOrPinAccount(for: "session", fallback: "codex:one")
        cache.pruneAndSaveIfDirty(to: file)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        try FileManager.default.removeItem(at: blocked)
        cache.pruneAndSaveIfDirty(to: file)
        XCTAssertEqual(TokenSpendFileCache.load(from: file).fileAccountBindings["session"], "codex:one")
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int, 0o600)
    }

    func testLegacyCacheRetainsBindingsAndOnlyReusesUnchangedRows() throws {
        let root = try home()
        let file = root.appendingPathComponent("usage.jsonl")
        let disk = root.appendingPathComponent("old.bplist")
        try Data("old".utf8).write(to: file)
        let date = Date(timeIntervalSince1970: 1_774_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        let fp = try XCTUnwrap(TokenSpendFileCache.fingerprint(for: file))
        let oldFP = TokenSpendFileCache.FileFingerprint(size: fp.size, mtimeNs: fp.mtimeNs)
        var old = TokenSpendFileCache()
        old.fileAccountBindings["session"] = "codex:one"
        let event = TokenSpendEvent(timestamp: date, client: .piAgent, modelID: "gpt-5.4", tokens: .init(input: 7))
        old.simpleFiles["file"] = .init(fingerprint: oldFP, events: [event], rawEvents: 1, duplicatesDropped: 0, readCompleted: nil)
        old.simpleFiles["empty"] = .init(fingerprint: oldFP, events: [], rawEvents: 0, duplicatesDropped: 0, readCompleted: nil)
        XCTAssertTrue(old.save(to: disk))
        let ledger = TokenSpendFileCache.load(from: disk)
        let cache = LockedTokenSpendFileCache(ledger)
        XCTAssertEqual(cache.pinnedAccount(for: "session"), "codex:one")
        XCTAssertEqual(cache.simpleEntry(for: "file", fingerprint: fp)?.events, [event])
        XCTAssertNil(cache.simpleEntry(for: "empty", fingerprint: fp))
        try Data("new".utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
        XCTAssertTrue(ledger.save(to: disk))
        let second = LockedTokenSpendFileCache(TokenSpendFileCache.load(from: disk))
        XCTAssertNil(second.simpleEntry(for: "file", fingerprint: try XCTUnwrap(TokenSpendFileCache.fingerprint(for: file))))
    }

    func testMismatchedCodexTokensDoNotJoinAccounts() throws {
        let identity = ["email": "first@example.test"]
        let account = ["https://api.openai.com/auth": ["chatgpt_account_id": "a"]]
        let other = ["https://api.openai.com/auth": ["chatgpt_account_id": "b"]]
        XCTAssertNil(TokenSpendAccountRegistry.codexClaims(id: account, access: other))
        XCTAssertNil(TokenSpendAccountRegistry.codexClaims(id: identity, access: ["email": "second@example.test"]))
        let matched = TokenSpendAccountRegistry.codexClaims(id: identity, access: account)
        XCTAssertTrue(matched?.email == "first@example.test" && matched?.accountID == "a")
    }

    func testRenamedCodexArchiveCountsOneCumulativeSession() throws {
        let root = try home()
        for (folder, count) in [("sessions", 9), ("archived_sessions", 5)] {
            let dir = root.appendingPathComponent(".codex/" + folder)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let text = """
            {"type":"session_meta","payload":{"id":"same-session","model":"gpt-5.4"}}
            {"timestamp":"2026-01-10T12:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\(count),"total_tokens":\(count)}}}}
            """
            try Data(text.utf8).write(to: dir.appendingPathComponent("rollout-\(count).jsonl"))
        }
        let cache = LockedTokenSpendFileCache(.init())
        for _ in 0..<2 {
            let result = TokenSpendReaders.scanCodex(home: root, cache: cache, codexProfiles: [:])
            XCTAssertEqual(result.events.map(\.tokens.total), [9])
            XCTAssertEqual(result.duplicatesDropped, 1)
        }
    }

    func testPiLongEscapedUsageAndAssistantAfterToolResult() throws {
        let root = try home()
        let folder = root.appendingPathComponent(".pi/agent/sessions")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let text = #"""
        {"type":"message","message":{"role":"toolResult","text":"\#(String(repeating:"a",count:1024))"}}
        {"type":"message","message":{"role":"assistant","timestamp":1782864000,"model":"gpt-5.4","text":"\#(String(repeating:"b",count:1024))","us\u0061ge":{"input":4}}}
        """#
        try Data(text.utf8).write(to: folder.appendingPathComponent("feed.jsonl"))
        XCTAssertEqual(TokenSpendReaders.scanPiAgent(home: root).events.map(\.tokens.total), [4])
    }
}
