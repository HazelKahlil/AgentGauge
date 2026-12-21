import AppKit
import SwiftUI
import XCTest
@testable import NousCore

private struct TightProposalLayout: Layout {
    let proposedWidth: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposedWidth, height: nil)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: proposedWidth, height: nil))
    }
}

@MainActor
final class TooltipHeaderLayoutTests: XCTestCase {
    private func measure<V: View>(_ view: V) -> CGSize {
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    func testHeaderSubtitleKeepsAccountOnlyWithoutDuplicatePlanTier() {
        let snap = QuotaSnapshot(
            agentID: .antigravity,
            remainingPercent: 85,
            accountEmail: "user+testing@example.org",
            planTier: "Google AI Ultra (20x)",
            sourceDescription: "Antigravity"
        )
        XCTAssertEqual(
            TooltipContentView.headerIdentitySubtitle(for: snap, badge: "AI Ultra · 20x"),
            "user+testing@example.org"
        )
    }

    func testPlanTierBadgeNeverCompressesToEllipsisUnderTightProposal() {
        let badgeText = "AI Ultra · 20x"
        let titleSize = measure(
            Text("Antigravity")
                .font(NousType.label("Antigravity", size: 13, weight: .semibold))
                .fixedSize()
        )
        let pillSize = measure(
            PlanTierBadgePill(text: badgeText, accentColor: .systemBlue, size: .regular)
                .fixedSize()
        )
        let constrainedHeaderSize = measure(
            TightProposalLayout(proposedWidth: 140) {
                TooltipHeaderTitleView(
                    agentDisplayName: "Antigravity",
                    badge: badgeText,
                    identityLine: "1234••11@•••.••",
                    accentColor: .systemBlue
                )
            }
        )

        XCTAssertGreaterThanOrEqual(
            constrainedHeaderSize.width,
            titleSize.width + 5.5 + pillSize.width - 1
        )
    }

    func testAccountMaskingDoesNotJumpCardSize() {
        let snap = QuotaSnapshot(
            agentID: .antigravity,
            remainingPercent: 85,
            accountEmail: "user+testing@example.org",
            planTier: "Google AI Ultra (20x)",
            sourceDescription: "Antigravity"
        )
        let badge = "AI Ultra · 20x"
        let subtitle = TooltipContentView.headerIdentitySubtitle(for: snap, badge: badge)

        let rawSize = measure(
            VStack(alignment: .leading) {
                TooltipHeaderTitleView(
                    agentDisplayName: snap.agentID.displayName,
                    badge: badge,
                    identityLine: subtitle,
                    accentColor: .systemBlue
                )
            }
            .fixedSize()
        )
        AccountPrivacy.shared.captureChanged(pid: 901, running: true)
        defer { AccountPrivacy.shared.stop() }
        let maskedSize = measure(
            VStack(alignment: .leading) {
                TooltipHeaderTitleView(
                    agentDisplayName: snap.agentID.displayName,
                    badge: badge,
                    identityLine: subtitle,
                    accentColor: .systemBlue
                )
            }
            .fixedSize()
        )

        XCTAssertEqual(rawSize.width, maskedSize.width, accuracy: 0.5)
        XCTAssertEqual(rawSize.height, maskedSize.height, accuracy: 0.5)
        XCTAssertLessThanOrEqual(rawSize.width, 260)
    }

    func testLongEmailCapsAround245AndWrapsWithoutTruncationOrMaskJump() {
        let longEmail = "christopher.alexander.longname.production@enterprise-subdomain.example.com"
        let shortSize = measure(
            VStack(alignment: .leading) {
                TooltipHeaderTitleView(
                    agentDisplayName: "Antigravity",
                    badge: "AI Ultra · 20x",
                    identityLine: "user+testing@example.org",
                    accentColor: .systemBlue
                )
            }
            .fixedSize()
        )
        let longRawSize = measure(
            VStack(alignment: .leading) {
                TooltipHeaderTitleView(
                    agentDisplayName: "Antigravity",
                    badge: "AI Ultra · 20x",
                    identityLine: longEmail,
                    accentColor: .systemBlue
                )
            }
            .fixedSize()
        )
        AccountPrivacy.shared.captureChanged(pid: 901, running: true)
        defer { AccountPrivacy.shared.stop() }
        let longMaskedSize = measure(
            VStack(alignment: .leading) {
                TooltipHeaderTitleView(
                    agentDisplayName: "Antigravity",
                    badge: "AI Ultra · 20x",
                    identityLine: longEmail,
                    accentColor: .systemBlue
                )
            }
            .fixedSize()
        )

        XCTAssertLessThanOrEqual(TooltipContentView.measuredIdentitySize(for: longEmail).width, 245)
        XCTAssertLessThanOrEqual(longRawSize.width, 250)
        XCTAssertGreaterThanOrEqual(longRawSize.height, shortSize.height + 10)
        XCTAssertEqual(longRawSize.width, longMaskedSize.width, accuracy: 0.5)
        XCTAssertEqual(longRawSize.height, longMaskedSize.height, accuracy: 0.5)
    }
}
