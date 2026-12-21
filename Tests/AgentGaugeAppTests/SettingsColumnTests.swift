import XCTest
@testable import AgentGaugeApp

final class SettingsColumnTests: XCTestCase {
    func testSettingsGridKeepsItsOriginalMargins() {
        let column = SettingsColumnLayout(viewport: 652, inset: 27, maximum: 850)
        XCTAssertEqual(column.leading, 27)
        XCTAssertEqual(column.width, 598)
        // Opening the chooser leaves a 635pt clip view with a legacy scrollbar.
        XCTAssertLessThanOrEqual(column.leading + column.width, 635)
    }

    func testWideColumnCentersInWindowEvenWhenScrollbarAppears() {
        let column = SettingsColumnLayout(viewport: 976, inset: 27, maximum: 850)
        XCTAssertEqual(column.width, 850)
        XCTAssertEqual(column.leading + column.width / 2, 488)
    }

    func testCompactSheetsReserveRoomForTheLegacyScroller() {
        for inset in [16.0, 20.0, 22.0] {
            let column = SettingsColumnLayout(viewport: 580, inset: inset)
            XCTAssertEqual(column.leading + column.width / 2, 290)
            XCTAssertLessThanOrEqual(column.leading + column.width, 580 - 17)
        }
        XCTAssertEqual(SettingsColumnLayout(viewport: 0, inset: 20).width, 0)
        XCTAssertEqual(SettingsColumnLayout(viewport: 12, inset: 20).width, 0)
    }
}
