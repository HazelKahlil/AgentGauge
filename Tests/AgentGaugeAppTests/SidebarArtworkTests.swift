import SwiftUI
import XCTest
@testable import AgentGaugeApp

final class SidebarArtworkTests: XCTestCase {
    func testGlobalGlyphsUseTheSameOpticalGrid() {
        for page in SettingsPage.globalPages {
            let layers = SidebarPose().layers(for: page)
            let bounds = layers.reduce(CGRect.null) { $0.union($1.cgPath.boundingBoxOfPath) }
            XCTAssertTrue((17 ... 22).contains(bounds.width), "\(page): \(bounds)")
            XCTAssertTrue((17 ... 22).contains(bounds.height), "\(page): \(bounds)")
            XCTAssertEqual(bounds.midX, 12, accuracy: 0.6)
            XCTAssertEqual(bounds.midY, 12, accuracy: 0.6)
        }
        XCTAssertTrue(SidebarPose().layers(for: .agent(.codex)).isEmpty)
    }

    func testEachMotionIsDistinctFromRestAndStaysInTheCanvas() {
        for page in SettingsPage.globalPages {
            let rest = SidebarPose().layers(for: page)
            XCTAssertNotEqual(rest, SidebarPose(lead: 1, follow: 0.5).layers(for: page), "\(page)")
            for lead in [-0.24, 0, 0.5, 1] {
                for follow in [-0.18, 0, 0.5, 1] {
                    let layers = SidebarPose(lead: lead, follow: follow).layers(for: page)
                    XCTAssertEqual(layers.count, rest.count)
                    for path in layers {
                        let rect = path.cgPath.boundingBoxOfPath
                        XCTAssertFalse(rect.isEmpty)
                        XCTAssertTrue(CGRect(x: 0, y: 0, width: 24, height: 24).contains(rect), "\(page): \(rect)")
                    }
                }
            }
        }
    }

    func testStringsRemainSeparateAtMaximumDeflection() {
        for lead in [-0.24, 0, 1] {
            for follow in [-0.18, 0, 1] {
                let strings = SidebarPose(lead: lead, follow: follow).layers(for: .general).suffix(3)
                let bounds = strings.map { $0.cgPath.boundingBoxOfPath }
                XCTAssertLessThan(bounds[0].maxX, bounds[1].minX)
                XCTAssertLessThan(bounds[1].maxX, bounds[2].minX)
            }
        }
    }
}
