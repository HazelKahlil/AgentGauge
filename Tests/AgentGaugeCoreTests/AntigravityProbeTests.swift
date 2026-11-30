import Foundation
import XCTest
@testable import AgentGaugeCore

final class AntigravityProbeTests: XCTestCase {
    func testWakeRejectsExpiredQuotaAndCannotReviveAnEvictedReading() {
        let cache = AntigravityEndpointCache()
        func seed(age: TimeInterval, reset: Date?) {
            let bucket = ParsedAGYBucket(key: "gemini", pool: .gemini, isWeekly: false, is5h: true,
                                         label: "Gemini", percent: 42, resetsAt: reset, resetText: nil)
            cache.setPayload(CachedAGYPayload(email: nil, planTier: nil, cliFallbackPool: .gemini,
                                              buckets: [bucket], fetchedAt: Date(timeIntervalSinceNow: -age)))
        }
        seed(age: 0, reset: nil)
        XCTAssertNotNil(cache.peekUnexpiredPayload())
        seed(age: 0, reset: Date(timeIntervalSinceNow: -1))
        XCTAssertNil(cache.peekUnexpiredPayload())
        seed(age: 901, reset: nil)
        XCTAssertNil(cache.peekUnexpiredPayload())
        seed(age: 80, reset: nil)
        XCTAssertNil(cache.getPayload(isAppRunning: true, isWorking: true, latestActivityMtime: nil))
        XCTAssertNil(cache.peekUnexpiredPayload())
    }

    func testStatusProbeReportsAnEarlyCLIExit() throws {
        let executable = try cliFixture("agy-early-exit")
        let cli = ResolvedCLI(path: executable.path, searchPath: "/usr/bin:/bin")
        XCTAssertThrowsError(try AntigravityProvider.fetchViaDocumentedAGYStatusLine(cli: cli)) { error in
            guard case AGYProbeError.exited(9) = error else { return XCTFail("Unexpected error: \(error)") }
        }
    }

    func testStatusProbeKeepsTheLastQuotaWrittenBeforeExit() throws {
        let executable = try cliFixture("agy-final-status")
        let cli = ResolvedCLI(path: executable.path, searchPath: "/usr/bin:/bin")
        let payload = try AntigravityProvider.fetchViaDocumentedAGYStatusLine(cli: cli)
        XCTAssertEqual(payload.buckets.map(\.percent), [37])
    }
}
