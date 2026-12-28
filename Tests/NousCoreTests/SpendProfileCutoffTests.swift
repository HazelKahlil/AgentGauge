import Foundation
import SQLite3
import XCTest
@testable import NousCore

final class SpendProfileCutoffTests: XCTestCase {
    func testCutoffsArePerAccountAndCoveredRowsStillWeightGaps() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        let root = home.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let date = try XCTUnwrap(Calendar.current.date(from: DateComponents(year: 2026, month: 4, day: 2, hour: 12)))
        let ts = Int(date.timeIntervalSince1970)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(root.appendingPathComponent("state_5.sqlite").path, &db), SQLITE_OK)
        let sql = """
        CREATE TABLE threads(id TEXT, updated_at INTEGER, tokens_used INTEGER, model TEXT, creator_account_id TEXT);
        INSERT INTO threads VALUES ('x',\(ts),80,'gpt-5.4-mini','aa'),('y',\(ts),40,'gpt-5.4','bb'),
            ('z',\(ts),17,NULL,NULL),('zero',\(ts),0,'gpt-5.4','aa'),('unmatched',\(ts),13,NULL,'cc');
        """
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, nil), SQLITE_OK)
        sqlite3_close(db)
        let a = "codex:acct_aa", b = "codex:acct_bb"
        let profiles: [String: CodexAccountProfileActivity] = [
            a: .init(accountKey: a, dailyTokensByDate: ["2026-04-01": 0, "2026-04-02": 100]),
            b: .init(accountKey: b, dailyTokensByDate: ["2026-04-01": 50]),
            "codex:acct_cc": .init(accountKey: "codex:acct_cc")
        ]
        let cache = LockedTokenSpendFileCache(.init())
        let result = TokenSpendReaders.scanCodex(home: home, cache: cache, codexProfiles: profiles)
        XCTAssertEqual(result.duplicatesDropped, 2) // aa on its cutoff, legacy on global cutoff
        let exact = try XCTUnwrap(result.events.first { $0.accountID == a })
        XCTAssertEqual(exact.modelID, "gpt-5.4-mini")
        XCTAssertEqual(exact.tokens.total, 100)
        XCTAssertEqual(result.events.filter { $0.accountID == b }.reduce(0) { $0 + $1.tokens.total }, 90)
        XCTAssertEqual(result.events.reduce(0) { $0 + $1.tokens.total }, 203)
        let offline = TokenSpendReaders.scanCodex(home: home, cache: cache, codexProfiles: [:])
        XCTAssertEqual(offline.events.reduce(0) { $0 + $1.tokens.total }, 150)
        XCTAssertEqual(offline.events.first { $0.tokens.total == 17 }?.modelID, "gpt-5.4")
        let restored = TokenSpendReaders.scanCodex(home: home, cache: cache, codexProfiles: profiles)
        XCTAssertEqual(restored.events, result.events)
    }
}
