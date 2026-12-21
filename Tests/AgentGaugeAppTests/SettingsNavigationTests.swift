import AgentGaugeCore
import XCTest
@testable import AgentGaugeApp

final class SettingsNavigationTests: XCTestCase {
    @MainActor func testDockBadgeStyleCatalog() async {
        let allStyles = DockBadgeStyle.allCases
        XCTAssertEqual(allStyles.count, 16)

        let legacyPairs: [(DockBadgeStyle, String)] = [
            (.refTopTimerScrim, "refTopTimerScrim"),
            (.pureSplitText, "pureSplitText"),
            (.haloText, "haloText"),
            (.concentricAutoDodge, "concentricAutoDodge"),
            (.apertureSweep, "apertureSweep"),
            (.retroLEDMatrix, "retroLEDMatrix"),
            (.dualTrackHUD, "dualTrackHUD"),
            (.braunAnalogNeedle, "braunAnalogNeedle"),
            (.bottomPrismCells, "bottomPrismCells"),
            (.topDynamicIsland, "topDynamicIsland"),
            (.topEnergyBrow, "topEnergyBrow")
        ]
        XCTAssertEqual(legacyPairs.count, 11)
        for (style, expectedRaw) in legacyPairs {
            XCTAssertEqual(style.rawValue, expectedRaw)
            XCTAssertTrue(allStyles.contains(style))
        }

        let legacyRawValues = Set(legacyPairs.map { $0.1 })
        let rawValues = allStyles.map { $0.rawValue }
        XCTAssertEqual(Set(rawValues).count, 16)
        XCTAssertEqual(allStyles.filter { !legacyRawValues.contains($0.rawValue) }.count, 5)

        for style in allStyles {
            let roundTripped = DockBadgeStyle(rawValue: style.rawValue)
            XCTAssertEqual(roundTripped, style)
            XCTAssertFalse(style.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(style.shortTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertTrue(style.usesLiquidWater)
        }
    }

    @MainActor func testGaugeMotionRespectsReduceMotion() async {
        let pressReduced = GaugeMotion.press(true)
        let hoverReduced = GaugeMotion.hover(true)
        let pageReduced = GaugeMotion.page(true)
        let selectionReduced = GaugeMotion.selection(true)
        let valueReduced = GaugeMotion.value(true)

        XCTAssertNil(pressReduced)
        XCTAssertNil(hoverReduced)
        XCTAssertNil(pageReduced)
        XCTAssertNil(selectionReduced)
        XCTAssertNil(valueReduced)

        let pressStandard = GaugeMotion.press(false)
        let hoverStandard = GaugeMotion.hover(false)
        let pageStandard = GaugeMotion.page(false)
        let selectionStandard = GaugeMotion.selection(false)
        let valueStandard = GaugeMotion.value(false)

        XCTAssertNotNil(pressStandard)
        XCTAssertNotNil(hoverStandard)
        XCTAssertNotNil(pageStandard)
        XCTAssertNotNil(selectionStandard)
        XCTAssertNotNil(valueStandard)
    }

    private let monitored: [AgentID] = [.antigravity, .codex, .deepseek, .claude]

    func testTopNavigationIsDefaultAndKeepsAllFiveDestinations() {
        XCTAssertTrue(SettingsLayoutPreference.defaultTopNavigation)
        XCTAssertEqual(SettingsPage.topNavigationPages, [.overview, .appearance, .spend, .alerts, .general])
        XCTAssertEqual(Set(SettingsPage.topNavigationPages), Set(SettingsPage.globalPages))
    }

    func testGlobalPagesAndSidebarOrderIncludeSpendAndFullPinnedListWithoutAll() {
        XCTAssertEqual(
            SettingsPage.globalPages,
            [.overview, .general, .appearance, .alerts, .spend]
        )
        XCTAssertEqual(
            SettingsPage.sidebarOrder(monitored: monitored),
            [
                .overview, .general, .appearance, .alerts, .spend,
                .agent(.antigravity), .agent(.codex), .agent(.deepseek), .agent(.claude)
            ]
        )
        XCTAssertEqual(SettingsPage.sidebarOrder(monitored: []), SettingsPage.globalPages)
    }

    func testOverviewSubtitleSummarizesActivePausedEmptyAndMasterDisabledStates() {
        XCTAssertEqual(
            SettingsRouteState.overviewSubtitle(
                pinned: monitored,
                enabled: Set(monitored),
                isMasterEnabled: true
            ),
            "已启用 4 款应用"
        )
        XCTAssertEqual(
            SettingsRouteState.overviewSubtitle(
                pinned: monitored,
                enabled: Set([.antigravity, .claude]),
                isMasterEnabled: true
            ),
            "已启用 2 款应用 · 已暂停 2 款"
        )
        XCTAssertEqual(
            SettingsRouteState.overviewSubtitle(
                pinned: [],
                enabled: Set<AgentID>(),
                isMasterEnabled: true
            ),
            "尚未选择监控应用"
        )
        XCTAssertEqual(
            SettingsRouteState.overviewSubtitle(
                pinned: monitored,
                enabled: Set(monitored),
                isMasterEnabled: false
            ),
            "监控已暂停"
        )
    }

    func testRemovingSelectionFallsBackToOverviewButKeepsGlobalPages() {
        XCTAssertEqual(SettingsPage.agent(.claude).reconciled(with: [.codex]), .overview)
        XCTAssertEqual(SettingsPage.agent(.claude).reconciled(with: monitored), .agent(.claude))
        for page in SettingsPage.globalPages {
            XCTAssertEqual(page.reconciled(with: []), page)
        }
    }

    func testSidebarKeyboardNavigationOrderAndBoundaryClamping() {
        XCTAssertEqual(SettingsPage.overview.adjacent(step: -1, monitored: monitored), .overview)
        XCTAssertEqual(SettingsPage.globalPages.map(\.sidebarTitle), ["概览", "通用", "外观", "监控预警", "Token 花费"])
        let order = SettingsPage.sidebarOrder(monitored: monitored)
        for (a, b) in zip(order, order.dropFirst()) {
            XCTAssertEqual(a.adjacent(step: 1, monitored: monitored), b)
            XCTAssertEqual(b.adjacent(step: -1, monitored: monitored), a)
        }
        XCTAssertEqual(SettingsPage.agent(.claude).adjacent(step: 1, monitored: monitored), .agent(.claude))
        XCTAssertEqual(SettingsPage.spend.adjacent(step: 1, monitored: []), .spend)
    }

    func testEscapeReturnsToOverviewOnlyFromAgentDetailWithoutModal() {
        XCTAssertEqual(SettingsPage.agent(.codex).escapeDestination(hasModal: false), .overview)
        XCTAssertNil(SettingsPage.agent(.codex).escapeDestination(hasModal: true))
        for page in SettingsPage.globalPages {
            XCTAssertNil(page.escapeDestination(hasModal: false))
        }
    }

    func testAppearanceDeepLinksAndNonIntrusiveStyleTrialWhenDisabled() {
        var route = SettingsRouteState()
        route.openMenuBarIconAppearance()
        XCTAssertEqual(route.page, .appearance)
        XCTAssertEqual(route.appearanceTab, .menuBar)

        route.openDockBadgeAppearance()
        XCTAssertEqual(route.page, .appearance)
        XCTAssertEqual(route.appearanceTab, .dock)

        let whenOff = SettingsRouteState.selectBadgeStyle(.braunAnalogNeedle, currentShowBadge: false)
        XCTAssertEqual(whenOff.style, .braunAnalogNeedle)
        XCTAssertFalse(whenOff.showDockBadge)

        let whenOn = SettingsRouteState.selectBadgeStyle(.apertureSweep, currentShowBadge: true)
        XCTAssertEqual(whenOn.style, .apertureSweep)
        XCTAssertTrue(whenOn.showDockBadge)

        XCTAssertFalse(DockPreviewBadgeVisibility.shouldShowBadgeInZoomPreview(storeShowBadge: false, isTrialingWhileOff: false))
        XCTAssertTrue(DockPreviewBadgeVisibility.shouldShowBadgeInZoomPreview(storeShowBadge: false, isTrialingWhileOff: true))
        XCTAssertTrue(DockPreviewBadgeVisibility.shouldShowBadgeInZoomPreview(storeShowBadge: true, isTrialingWhileOff: false))
    }

    func testPureTextStylesDisableBackdropOpacityWhileFramedStylesSupportIt() {
        for style in DockBadgeStyle.allCases {
            if style == .pureSplitText || style == .haloText {
                XCTAssertFalse(style.supportsBackdropOpacity, "\(style) should disable backdrop opacity")
            } else {
                XCTAssertTrue(style.supportsBackdropOpacity, "\(style) should support backdrop opacity")
            }
        }
    }

    func testPreviewResolverPrefersLiveReadingsAndIsolatesDemoFallbacks() {
        let liveAntigravity = QuotaSnapshot(
            agentID: .antigravity,
            remainingPercent: 72,
            planTier: "Google AI Ultra (20x)",
            resetText: "3h 12m",
            sourceDescription: "agy-local"
        )
        let balanceOnlyDeepSeek = QuotaSnapshot(
            agentID: .deepseek,
            remainingPercent: nil,
            balanceDisplay: "¥11.05",
            planTier: "DeepSeek API",
            sourceDescription: "api"
        )
        let pausedClaude = QuotaSnapshot(
            agentID: .claude,
            remainingPercent: 84,
            sourceDescription: "oauth"
        )
        let snapshots: [AgentID: QuotaSnapshot] = [
            .antigravity: liveAntigravity,
            .deepseek: balanceOnlyDeepSeek,
            .claude: pausedClaude
        ]
        let enabled: Set<AgentID> = [.antigravity, .deepseek, .codex]

        let candidates = SettingsPreviewResolver.candidateAgents(
            pinned: [.antigravity, .deepseek, .claude, .codex, .cursor],
            enabled: enabled,
            snapshots: snapshots,
            limit: 4
        )
        XCTAssertEqual(candidates.first, .antigravity)
        XCTAssertEqual(candidates.count, 4)

        let items = SettingsPreviewResolver.resolveItems(
            for: [.antigravity, .deepseek, .claude, .codex],
            enabled: enabled,
            snapshots: snapshots,
            demoWaterOverride: nil
        )
        XCTAssertEqual(items.count, 4)
        XCTAssertFalse(items[0].isDemo)
        XCTAssertEqual(items[0].snapshot.remainingPercent, 72)
        XCTAssertEqual(items[0].snapshot.sourceDescription, "agy-local")

        // Balance-only, paused, and unprobed slots use isolated preview-demo water levels
        XCTAssertTrue(items[1].isDemo)
        XCTAssertNotNil(items[1].snapshot.remainingPercent)
        XCTAssertEqual(items[1].snapshot.sourceDescription, "preview-demo")
        XCTAssertNil(snapshots[.deepseek]?.remainingPercent)
        XCTAssertEqual(snapshots[.deepseek]?.balanceDisplay, "¥11.05")

        XCTAssertTrue(items[2].isDemo)
        XCTAssertTrue(items[3].isDemo)

        // Dragging demo water slider overrides preview only without touching real snapshots
        let overridden = SettingsPreviewResolver.resolveItems(
            for: [.antigravity, .deepseek],
            enabled: enabled,
            snapshots: snapshots,
            demoWaterOverride: 28
        )
        XCTAssertTrue(overridden.allSatisfy(\.isDemo))
        XCTAssertEqual(overridden[0].snapshot.remainingPercent, 28)
        XCTAssertEqual(overridden[1].snapshot.remainingPercent, 28)
        XCTAssertEqual(snapshots[.antigravity]?.remainingPercent, 72)

        XCTAssertEqual(
            SettingsPreviewResolver.candidateAgents(pinned: [], enabled: [], snapshots: [:], limit: 4),
            SettingsPreviewResolver.fallbackShowcaseAgents
        )
    }

    func testSegmentTrackBoundariesAndAlertConditionGate() {
        let track = SegmentTrack(width: 205, count: 4) // inset = 2.5 => itemWidth = 50
        XCTAssertEqual(track.index(at: 0), 0)
        XCTAssertEqual(track.index(at: 2.5), 0)
        XCTAssertEqual(track.index(at: 52.49), 0)
        XCTAssertEqual(track.index(at: 52.5), 1)
        XCTAssertEqual(track.index(at: 205), 3)
        XCTAssertEqual(track.destination(from: 20, to: 180, selected: 0, predictedExtra: 0), 3)

        XCTAssertFalse(MonitoringPreferencesGate.canEditConditions(notificationsEnabled: false))
        XCTAssertTrue(MonitoringPreferencesGate.canEditConditions(notificationsEnabled: true))
    }
}
