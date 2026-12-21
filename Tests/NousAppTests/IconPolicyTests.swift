import NousCore
import AppKit
import XCTest
@testable import NousApp

final class IconPolicyTests: XCTestCase {
    private func catalog(_ current: String) -> NousIconCatalog {
        .init(defaultIcon: current, icons: [
            .init(id: "classic", title: "黑白"),
            .init(id: "christmas", title: "圣诞"),
            .init(id: "spring", title: "春")
        ])
    }

    @MainActor
    func testFollowingAndPinningTheSameIconDifferAcrossUpgrades() throws {
        let suite = "Nous.Icon.Test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let first = NousAppIcon(catalog: catalog("christmas"), defaults: prefs)
        XCTAssertEqual(first.currentID, "christmas")
        XCTAssertNil(prefs.object(forKey: NousAppIcon.preferenceKey))
        XCTAssertEqual(NousAppIcon(catalog: catalog("spring"), defaults: prefs).currentID, "spring")
        first.select("christmas")
        let upgraded = NousAppIcon(catalog: catalog("spring"), defaults: prefs)
        XCTAssertEqual(upgraded.currentID, "christmas")
        XCTAssertEqual(upgraded.pinnedID, "christmas")
        upgraded.select(nil)
        XCTAssertNil(prefs.object(forKey: NousAppIcon.preferenceKey))
        XCTAssertEqual(upgraded.currentID, "spring")
        XCTAssertEqual(NousAppIcon(catalog: catalog("classic"), defaults: prefs).currentID, "classic")
    }

    // The XCTest runner does not own a Dock tile. Simulate the system replacing
    // it on promotion, even when the application had already set its icon.
    @MainActor private final class TestDock: DockIconTarget {
        let effectiveAppearance = NSAppearance(named: .aqua)!
        var applicationIconImage: NSImage!
        var policy = NSApplication.ActivationPolicy.accessory
        func activationPolicy() -> NSApplication.ActivationPolicy { policy }
        func setActivationPolicy(_ value: NSApplication.ActivationPolicy) -> Bool {
            policy = value
            applicationIconImage = nil
            return true
        }
    }

    @MainActor
    func testRecreatedTileAndRepeatClickReapplyTheSavedIcon() async throws {
        let name = "Nous.Test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: name))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".bundle")
        defer {
            prefs.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: root)
        }
        let images = root.appendingPathComponent("Contents/Resources/NousIcons")
        try FileManager.default.createDirectory(at: images, withIntermediateDirectories: true)
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        try FileManager.default.copyItem(at: source.appendingPathComponent("AppIcon.svg"),
                                         to: images.deletingLastPathComponent().appendingPathComponent("AppIcon.svg"))
        try FileManager.default.copyItem(at: source.appendingPathComponent("AgentIcons/codex.png"),
                                         to: images.appendingPathComponent("spring.png"))
        let bundle = try XCTUnwrap(Bundle(url: root))
        let app = TestDock()
        let old = NousAppIcon(catalog: catalog("classic"), defaults: prefs, bundle: bundle)
        old.select("classic")
        let icon = NousAppIcon(catalog: catalog("spring"), defaults: prefs, bundle: bundle)
        let pinned = try XCTUnwrap(icon.image("classic", dark: false))
        let updatedDefault = try XCTUnwrap(icon.image("spring", dark: false))

