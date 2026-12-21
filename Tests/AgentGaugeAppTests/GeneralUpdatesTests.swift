import AgentGaugeCore
import XCTest
@testable import AgentGaugeApp

final class GeneralUpdatesTests: XCTestCase {
    private let release = ReleaseManifest(version: "9.9.9", build: 999, zipUrl: "https://example.invalid/test.zip")

    func testManualCheckAndFailureRecovery() {
        XCTAssertEqual(UpdateRowAction(.idle), .check)
        XCTAssertEqual(UpdateRowAction(.upToDate(checkedAt: Date())), .check)
        XCTAssertEqual(UpdateRowAction(.failed("Offline", retryable: nil)), .check)
    }

    func testAvailableAndRetryableUpdatesRequireReview() {
        XCTAssertEqual(UpdateRowAction(.available(release)), .inspect)
        XCTAssertEqual(UpdateRowAction(.failed("Interrupted", retryable: release)), .inspect)
    }

    func testUpdateOperationsBlockReentry() {
        XCTAssertEqual(UpdateRowAction(.checking), .busy)
        XCTAssertEqual(UpdateRowAction(.downloading(release, progress: 0.5)), .busy)
        XCTAssertEqual(UpdateRowAction(.installing(release)), .busy)
    }

    func testUpdateReminderSurvivesPollsAndRespectsSnooze() throws {
        let suite = "NousReminder-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        let state = UpdateState.available(release)
        let due = now.addingTimeInterval(72 * 3600)
        UpdateReminder.observe(state, defaults: defaults, now: now)
        UpdateReminder.observe(state, defaults: defaults, now: due.addingTimeInterval(-5))
        XCTAssertNil(UpdateReminder.take(state, automatic: true, defaults: defaults, now: due.addingTimeInterval(-1)))
        XCTAssertNil(UpdateReminder.take(state, automatic: false, defaults: defaults, now: due))
        for busy in [UpdateState.checking, .downloading(release, progress: 0.4), .installing(release),
                     .failed("Offline", retryable: release)] {
            XCTAssertNil(UpdateReminder.take(busy, automatic: true, defaults: defaults, now: due))
        }
        XCTAssertEqual(UpdateReminder.take(state, automatic: true, defaults: defaults, now: due), release.version)
        let next = due.addingTimeInterval(7 * 86400)
        XCTAssertNil(UpdateReminder.take(state, automatic: true, defaults: defaults, now: next.addingTimeInterval(-1)))
        XCTAssertEqual(UpdateReminder.take(state, automatic: true, defaults: defaults, now: next), release.version)
    }

    func testReminderResetsOnNewBuildAndIgnoresUnsignedOrStaleReleases() throws {
        let suite = "NousReminder-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = Date().addingTimeInterval(-14 * 86400)
        let rebuild = ReleaseManifest(version: release.version, build: release.build + 1, zipUrl: release.zipUrl)
        let unsigned = ReleaseManifest(version: release.version, build: release.build, zipUrl: release.zipUrl, isFromSignedFeed: false)
        UpdateReminder.observe(.available(unsigned), defaults: defaults, now: old)
        XCTAssertNil(UpdateReminder.take(.available(release), automatic: true, defaults: defaults))
        UpdateReminder.observe(.available(release), defaults: defaults, now: old)
        XCTAssertNil(UpdateReminder.take(.available(unsigned), automatic: true, defaults: defaults))
        UpdateReminder.observe(.available(rebuild), defaults: defaults)
        XCTAssertNil(UpdateReminder.take(.available(rebuild), automatic: true, defaults: defaults))
        UpdateReminder.observe(.available(release), defaults: defaults, now: old)
        UpdateReminder.observe(.upToDate(checkedAt: .now), defaults: defaults)
        XCTAssertNil(UpdateReminder.take(.available(release), automatic: true, defaults: defaults))
    }
}
