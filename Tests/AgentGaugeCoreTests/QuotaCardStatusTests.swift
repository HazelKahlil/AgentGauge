import XCTest
@testable import AgentGaugeCore

final class QuotaCardStatusTests: XCTestCase {
    func testLoadingOnlyWhileWaitingForFirstResult() {
        XCTAssertEqual(QuotaSnapshot.unavailableCardText(for: nil, isProbing: false), "等待探测")
        XCTAssertEqual(QuotaSnapshot.unavailableCardText(for: nil, isProbing: true), "探测中")
        for (id, tool) in [(AgentID.codex, "codex"), (.antigravity, "agy")] {
            let message = "未找到 \(tool) 可执行文件（请在终端安装并登录 \(tool)）"
            let failed = QuotaSnapshot(agentID: id, remainingPercent: nil, planTier: "Plus",
                                       sourceDescription: "CLI", errorMessage: message)
            for refreshing in [false, true] {
                XCTAssertEqual(QuotaSnapshot.unavailableCardText(for: failed, isProbing: refreshing), message)
            }
            XCTAssertNil(failed.remainingPercent)
        }
    }

    @MainActor
    func testFailedLocalRefreshReplacesPreviousQuotaForSameAccount() {
        for id in [AgentID.codex, .antigravity] {
            let previous = QuotaSnapshot(agentID: id, remainingPercent: 100, accountEmail: "user@example.com", sourceDescription: "CLI")
            let failed = QuotaSnapshot(agentID: id, remainingPercent: nil, accountEmail: previous.accountEmail,
                                       sourceDescription: "CLI", errorMessage: "未找到可执行文件")
            XCTAssertFalse(AgentGaugeStore.shouldPreservePreviousQuota(previous: previous, fresh: failed))
        }
    }

    func testCompletedSnapshotsWithNoErrorShowGuidanceOrTerminalState() {
        for id in [AgentID.codex, .antigravity] {
            let snapshot = QuotaSnapshot(agentID: id, remainingPercent: nil, sourceDescription: "CLI", errorMessage: "  ")
            XCTAssertEqual(QuotaSnapshot.unavailableCardText(for: snapshot, isProbing: false), id.localAuthGuidance)
        }
        let login = QuotaSnapshot(agentID: .workbuddy, remainingPercent: nil, sourceDescription: "Web", requiresWebLogin: true)
        XCTAssertEqual(QuotaSnapshot.unavailableCardText(for: login, isProbing: false), "需登录")
        let empty = QuotaSnapshot(agentID: .workbuddy, remainingPercent: nil, sourceDescription: "Web")
        XCTAssertEqual(QuotaSnapshot.unavailableCardText(for: empty, isProbing: false), "暂无额度数据")
    }
}