        for _ in 0..<2 {
            icon.setDockVisible(true, in: app)
            try await Task.sleep(for: .milliseconds(70))
            XCTAssertTrue(app.applicationIconImage === pinned)
            icon.setDockVisible(false, in: app)
        }
        icon.setDockVisible(true, in: app)
        try await Task.sleep(for: .milliseconds(70))
        app.applicationIconImage = nil
        icon.select("classic")
        icon.scheduleApply(to: app)
        try await Task.sleep(for: .milliseconds(70))
        XCTAssertTrue(app.applicationIconImage === pinned)
        // A queued restoration must never overwrite a switch to follow releases.
        icon.scheduleApply(to: app)
        icon.select(nil)
        icon.scheduleApply(to: app)
        try await Task.sleep(for: .milliseconds(70))
        XCTAssertTrue(app.applicationIconImage === updatedDefault)
        XCTAssertNil(prefs.object(forKey: NousAppIcon.preferenceKey))
    }

    @MainActor
    func testUnavailableArtworkAndUnrelatedPreferencesArePreserved() throws {
        let suite = "Nous.Icon.Test." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { prefs.removePersistentDomain(forName: suite) }
        let menuKey = "AgentGauge.menuBarIconSelection.v1"
        prefs.set(Data([42]), forKey: menuKey)
        let sidebarKey = SidebarIconSourceMenu.key(.codex)
        prefs.set(true, forKey: sidebarKey)
        XCTAssertNotEqual(sidebarKey, SidebarIconSourceMenu.key(.antigravity))
        let initial = NousAppIcon(catalog: catalog("classic"), defaults: prefs)
        initial.select("spring")
        let older = NousIconCatalog(defaultIcon: "christmas", icons: Array(catalog("christmas").icons.prefix(2)))
        let downgraded = NousAppIcon(catalog: older, defaults: prefs)
        XCTAssertEqual(downgraded.currentID, "christmas")
        downgraded.select("../missing")
        XCTAssertEqual(prefs.string(forKey: NousAppIcon.preferenceKey), "spring")
        XCTAssertEqual(NousAppIcon(catalog: catalog("classic"), defaults: prefs).currentID, "spring")
        XCTAssertEqual(prefs.data(forKey: menuKey), Data([42]))
        XCTAssertTrue(prefs.bool(forKey: sidebarKey))
    }

    func testCatalogArtworkFilesArePresentAndUnique() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources")
        let source = root.appendingPathComponent("NousIcons")
        let data = try Data(contentsOf: source.appendingPathComponent("catalog.json"))
        let catalog = try JSONDecoder().decode(NousIconCatalog.self, from: data)
        XCTAssertNotNil(catalog.entry(catalog.defaultIcon))
        XCTAssertEqual(Set(catalog.icons.map(\.id)).count, catalog.icons.count)
        for icon in catalog.icons {
            let urls = icon.id == "classic"
                ? ["AppIcon.svg","AppIconDark.svg"].map { root.appendingPathComponent($0) }
                : [source.appendingPathComponent(icon.id + ".jpg")]
            for url in urls {
                let image = try XCTUnwrap(NSImage(contentsOf: url))
                XCTAssertEqual(image.size.width, image.size.height)
            }
        }
    }

    @MainActor
    func testSidebarSourceNeverOffersAnotherVariant() {
        let app = URL(fileURLWithPath: "/Applications/ChatGPT.app")
        XCTAssertTrue(AppIconCache.matchesSidebarVariant(.codex, url: app, bundleID: "com.openai.codex"))
        XCTAssertFalse(AppIconCache.matchesSidebarVariant(.codex, url: app, bundleID: "com.openai.chat"))
        XCTAssertFalse(AppIconCache.matchesSidebarVariant(.antigravity, url: app, bundleID: "com.google.GeminiMacOS"))
        let other = URL(fileURLWithPath: "/Applications/Grok Build.app")
        XCTAssertFalse(AppIconCache.matchesSidebarVariant(.cursor, url: other, bundleID: AgentID.cursor.bundleIdentifier))
    }

    func testSidebarOpticalBoundsIgnoreShadowsAndLimitZoom() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
            bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        func measure(_ rect: CGRect) throws -> SidebarBrandMetrics {
            let full = CGRect(x: 0, y: 0, width: 64, height: 64)
            context.clear(full)
            context.setFillColor(gray: 0, alpha: 0.18)
            context.fill(full)
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(rect)
            return SidebarBrandMetrics.measure(try XCTUnwrap(context.makeImage()))
        }
        let padded = try measure(CGRect(x: 6, y: 6, width: 52, height: 52))
        XCTAssertEqual(padded.side * 52 / 64, 18, accuracy: 0.3)
        XCTAssertEqual(padded.offset, .zero)
        XCTAssertEqual(try measure(CGRect(x: 0, y: 0, width: 64, height: 64)).side, 18)
        let small = try measure(CGRect(x: 0, y: 0, width: 15, height: 15))
        XCTAssertEqual(small.side, 24)
        XCTAssertEqual(small.offset, CGSize(width: 1, height: -1))
        XCTAssertEqual(try measure(.zero).side, SidebarBrandMetrics.standard.side)
    }
}
