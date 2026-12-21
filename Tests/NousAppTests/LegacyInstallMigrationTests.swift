import XCTest
@testable import NousApp

final class LegacyInstallMigrationTests: XCTestCase {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    @MainActor func testSuccessAndRollback() async throws {
        let root = try makeTempDir()
        let src = root.appendingPathComponent("AgentGauge.app"), dst = root.appendingPathComponent("Nous.app")
        try FileManager.default.createDirectory(at: src, withIntermediateDirectories: true)
        let id = try XCTUnwrap(LegacyInstallMigration.regularDirIdentity(src.path))

        let failed = await LegacyInstallMigration.migrate(from: src.path, to: dst.path, expected: id) { _ in false }
        XCTAssertFalse(failed)
        XCTAssertEqual(LegacyInstallMigration.regularDirIdentity(src.path), id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dst.path))

        let ok = await LegacyInstallMigration.migrate(from: src.path, to: dst.path, expected: id) { _ in true }
        XCTAssertTrue(ok)
        XCTAssertEqual(LegacyInstallMigration.regularDirIdentity(dst.path), id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: src.path))
    }

    @MainActor func testGuardsSymlinkConflictMismatchAndReplacedSource() async throws {
        let root = try makeTempDir(), fm = FileManager.default
        let src = root.appendingPathComponent("AgentGauge.app"), dst = root.appendingPathComponent("Nous.app")
        let other = root.appendingPathComponent("Other.app"), link = root.appendingPathComponent("Link.app")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try fm.createSymbolicLink(at: link, withDestinationURL: src)
        let srcID = try XCTUnwrap(LegacyInstallMigration.regularDirIdentity(src.path))
        let otherID = try XCTUnwrap(LegacyInstallMigration.regularDirIdentity(other.path))

        XCTAssertNil(LegacyInstallMigration.regularDirIdentity(link.path))
        let samePath = await LegacyInstallMigration.migrate(from: src.path, to: src.path, expected: srcID) { _ in true }
        let replaced = await LegacyInstallMigration.migrate(from: src.path, to: dst.path, expected: otherID) { _ in true }
        XCTAssertFalse(samePath || replaced)

        try fm.createSymbolicLink(at: dst, withDestinationURL: other)
        let dstSymlink = await LegacyInstallMigration.migrate(from: src.path, to: dst.path, expected: srcID) { _ in true }
        XCTAssertFalse(dstSymlink)
        try fm.removeItem(at: dst)
        try fm.createDirectory(at: dst, withIntermediateDirectories: true)
        let conflict = await LegacyInstallMigration.migrate(from: src.path, to: dst.path, expected: srcID) { _ in true }
        XCTAssertFalse(conflict)
        XCTAssertEqual(LegacyInstallMigration.regularDirIdentity(src.path), srcID)
    }
}
