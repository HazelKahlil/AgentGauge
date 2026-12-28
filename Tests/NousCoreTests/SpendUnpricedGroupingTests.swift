import Foundation
import XCTest
@testable import NousCore

final class SpendUnpricedGroupingTests: XCTestCase {
    func testRepeatMissKeepsRawAuditAndResolvesOnNextCatalog() {
        let now = Date(timeIntervalSince1970: 1782864000)
        let ids = ["vendor/fixture-v11:free", "fixture-v11", "vendor/fixture-v11:free", " "]
        let events = ids.enumerated().map { i, id in
            TokenSpendEvent(timestamp: now, client: .piAgent, modelID: id, tokens: .init(input: 10),
                            accountID: i == 3 ? "pi_agent:other" : "pi_agent:selected")
        }
        let bundle = TokenSpendAggregator.ScanBundle(clientResults: [.init(client: .piAgent, events: events)])
        let missing = TokenSpendAggregator.buildReport(from: bundle, span: .allTime, now: now)
        XCTAssertEqual(missing.models.map(\.modelKey), ["fixture-v11", ""])
        XCTAssertEqual(missing.models.map(\.displayName), ["fixture-v11", "Unknown"])
        XCTAssertEqual(missing.models.map(\.eventsCount), [3, 1])
        XCTAssertEqual(missing.unpricedModels, Array(Set(ids)).sorted())
        XCTAssertEqual(missing.unpricedTokens, 40)
        let live = TokenSpendAggregator.buildReport(
            from: bundle, span: .allTime, accountFilter: "pi_agent:selected", now: now,
            extraCatalog: ["fixture-v11": .init(displayName: "Fixture", inputPerMillion: 1, outputPerMillion: 2)]
        )
        XCTAssertEqual(live.models.map(\.displayName), ["Fixture"])
        XCTAssertEqual(live.totalTokens.total, 30)
        XCTAssertEqual(live.unpricedTokens, 0)
        XCTAssertEqual(live.audit.first?.unpricedTokens, 10)
        XCTAssertEqual(live.totalCost.total, 0.00003, accuracy: 1e-12)
    }
}
