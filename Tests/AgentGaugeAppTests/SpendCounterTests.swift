import AgentGaugeCore
import XCTest
@testable import AgentGaugeApp

final class SpendCounterTests: XCTestCase {
    @MainActor func testCountTransitionUsesReportUnitsAndRounding() {
        for n in [0, 1, 999, 1_000, 999_999, 1_000_000, 1_000_000_000, 3_150_999_990_010] {
            XCTAssertEqual(SpendMetricFormat.tokens.string(Double(n)), TokenSpendReport.formatCompactTokens(n))
        }
        for currency in TokenSpendCurrency.allCases {
            for amount in [0, 0.004, 1.23, 99.99, 100.07, 999.9, 1_045.51] {
                XCTAssertEqual(SpendMetricFormat.cost(currency).string(amount), currency.format(amount))
            }
        }
        XCTAssertEqual(SpendMetricFormat.cache.string(0.897), "90%")
        XCTAssertEqual(SpendMetricFormat.days.string(6.8), "7 天")
        XCTAssertEqual(SpendMetricFormat.cache.string(.nan), "—")
    }

    @MainActor func testInterruptedCounterInterpolatesRawValueAndRespectsReducedMotion() {
        var counter = SpendCounter(format: .cost(.usd), amount: 12)
        counter.animatableData = 20.35
        XCTAssertEqual(counter.format.string(counter.amount), "$20.35")
        counter.animatableData = 1.20
        XCTAssertEqual(counter.format.string(counter.amount), "$1.20")
        XCTAssertNil(GaugeMotion.count(true))
        XCTAssertNotNil(GaugeMotion.count(false))
    }
}
