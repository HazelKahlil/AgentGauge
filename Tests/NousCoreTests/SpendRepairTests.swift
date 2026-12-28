import Foundation
import SQLite3
import XCTest
@testable import NousCore

final class SpendRepairTests: XCTestCase {
    private func fixture() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        addTeardownBlock { try FileManager.default.removeItem(at: dir) }
        return dir
    }

    func testCockpitEmailRequiresPositiveIdentityMatch() throws {
        let old = "codex:old@example.test"
        for (live, hint, expected) in [
            ("new", "", "codex:new"), ("", "old", nil), ("", "", nil),
            ("new", "old", "codex:new"), (" NEW ", "new", old)
        ] {
            let dir = try fixture()
            let registry = TokenSpendAccountRegistry(fileURL: nil)
            registry.upsertProfile(client: .codex, identifier: "old@example.test", markActive: true)
            try JSONSerialization.data(withJSONObject: ["credential_account_id": hint, "email": "old@example.test"])
                .write(to: dir.appendingPathComponent(".codex/.cockpit_codex_auth.json"))
            try JSONSerialization.data(withJSONObject: ["account_id": live])
                .write(to: dir.appendingPathComponent(".codex/auth.json"))
            let found = TokenSpendAccountRegistry.discoverLocalAccounts(home: dir, registry: registry)
            XCTAssertTrue(found.activeByClient[.codex] == expected)
            XCTAssertTrue(registry.activeAccountKey(for: .codex) == expected)
            XCTAssertTrue(found.profiles[old]?.isActive == (expected == old))
            if !live.isEmpty { XCTAssertTrue(found.aliases["codex:new"] == expected) }
        }
    }

    func testConcurrentLedgerUpdatesSurviveReload() throws {
        let dir = try fixture()
        let a = dir.appendingPathComponent("accounts.json"), b = dir.appendingPathComponent("activity.json")
        let registry = TokenSpendAccountRegistry(fileURL: a)
        let profiles = CodexProfileActivityStore(fileURL: b)
        let gate = DispatchSemaphore(value: 0), ready = DispatchGroup(), done = DispatchGroup()
        for worker in 0..<2 {
            ready.enter()
            DispatchQueue.global().async(group: done) {
                ready.leave()
                gate.wait()
                for i in 0..<12 {
                    let id = "\(worker)-\(i)"
                    registry.upsertProfile(client: .codex, identifier: id, aliasRawID: "alias-\(id)", markActive: true)
                    profiles.upsert(.init(accountKey: "codex:one", dailyTokensByDate: ["2026-01-\(worker + 10)": i]))
                    profiles.upsert(.init(accountKey: "codex:" + id, lifetimeTokens: i))
                }
            }
        }
        XCTAssertTrue(ready.wait(timeout: .now() + 3) == .success)
        gate.signal()
        gate.signal()
        guard done.wait(timeout: .now() + 6) == .success else { return XCTFail("Writers stalled") }
        let disk = TokenSpendAccountRegistry(fileURL: a)
        XCTAssertTrue(disk.allProfiles() == registry.allProfiles())
        XCTAssertTrue(disk.allAliases() == registry.allAliases())
        let reloaded = CodexProfileActivityStore(fileURL: b)
        XCTAssertTrue(reloaded.allActivities() == profiles.allActivities())
        XCTAssertEqual(reloaded.activity(for: "codex:one")?.lifetimeTokens, 22)
        for url in [a, b] {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            XCTAssertEqual(attrs[.posixPermissions] as? Int, 0o600)
        }
    }

    func testFourEqualModelWeightsSplitTwoTokens() throws {
        let home = try fixture()
        let file = home.appendingPathComponent(".codex/state_5.sqlite")
        var db: OpaquePointer?
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { return XCTFail("fixture open") }
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 10, hour: 12)))
        var sql = "CREATE TABLE threads(id TEXT, created_at INTEGER, tokens_used INTEGER, model TEXT, creator_account_id TEXT);"
        for model in ["d","b","c","a"] {
            sql += "INSERT INTO threads VALUES ('\(model)', \(Int(date.timeIntervalSince1970)),1,'\(model)','one');"
        }
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        sqlite3_close(db)
        XCTAssertTrue(rc == SQLITE_OK)
        let account = "codex:one"
        let profiles = [account: CodexAccountProfileActivity(accountKey: account, dailyTokensByDate: ["2026-01-10": 2])]
        let result = TokenSpendReaders.scanCodex(home: home, accounts: .init(aliases: [account: account]), codexProfiles: profiles)
        XCTAssertEqual(result.events.reduce(0) { $0 + $1.tokens.total }, 2)
        XCTAssertTrue(result.events.map(\.modelID) == ["a", "b"])
    }

    func testFourEqualDailyGapsSplitTwoRemainingTokens() throws {
        let dir = try fixture()
        let sessions = dir.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let usage = """
        {"type":"turn_context","payload":{"model":"gpt-5.4"}}
        {"timestamp":"2026-01-06T12:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":2,"output_tokens":0,"total_tokens":2}}}}
        """
        try Data(usage.utf8).write(to: sessions.appendingPathComponent("rollout-one.jsonl"))
        let key = "codex:fixture"
        let profile = CodexAccountProfileActivity(accountKey: key, dailyTokensByDate: [
            "2026-01-10": 1, "2026-01-11": 1, "2026-01-12": 1, "2026-01-13": 1
        ])
        let scan = TokenSpendReaders.scanCodex(home: dir, accounts: .init(activeByClient: [.codex: key]),
                                               codexProfiles: [key: profile])
        XCTAssertEqual(scan.events.reduce(0) { $0 + $1.tokens.total }, 4)
        XCTAssertEqual(scan.events.filter(\.isPartial).map { Calendar.current.component(.day, from: $0.timestamp) }, [10,11])
    }

    func testEmptyRolloutCannotBlockDatabaseRecovery() throws {
        let dir = try fixture()
        let sessions = dir.appendingPathComponent(".codex/sessions")
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        let rollout = sessions.appendingPathComponent("rollout-one.jsonl")
        try Data().write(to: rollout)
        let file = dir.appendingPathComponent(".codex/state_5.sqlite")
        var db: OpaquePointer?
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { return XCTFail("fixture open") }
        let sql = """
        CREATE TABLE threads(id TEXT, rollout_path TEXT, created_at INTEGER, tokens_used INTEGER, model TEXT);
        INSERT INTO threads VALUES ('one', 'rollout-one.jsonl', 1768046400, 7, 'gpt-5.4');
        """
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        sqlite3_close(db)
        XCTAssertTrue(rc == SQLITE_OK)
        let cache = LockedTokenSpendFileCache(.init())
        for _ in 0..<2 {
            let scan = TokenSpendReaders.scanCodex(home: dir, cache: cache, codexProfiles: [:])
            XCTAssertEqual(scan.events.reduce(0) { $0 + $1.tokens.total }, 7)
        }
        let recovered = """
        {"type":"turn_context","payload":{"model":"gpt-5.4"}}
        {"timestamp":"2026-01-10T12:00:00Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":9,"total_tokens":9}}}}
        """
        try Data(recovered.utf8).write(to: rollout)
        let next = TokenSpendReaders.scanCodex(home: dir, cache: cache, codexProfiles: [:])
        XCTAssertEqual(next.events.reduce(0) { $0 + $1.tokens.total }, 9)
    }

    func testStableConservingAllocation() {
        for weights in [[1,1,1,1], [0,1,4,0,9], [5,2,2,5], [Int.max - 1,1]] {
            for total in [0,1,2,3,5,12,101,Int.max] {
                let parts = TokenSpendReaders.allocate(total, weights: weights)
                XCTAssertTrue(parts.allSatisfy { $0 >= 0 })
                XCTAssertEqual(parts.reduce(0, +), total)
                XCTAssertEqual(parts, TokenSpendReaders.allocate(total, weights: weights))
            }
        }
        XCTAssertEqual(TokenSpendReaders.allocate(2, weights: [1,1,1,1]), [1,1,0,0])
    }

    func testTransientReadRetriesSameFingerprintThenCaches() throws {
        let file = try fixture().appendingPathComponent("one.jsonl")
        try Data(#"{"timestamp":"2026-01-10T12:00:00Z","model":"qwen3-coder","usage":{"input":7}}"#.utf8).write(to: file)
        let cache = LockedTokenSpendFileCache(.init())
        let fp = try XCTUnwrap(TokenSpendFileCache.fingerprint(for: file))
        let key = TokenSpendClient.qwenCode.rawValue + ":" + file.standardizedFileURL.path
        let miss = TokenSpendReaders.scanGenericAssistantUsageJSONL(files: [file], client: .qwenCode, cache: cache) { _ in
            throw CocoaError(.fileReadUnknown)
        }
        XCTAssertTrue(miss.events.isEmpty)
        XCTAssertTrue(cache.simpleEntry(for: key, fingerprint: fp) == nil)
        let next = TokenSpendReaders.scanGenericAssistantUsageJSONL(files: [file], client: .qwenCode, cache: cache)
        XCTAssertEqual(next.events.first?.tokens.total, 7)
        let hit = TokenSpendReaders.scanGenericAssistantUsageJSONL(files: [file], client: .qwenCode, cache: cache) { _ in
            XCTFail("Successful read should hit cache")
            return Data()
        }
        XCTAssertEqual(hit.events.first?.tokens.total, 7)
    }

    func testFailedSQLiteStepDoesNotCachePartialThreads() throws {
        let home = try fixture()
        let file = home.appendingPathComponent(".codex/state_5.sqlite")
        var db: OpaquePointer?
        guard sqlite3_open(file.path, &db) == SQLITE_OK else { return XCTFail("fixture open") }
        let sql = """
        CREATE VIEW threads AS SELECT 'one' AS id, 1768046400 AS created_at, 7 AS tokens_used
        UNION ALL SELECT 'two', 1768046400, abs(-9223372036854775808);
        """
        let rc = sqlite3_exec(db, sql, nil, nil, nil)
        sqlite3_close(db)
        XCTAssertTrue(rc == SQLITE_OK)
        let cache = LockedTokenSpendFileCache(.init())
        let fp = try XCTUnwrap(TokenSpendFileCache.fingerprint(for: file, includeSQLiteWAL: true))
        let result = TokenSpendReaders.scanCodex(home: home, cache: cache, codexProfiles: [:])
        XCTAssertTrue(result.events.isEmpty)
        XCTAssertFalse(cache.hasHistoricalCodexThreads)
        XCTAssertTrue(cache.codexStateDBEntry(for: file.standardizedFileURL.path, fingerprint: fp) == nil)
    }

    func testUnreadableJSONDoesNotCacheAnEmptyLedger() throws {
        let dir = try fixture()
        let file = dir.appendingPathComponent(".local/share/amp/threads/one.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{".utf8).write(to: file)
        let cache = LockedTokenSpendFileCache(.init())
        let fp = try XCTUnwrap(TokenSpendFileCache.fingerprint(for: file))
        _ = TokenSpendReaders.scanAmp(home: dir, cache: cache)
        XCTAssertTrue(cache.simpleEntry(for: "amp:" + file.standardizedFileURL.path, fingerprint: fp) == nil)
    }
}
