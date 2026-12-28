import CryptoKit
import Foundation
import XCTest
@testable import NousCore

final class SpendPiAppendTests: XCTestCase {
    func testIncompleteReadIsNeverAPrefixEvenWithMatchingDigest() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let folder = home.appendingPathComponent(".pi/agent/sessions")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("partial.jsonl")
        let key = "pi:\(file.standardizedFileURL.path)"
        let row = #"{"type":"message","message":{"role":"assistant","timestamp":1782864000,"model":"gpt-5.4","usage":{"input":7}}}"#
        let prefix = Data((row + "\n").utf8)
        try prefix.write(to: file)
        let fp = try XCTUnwrap(TokenSpendFileCache.fingerprint(for: file))
        try (prefix + prefix).write(to: file)
        for completed: Bool? in [nil, false] {
            let cache = LockedTokenSpendFileCache(.init())
            cache.storeSimple(.init(fingerprint: fp, events: [], rawEvents: 0, duplicatesDropped: 0,
                                    piCompleteDigest: Data(SHA256.hash(data: prefix)), readCompleted: completed), for: key)
            XCTAssertNil(cache.piAppendCandidate(for: key, size: fp.size * 2))
            let scan = TokenSpendReaders.scanPiAgent(home: home, cache: cache)
            XCTAssertEqual(scan.events.map(\.tokens.input), [7, 7])
            XCTAssertEqual(scan.rawEvents, 2)
        }
    }

    func testAppendRewriteTruncationAndSplitLineMatchFullRead() throws {
        let fm = FileManager.default
        let home = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: home) }
        let folder = home.appendingPathComponent(".pi/agent/sessions")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("sample.jsonl")
        let key = "pi:\(file.standardizedFileURL.path)"
        let ledger = home.appendingPathComponent("ledger.bplist")
        var cache = LockedTokenSpendFileCache(.init())
        func row(_ id: Int) -> String {
            #"{"type":"message","message":{"role":"assistant","responseId":"r\#(id)","timestamp":1782864000,"model":"gpt-5.4","usage":{"input":\#(id)}}}"#
        }
        func check(_ text: String, _ ids: [Int]) throws {
            let data = Data(text.utf8)
            try data.write(to: file, options: .atomic)
            cache.beginScanPass()
            let result = TokenSpendReaders.scanPiAgent(home: home, cache: cache)
            let full = TokenSpendReaders.scanPiAgent(home: home)
            XCTAssertEqual(result.events, full.events)
            XCTAssertEqual(result.events.map(\.tokens.input), ids)
            XCTAssertEqual(result.rawEvents, full.rawEvents)
            XCTAssertEqual(result.duplicatesDropped, full.duplicatesDropped)
            cache.pruneAndSaveIfDirty(to: ledger)
            let loaded = TokenSpendFileCache.load(from: ledger)
            let entry = try XCTUnwrap(loaded.simpleFiles[key])
            XCTAssertEqual(entry.piCompleteDigest, data.last == 10 ? Data(SHA256.hash(data: data)) : nil)
            cache = LockedTokenSpendFileCache(loaded)
        }
        let first = row(1) + "\r\n"
        try check(first, [1])
        let second = first + row(1) + "\n" + row(2) + "\n"
        try check(second, [1, 2])
        try check(second + "bad\n" + row(3) + "\n", [1, 2, 3])
        // Same path, larger file, different prefix (including an aligned newline).
        try check(row(4) + "\r\n" + String(repeating: "\n", count: 600) + row(5) + "\n", [4, 5])
        try check(row(6), [6])
        try check(row(6) + "invalid\n" + row(7) + "\n", [7])
        let part = String(row(8).dropLast(4))
        try check(part, [])
        try check(row(8) + "\n", [8])
        try check("", [])
        try check(first, [1])
        // Pre-upgrade cache without a digest is still readable, but never trusted as a prefix.
        var legacy = TokenSpendFileCache.load(from: ledger)
        legacy.simpleFiles[key]?.piCompleteDigest = nil
        legacy.save(to: ledger)
        cache = LockedTokenSpendFileCache(TokenSpendFileCache.load(from: ledger))
        try check(row(9) + "\r\n" + row(10) + "\n", [9, 10])
        // Another live file can repeat the same response. The global pass must
        // still see every raw record even after a verified append.
        let other = folder.appendingPathComponent("twin.jsonl")
        try Data((row(9) + "\n").utf8).write(to: other)
        let duplicate = TokenSpendReaders.scanPiAgent(home: home, cache: cache)
        XCTAssertEqual(duplicate.duplicatesDropped, 1)
        XCTAssertEqual(duplicate.rawEvents, 3)
        try fm.removeItem(at: other)
        try fm.removeItem(at: file)
        let archived = TokenSpendReaders.scanPiAgent(home: home, cache: cache)
        XCTAssertEqual(archived.events.map(\.tokens.input).sorted(), [9, 10])
        XCTAssertEqual(archived.duplicatesDropped, 1)
        let permissions = try fm.attributesOfItem(atPath: ledger.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }
}
