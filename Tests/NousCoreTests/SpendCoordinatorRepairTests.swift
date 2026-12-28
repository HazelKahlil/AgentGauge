import Foundation
import os
import XCTest
@testable import NousCore

// No provider, browser, or clock dependency. Release only after observing entry.
private final class Pause: Sendable {
    private let entered = OSAllocatedUnfairLock(initialState: false)
    private let gate = AsyncStream<Void>.makeStream()
    var waiting: Bool { entered.withLock { $0 } }

    func stop() async {
        entered.withLock { $0 = true }
        for await _ in gate.stream {}
    }

    func release() { gate.continuation.finish() }
}

private func sample(_ now: Date, tokens: Int) -> TokenSpendAggregator.ScanBundle {
    let event = TokenSpendEvent(timestamp: now, client: .codex, modelID: "gpt-5.4",
                                tokens: TokenBreakdown(input: tokens), accountID: "codex:fixture")
    return .init(scannedAt: now, clientResults: [.init(client: .codex, events: [event])])
}

@MainActor
final class SpendCoordinatorRepairTests: XCTestCase {
    private func waitUntil(_ ready: () -> Bool, line: UInt = #line) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !ready() {
            guard ContinuousClock.now < deadline else {
                XCTFail("Barrier timed out", line: line)
                throw CancellationError()
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    func testColdLoadIsInsideSingleFlight() async throws {
        let pause = Pause()
        defer { pause.release() }
        let counts = OSAllocatedUnfairLock(initialState: (loads: 0, scans: 0))
        let coordinator = TokenSpendScanCoordinator(loadCache: {
            counts.withLock { $0.loads += 1 }
            await pause.stop()
            return LockedTokenSpendFileCache(.init())
        }, runScan: { _ in
            counts.withLock { $0.scans += 1 }
            return .empty
        })
        let first = await coordinator.scanTask()
        try await waitUntil { pause.waiting }
        let second = await coordinator.scanTask()
        XCTAssertTrue(first == second)
        pause.release()
        _ = await first.value
        _ = await second.value
        XCTAssertEqual(counts.withLock { $0.scans }, 1)
        _ = await coordinator.scan()
        XCTAssertEqual(counts.withLock { $0.loads }, 1)
        XCTAssertEqual(counts.withLock { $0.scans }, 2)
    }

    func testStartupSnapshotMustMatchDayAndIdentity() {
        let now = Date(timeIntervalSince1970: 1_768_046_400)
        let store = TokenSpendStore(backgroundReports: false, sources: .init(
            now: { now }, fingerprint: { 7 }, scan: { .empty }, prices: { [:] }, profiles: { [:] }))
        let span = store.selectedSpan
        let day = TokenSpendStore.dayOrdinal(now)
        let today = TokenSpendAggregator.buildReport(from: sample(now, tokens: 8), span: span, now: now)
        let yesterday = TokenSpendAggregator.buildReport(from: sample(now - 86400, tokens: 9), span: span, now: now - 86400)
        for (ordinal, fp, report) in [(day, UInt64(7), yesterday), (day - 1, 7, today), (day, 8, today)] {
            store.restoreStartupSnapshot(.init(dayOrdinal: ordinal, authFingerprint: fp, reportsBySpan: [span.rawValue: report]))
            XCTAssertFalse(store.hasScannedOnce)
        }
        store.restoreStartupSnapshot(.init(dayOrdinal: day, authFingerprint: 7, reportsBySpan: [span.rawValue: today]))
        XCTAssertEqual(store.report.totalTokens.total, 8)
        XCTAssertTrue(store.hasScannedOnce)
    }

    func testScanCrossingMidnightRebuildsAllSpansWithOneClock() async throws {
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_768_046_400))
        let clock = OSAllocatedUnfairLock(initialState: midnight - 1)
        let scans = OSAllocatedUnfairLock(initialState: 0)
        let pause = Pause()
        defer { pause.release() }
        let store = TokenSpendStore(backgroundReports: true, sources: .init(
            now: { clock.withLock { $0 } }, fingerprint: { 1 }, scan: {
                let start = clock.withLock { $0 }
                let pass = scans.withLock { $0 += 1; return $0 }
                if pass == 1 { await pause.stop() }
                return .init(scannedAt: start, clientResults: sample(midnight - 1, tokens: 4).clientResults)
            }, prices: { [:] }, profiles: { [:] }))
        store.selectedSpan = .today
        store.rescan()
        try await waitUntil { pause.waiting }
        clock.withLock { $0 = midnight + 1 }
        pause.release()
        try await waitUntil { !store.isScanning }
        XCTAssertEqual(scans.withLock { $0 }, 2)
        XCTAssertEqual(store.report.totalTokens.total, 0)
        XCTAssertTrue(store.hasCachedAllSpans)
        store.selectedSpan = .sevenDays
        XCTAssertEqual(store.report.totalTokens.total, 4)
        store.selectedSpan = .today
        XCTAssertEqual(store.report.totalTokens.total, 0)
    }

