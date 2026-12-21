import AppKit
import XCTest
@testable import NousCore

final class AccountPrivacyTests: XCTestCase {
    func testMaskIsSafeFromFirstFrameAndDoesNotMoveTheBadge() throws {
        let alias = try XCTUnwrap(EmailAlias("Alice+studio@private.example.org"))
        var last = ""
        for step in 0...200 {
            let text = alias.masked(step: step, generation: 0)
            XCTAssertNotNil(text.range(of: #"^\d{4}••\d{2}@•••\.••$"#, options: .regularExpression))
            XCTAssertNotEqual(last, text)
            XCTAssertNotEqual(text, alias.masked(step: step, generation: 1))
            XCTAssertTrue(text.hasPrefix(alias.tag))
            XCTAssertEqual(alias.masked(step: step, generation: 0, compact: true), String(text.prefix(8)))
            last = text
        }
    }

    func testSameAccountAcrossSettingsMenuDockAndSpend() throws {
        let account = try XCTUnwrap(EmailAlias(" user@example.org "))
        let settings = try XCTUnwrap(EmailAlias("Ultra 20x · USER@example.org"))
        let dock = try XCTUnwrap(EmailAlias("user@example.org · Pro · 5x"))
        let masked = account.masked(step: 33, generation: 7)
        XCTAssertEqual(settings.masked(step: 33, generation: 7), "Ultra 20x · " + masked)
        XCTAssertEqual(dock.masked(step: 33, generation: 7), masked + " · Pro · 5x")
        XCTAssertNil(EmailAlias("已连接（本机）"))
        XCTAssertNil(EmailAlias("Codex · 本机历史"))
        XCTAssertNil(EmailAlias("@handle"))
        XCTAssertNotNil(EmailAlias("用户 <名字+别名@示例.测试>"))
    }

    func testDiagnosticTextAndHelpDoNotRevealDomainsOrAddresses() {
        let message = #"登录失败：Alice+xyz@example.org, "User Two"@foo.test；名字@例子.测试"#
        XCTAssertEqual(AccountPrivacy.redacted(message), "登录失败：••••@•••.••, ••••@•••.••；••••@•••.••")
        XCTAssertEqual(AccountPrivacy.redacted("本机 20x / @handle"), "本机 20x / @handle")
        XCTAssertEqual(AccountPrivacy.redacted("无账号"), "无账号")
    }

    @MainActor
    func testVisibleByDefaultAndChordAloneDoesNotMask() async throws {
        let privacy = AccountPrivacy()
        privacy.shortcutHoldDelay = .milliseconds(40)
        defer { privacy.stop() }

        privacy.keyState = { _ in false }

        XCTAssertFalse(privacy.capturing)
        XCTAssertEqual(privacy.generation, 0)

        privacy.modifiersChanged(.option)
        privacy.modifiersChanged([.command, .shift])
        try await Task.sleep(for: .milliseconds(25))
        XCTAssertFalse(privacy.capturing)
        XCTAssertEqual(privacy.generation, 0)

        // Pressing 4 (keyCode 21) while Cmd+Shift is held triggers temporary masking.
        privacy.keyState = { $0 == 21 }
        try await Task.sleep(for: .milliseconds(25))
        XCTAssertTrue(privacy.capturing)
        XCTAssertEqual(privacy.generation, 1)

        privacy.keyState = { _ in false }
        privacy.modifiersChanged([])
        try await Task.sleep(for: .milliseconds(70))
        XCTAssertFalse(privacy.capturing)
    }

    @MainActor
    func testCaptureLifecycleAutoRestoreRepeatAndStaleCleanup() async throws {
        let privacy = AccountPrivacy()
        privacy.recoveryDelay = .milliseconds(25)
        privacy.maxCaptureDuration = .milliseconds(50)
        privacy.newCaptureWindow = .milliseconds(20)
        defer { privacy.stop() }

        privacy.captureChanged(pid: 4100, running: true)
        XCTAssertTrue(privacy.capturing)
        XCTAssertEqual(privacy.generation, 1)

        // Duplicate launch/activate notice for the same active PID must not bump generation.
        privacy.captureChanged(pid: 4100, running: true)
        XCTAssertEqual(privacy.generation, 1)

        privacy.captureChanged(pid: 4100, running: false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(privacy.capturing)

        // Subsequent independent capture masks again and increments generation.
        privacy.captureChanged(pid: 4101, running: true)
        XCTAssertTrue(privacy.capturing)
        XCTAssertEqual(privacy.generation, 2)
        privacy.captureChanged(pid: 4101, running: false)
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertFalse(privacy.capturing)

        // Stale background capture process without termination notice never masks permanently.
        privacy.captureChanged(pid: pid_t.max, running: true)
        XCTAssertTrue(privacy.capturing)
        XCTAssertEqual(privacy.generation, 3)
        try await Task.sleep(for: .milliseconds(110))
        XCTAssertFalse(privacy.capturing)
    }

    @MainActor
    func testRapidCancelAndRestartBumpsGenerationWithinWindow() async throws {
        let privacy = AccountPrivacy()
        privacy.recoveryDelay = .milliseconds(60)
        privacy.shortcutHoldDelay = .milliseconds(80)
        privacy.newCaptureWindow = .milliseconds(80)
        defer { privacy.stop() }

        privacy.keyState = { $0 == 20 } // ANSI 3

        privacy.modifiersChanged([.command, .shift])
        XCTAssertTrue(privacy.capturing)
        XCTAssertEqual(privacy.generation, 1)

        // Process attaching right after the shortcut merges into the same capture generation.
        privacy.captureChanged(pid: 5200, running: true)
        XCTAssertEqual(privacy.generation, 1)

        privacy.keyState = { _ in false }
        privacy.modifiersChanged([])

        // Cancel capture and immediately start a new capture inside the recovery window.
        privacy.captureChanged(pid: 5200, running: false)
        XCTAssertTrue(privacy.capturing)

        privacy.captureChanged(pid: 5201, running: true)
        XCTAssertTrue(privacy.capturing)
        XCTAssertEqual(privacy.generation, 2)

        // Must stay masked past the cancelled first recovery deadline while 5201 is active.
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertTrue(privacy.capturing)

        privacy.captureChanged(pid: 5201, running: false)
        try await Task.sleep(for: .milliseconds(90))
        XCTAssertFalse(privacy.capturing)
        XCTAssertEqual(privacy.generation, 2)
    }
}
