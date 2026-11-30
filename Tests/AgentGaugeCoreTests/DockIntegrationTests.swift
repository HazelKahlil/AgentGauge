import AppKit
import os
import XCTest
@testable import AgentGaugeCore

final class DockIntegrationTests: XCTestCase {
    func testGrantRevokeAndRegrantRejectLateAXResults() {
        var session = DockMonitoringSession()
        XCTAssertFalse(session.active)
        XCTAssertFalse(session.transition(to: false))
        XCTAssertTrue(session.transition(to: true))
        let granted = session.generation
        XCTAssertTrue(session.accepts(granted))
        XCTAssertFalse(session.transition(to: true))
        XCTAssertTrue(session.transition(to: false))
        XCTAssertFalse(session.accepts(granted))
        XCTAssertTrue(session.transition(to: true))
        XCTAssertFalse(session.accepts(granted))
        XCTAssertTrue(session.accepts(session.generation))
    }

    @MainActor
    func testDockPIDSelectionMatchesHoveredCopyWhenBundleIDsAreEqual() {
        let first = URL(fileURLWithPath: "/Applications/ChatGPT.app")
        let second = URL(fileURLWithPath: "/Applications/Codex.app")
        XCTAssertTrue(NativeTileChannel.matchesAppURL(first, preferred: first))
        XCTAssertFalse(NativeTileChannel.matchesAppURL(second, preferred: first))
        XCTAssertFalse(NativeTileChannel.matchesAppURL(nil, preferred: first))
        XCTAssertTrue(NativeTileChannel.matchesAppURL(second, preferred: nil))
    }

    @MainActor
    func testIconSelectionIsScopedToTheBundleAndUpdatesAfterAChange() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func app(_ name: String, _ id: String) throws -> URL {
            let url = root.appendingPathComponent(name + ".app")
            try FileManager.default.createDirectory(at: url.appendingPathComponent("Contents/Resources"), withIntermediateDirectories: true)
            let info = try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundlePackageType":"APPL"], format: .xml, options: 0)
            try info.write(to: url.appendingPathComponent("Contents/Info.plist"))
            return url
        }
        func writeIcon(_ name: String, width: Int, in app: URL) throws {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: 2,
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: app.appendingPathComponent("Contents/Resources/" + name))
        }
        let first = try app("ChatGPT", "com.openai.codex")
        let second = try app("Codex", "com.openai.codex")
        let chat = try app("Consumer", "com.openai.chat")
        try writeIcon("blue.png", width: 3, in: first)
        try writeIcon("red.png", width: 7, in: first)
        try writeIcon("blue.png", width: 3, in: chat)
        let name = OSAllocatedUnfairLock(initialState: "blue.png")
        try writeIcon("default.png", width: 16, in: second)
        let defaultData = try Data(contentsOf: second.appendingPathComponent("Contents/Resources/default.png"))
        let icons = CodexDockIcons(preference: { name.withLock { $0 } }, fallbackIcon: { _ in defaultData })
        for url in [first, second, chat] { XCTAssertNil(icons.image(for: url)) }
        await icons.refresh()
        XCTAssertEqual(icons.image(for: first)?.size.width, 3)
        for url in [second, chat] { XCTAssertGreaterThan(try XCTUnwrap(icons.image(for: url)).size.width, 7) }
        let fallback = icons.image(for: second)
        let revision = icons.revision
        await icons.refresh()
        XCTAssertEqual(icons.revision, revision)
        name.withLock { $0 = "red.png" }
        await icons.refresh()
        XCTAssertEqual(icons.image(for: first)?.size.width, 7)
        XCTAssertTrue(icons.image(for: second) === fallback)
        name.withLock { $0 = "" }
        await icons.refresh()
        XCTAssertGreaterThan(try XCTUnwrap(icons.image(for: first)).size.width, 7)
    }
}