    func testMidnightInvalidatesVisibleTodayBeforeTTL() async throws {
        let midnight = Calendar.current.startOfDay(for: Date(timeIntervalSince1970: 1_768_046_400))
        let clock = OSAllocatedUnfairLock(initialState: midnight - 1)
        let pause = Pause()
        defer { pause.release() }
        let store = TokenSpendStore(backgroundReports: true, sources: .init(
            now: { clock.withLock { $0 } }, fingerprint: { 1 }, scan: {
                await pause.stop()
                return sample(midnight + 1, tokens: 2)
            }, prices: { [:] }, profiles: { [:] }))
        store.loadBundle(sample(midnight - 1, tokens: 7), span: .today)
        XCTAssertEqual(store.report.totalTokens.total, 7)
        clock.withLock { $0 = midnight + 1 }
        store.ensureLoaded()
        XCTAssertEqual(store.report.totalTokens.total, 0)
        try await waitUntil { pause.waiting }
        pause.release()
        try await waitUntil { !store.isScanning }
        XCTAssertEqual(store.report.totalTokens.total, 2)
    }

    func testSwitchDuringScanRejectsOldResultEvenWithoutPoll() async throws {
        let fp = OSAllocatedUnfairLock(initialState: UInt64(1))
        let first = Pause(), retry = Pause()
        defer { first.release(); retry.release() }
        let now = Date(timeIntervalSince1970: 1_768_046_400)
        let store = TokenSpendStore(backgroundReports: false, sources: .init(
            now: { now }, fingerprint: { fp.withLock { $0 } }, scan: {
                let id = fp.withLock { $0 }
                await (id == 1 ? first : retry).stop()
                return sample(now, tokens: Int(id))
            }, prices: { [:] }, profiles: { [:] }))
        store.rescan()
        try await waitUntil { first.waiting }
        fp.withLock { $0 = 2 }
        first.release()
        try await waitUntil { retry.waiting }
        XCTAssertFalse(store.hasScannedOnce)
        XCTAssertEqual(store.report.totalTokens.total, 0)
        retry.release()
        try await waitUntil { !store.isScanning }
        XCTAssertEqual(store.report.totalTokens.total, 2)
        XCTAssertFalse(store.syncAccountsIfNeeded())
    }

    func testSwitchDuringProfileRefreshCannotConsumeNextFingerprint() async throws {
        let fp = OSAllocatedUnfairLock(initialState: UInt64(2))
        let refresh = Pause(), scan = Pause()
        defer { refresh.release(); scan.release() }
        let now = Date(timeIntervalSince1970: 1_768_046_400)
        let store = TokenSpendStore(backgroundReports: false, sources: .init(
            now: { now }, fingerprint: { fp.withLock { $0 } }, scan: {
                await scan.stop()
                return sample(now, tokens: 3)
            }, prices: { [:] }, profiles: {
                await refresh.stop()
                return ["codex:fixture": .init(accountKey: "codex:fixture", client: .codex,
                                               displayLabel: "stale", isActive: true)]
            }))
        store.loadBundle(sample(now, tokens: 1))
        let initial = store.report
        XCTAssertTrue(store.syncAccountsIfNeeded())
        try await waitUntil { refresh.waiting }
        fp.withLock { $0 = 3 }
        XCTAssertTrue(store.syncAccountsIfNeeded())
        refresh.release()
        try await waitUntil { scan.waiting }
        XCTAssertTrue(initial == store.report)
        scan.release()
        try await waitUntil { !store.isScanning }
        XCTAssertEqual(store.report.totalTokens.total, 3)
        XCTAssertFalse(store.syncAccountsIfNeeded())
    }

    func testLateBrowserOpenAfterCancelOrReplacementIsIgnored() async throws {
        let token = UUID()
        for cancel in [true, false] {
            let pause = Pause()
            defer { pause.release() }
            let task = Task { @MainActor in
                await pause.stop() // A launcher can return normally even after cancellation.
                return NousStore.canApplyBrowserOpen(token, current: cancel ? token : UUID())
            }
            try await waitUntil { pause.waiting }
            if cancel { task.cancel() }
            pause.release()
            let accepted = await task.value
            XCTAssertFalse(accepted)
        }
        XCTAssertFalse(NousStore.canApplyBrowserOpen(token, current: nil))
        XCTAssertTrue(NousStore.canApplyBrowserOpen(token, current: token))
    }

    func testReplacedLoginSurvivesBothLateLauncherOutcomes() async throws {
        let name = "Nous.Login.Tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let store = NousStore(defaults: defaults)
        store.enabledAgents.insert(.gemini)
        for fails in [true, false] {
            let launcher = Pause()
            defer { launcher.release() }
            let task = try XCTUnwrap(store.startBrowserLoginSync(
                for: .gemini,
                openBrowser: { _ in
                    await launcher.stop()
                    if fails { throw URLError(.cancelled) }
                },
                syncCookies: { _, _, _, _ in .unavailable },
                readPage: { _, _, _ in XCTFail("No session"); return .payload(Data()) },
                sessionStamp: { _ in 123 }, pollDelaysNs: []
            ))
            try await waitUntil { launcher.waiting }
            store.startBrowserLoginSync(for: .gemini, checkDiskPermissionBlock: { "Fixture" })
            let replacement = store.snapshots[.gemini]
            XCTAssertTrue(replacement?.errorMessage?.contains("Fixture") == true)
            launcher.release()
            await task.value
            XCTAssertTrue(store.snapshots[.gemini] == replacement)
            store.cancelBrowserLoginSync(for: .gemini)
        }
    }
}
