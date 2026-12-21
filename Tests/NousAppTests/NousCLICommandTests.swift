import XCTest
@testable import NousApp

final class NousCLICommandTests: XCTestCase {
    func testStandardNousBundlePath() {
        let url = URL(filePath: "/Applications/Nous.app", directoryHint: .isDirectory)
        XCTAssertEqual(
            NousCLICommand.json(bundleURL: url),
            "/Applications/Nous.app/Contents/MacOS/Nous --json"
        )
    }

    func testLegacyAgentGaugeBundlePath() {
        let url = URL(filePath: "/Applications/AgentGauge.app", directoryHint: .isDirectory)
        XCTAssertEqual(
            NousCLICommand.json(bundleURL: url),
            "/Applications/AgentGauge.app/Contents/MacOS/Nous --json"
        )
    }

    func testCustomBundlePathWithSingleQuoteSpacesAndMetacharacters() {
        let url = URL(filePath: #"/Users/O'Connor/My "AI" $Apps/Nous.app"#, directoryHint: .isDirectory)
        XCTAssertEqual(
            NousCLICommand.json(bundleURL: url),
            #"'/Users/O'\''Connor/My "AI" $Apps/Nous.app/Contents/MacOS/Nous' --json"#
        )
    }
}
