import AppKit
import Foundation
import XCTest
@testable import AgentGaugeCore

@MainActor
final class MenuBarIconTests: XCTestCase {
    private var repoRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // AgentGaugeCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // Repo root
    }

    func testAll60CuratedPresetSVGsExistLoadCleanlyAndRespectTemplateAlpha() throws {
        let iconsDir = repoRoot.appendingPathComponent("Resources/MenuBarIcons", isDirectory: true)
        XCTAssertEqual(MenuBarIconStore.presets.count, 60, "Expected exact 60 curated presets")
        let uniqueIDs = Set(MenuBarIconStore.presets.map(\.id))
        XCTAssertEqual(uniqueIDs.count, 60, "All preset IDs must be unique")

        let suiteName = "AgentGauge.MenuBarIconTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let tmpStorage = FileManager.default.temporaryDirectory
            .appendingPathComponent("ag-menubar-icons-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpStorage) }

        let store = MenuBarIconStore(
            defaults: defaults,
            storageDirectory: tmpStorage,
            presetResourceRoots: [iconsDir]
        )

        for preset in MenuBarIconStore.presets {
            let svgURL = iconsDir.appendingPathComponent("\(preset.id).svg")
            XCTAssertTrue(FileManager.default.fileExists(atPath: svgURL.path), "Missing SVG for \(preset.id)")
            let rawSVG = try String(contentsOf: svgURL, encoding: .utf8)
            // Ensure no raw white fill outside <mask> (which would turn solid in macOS isTemplate mode!)
            let outsideMask = rawSVG.replacingOccurrences(
                of: #"<mask[\s\S]*?</mask>"#,
                with: "",
                options: .regularExpression
            )
            XCTAssertFalse(
                outsideMask.contains("#fff") || outsideMask.contains("#FFF"),
                "\(preset.id).svg contains opaque #fff outside <mask>, which breaks macOS template rendering"
            )

            let img = try XCTUnwrap(store.presetImage(for: preset.id, pointSize: 18), "Failed to load \(preset.id).svg")
            XCTAssertTrue(img.isTemplate)
            XCTAssertEqual(img.size.width, 18, accuracy: 0.01)
        }
    }

    func testSelectionPersistenceCustomSVGAndPNGImportAndDeleteFallback() throws {
        let iconsDir = repoRoot.appendingPathComponent("Resources/MenuBarIcons", isDirectory: true)
        let suiteName = "AgentGauge.MenuBarIconPersist.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let tmpRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ag-menubar-persist-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tmpRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmpRoot) }

        let storageDir = tmpRoot.appendingPathComponent("storage", isDirectory: true)

        // 1. Default selection & preset persistence
        let store1 = MenuBarIconStore(defaults: defaults, storageDirectory: storageDir, presetResourceRoots: [iconsDir])
        XCTAssertEqual(store1.selection, .defaultLiquid)
        store1.select(.preset("mascot-music-cat"))
        XCTAssertEqual(store1.selection, .preset("mascot-music-cat"))
        XCTAssertEqual(store1.recentPresetIDs.first, "mascot-music-cat")

        let store2 = MenuBarIconStore(defaults: defaults, storageDirectory: storageDir, presetResourceRoots: [iconsDir])
        XCTAssertEqual(store2.selection, .preset("mascot-music-cat"))

        // 2. Import custom SVG (preserved as native SVG file!)
        let customSVGURL = tmpRoot.appendingPathComponent("my-star.svg")
        try """
        <svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">
          <circle cx="12" cy="12" r="8" fill="#000"/>
        </svg>
        """.write(to: customSVGURL, atomically: true, encoding: .utf8)

        let importedSVG = try store2.importCustomIcon(from: customSVGURL, renderAsTemplate: true)
        XCTAssertTrue(importedSVG.fileName.hasSuffix(".svg"))
        XCTAssertEqual(importedSVG.name, "my-star")
        XCTAssertEqual(store2.selection, .custom(importedSVG.id))
        XCTAssertNotNil(store2.customImage(for: importedSVG, pointSize: 18))

        // 3. Import opaque white-background PNG -> white background knocked out to transparent template!
        let whitePNGURL = tmpRoot.appendingPathComponent("white-box.png")
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 32,
            pixelsHigh: 32,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 32 * 4,
            bitsPerPixel: 32
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSColor.white.setFill()
        NSBezierPath(rect: NSRect(x: 0, y: 0, width: 32, height: 32)).fill()
        NSColor.black.setFill()
        NSBezierPath(ovalIn: NSRect(x: 10, y: 10, width: 12, height: 12)).fill()
        NSGraphicsContext.restoreGraphicsState()
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: whitePNGURL)

        let importedPNG = try store2.importCustomIcon(from: whitePNGURL, renderAsTemplate: true)
        XCTAssertTrue(importedPNG.fileName.hasSuffix(".png"))
        let savedPNGData = try Data(contentsOf: storageDir.appendingPathComponent(importedPNG.fileName))
        let savedRep = try XCTUnwrap(NSBitmapImageRep(data: savedPNGData))
        // Corner pixel (10, 10 inside drawn white box) should be knocked out to transparent alpha=0
        let cornerAlpha = savedRep.colorAt(x: 8, y: 8)?.alphaComponent ?? 1.0
        let centerAlpha = savedRep.colorAt(x: 36, y: 36)?.alphaComponent ?? 0.0
        XCTAssertLessThan(cornerAlpha, 0.05, "Opaque white background should be knocked out to transparent")
        XCTAssertGreaterThan(centerAlpha, 0.9, "Center black ink should remain solid")

        // 4. Reload persists custom icons & deleting active custom icon falls back cleanly to .defaultLiquid
        let store3 = MenuBarIconStore(defaults: defaults, storageDirectory: storageDir, presetResourceRoots: [iconsDir])
        XCTAssertEqual(store3.customIcons.count, 2)
        XCTAssertEqual(store3.selection, .custom(importedPNG.id))
        store3.toggleCustomIconTemplate(id: importedPNG.id)
        XCTAssertEqual(store3.customIcons.first(where: { $0.id == importedPNG.id })?.isTemplate, false)

        store3.deleteCustomIcon(id: importedPNG.id)
        XCTAssertEqual(store3.selection, .defaultLiquid)
        XCTAssertEqual(store3.customIcons.count, 1)

        // 5. Fixed .large (20pt) icon scale across fresh defaults, legacy compact/standard prefs & restarts (preserving legacy key)
        let legacyScaleKey = "AgentGauge.menuBarIconScale.v1"
        XCTAssertNil(defaults.object(forKey: legacyScaleKey))
        XCTAssertEqual(store3.iconScale, .large)
        XCTAssertEqual(store3.image().size.width, 20, accuracy: 0.01)
        XCTAssertEqual(store3.image().size.height, 20, accuracy: 0.01)
        XCTAssertEqual(MenuBarIconStore.makeDefaultLiquidTemplateIcon().size.width, 20, accuracy: 0.01)
        let defaultPresetImg = try XCTUnwrap(store3.presetImage(for: "mascot-music-cat"))
        XCTAssertEqual(defaultPresetImg.size.width, 20, accuracy: 0.01)
        let defaultCustomImg = try XCTUnwrap(store3.customImage(for: importedSVG))
        XCTAssertEqual(defaultCustomImg.size.width, 20, accuracy: 0.01)
        XCTAssertNil(defaults.object(forKey: legacyScaleKey), "Fresh store must not write legacy scale key")

        defaults.set(MenuBarIconScale.compact.rawValue, forKey: legacyScaleKey)
        let compactLegacyStore = MenuBarIconStore(defaults: defaults, storageDirectory: storageDir, presetResourceRoots: [iconsDir])
        XCTAssertEqual(compactLegacyStore.iconScale, .large)
        XCTAssertEqual(compactLegacyStore.image().size.width, 20, accuracy: 0.01)
        compactLegacyStore.select(.preset("mascot-music-cat"))
        let restartedCompactStore = MenuBarIconStore(defaults: defaults, storageDirectory: storageDir, presetResourceRoots: [iconsDir])
        XCTAssertEqual(restartedCompactStore.selection, .preset("mascot-music-cat"))
        XCTAssertEqual(restartedCompactStore.iconScale, .large)
        XCTAssertEqual(restartedCompactStore.image().size.width, 20, accuracy: 0.01)
        XCTAssertEqual(defaults.string(forKey: legacyScaleKey), MenuBarIconScale.compact.rawValue, "Legacy compact scale key must remain untouched")

        defaults.set(MenuBarIconScale.standard.rawValue, forKey: legacyScaleKey)
        let store4 = MenuBarIconStore(defaults: defaults, storageDirectory: storageDir, presetResourceRoots: [iconsDir])
        XCTAssertEqual(store4.iconScale, .large)
        XCTAssertEqual(store4.image(for: .defaultLiquid).size.width, 20, accuracy: 0.01)
        XCTAssertEqual(store4.image().size.width, 20, accuracy: 0.01)
        XCTAssertEqual(defaults.string(forKey: legacyScaleKey), MenuBarIconScale.standard.rawValue, "Legacy standard scale key must remain untouched")

        let quickGrid = store4.quickGridSelections
        XCTAssertEqual(quickGrid.count, 12)
        XCTAssertEqual(Set(quickGrid).count, 12)
        XCTAssertEqual(quickGrid.first, .defaultLiquid)

        // 6. Post-mutation `didChange` regression guard (MUST see the NEW selection synchronously, never stale willSet!)
        var observedSelections: [MenuBarIconSelection] = []
        var observedScales: [MenuBarIconScale] = []
        let cancellable = store4.didChange.sink {
            observedSelections.append(store4.selection)
            observedScales.append(store4.iconScale)
        }
        defer { cancellable.cancel() }

        store4.select(.preset("focus-carafe"))
        XCTAssertEqual(observedSelections, [.preset("focus-carafe")], "didChange must fire AFTER selection is mutated")
        XCTAssertEqual(observedScales, [.large])
        store4.select(.preset("focus-carafe"))
        XCTAssertEqual(observedSelections.count, 1, "Redundant same-selection select must not emit didChange")
        store4.select(.custom(importedSVG.id))
        XCTAssertEqual(observedSelections.last, .custom(importedSVG.id), "didChange must fire AFTER custom selection is mutated")
        store4.select(.defaultLiquid)
        XCTAssertEqual(observedSelections.last, .defaultLiquid, "didChange must fire AFTER defaultLiquid selection is mutated")
        XCTAssertEqual(defaults.string(forKey: legacyScaleKey), MenuBarIconScale.standard.rawValue, "Mutations must not overwrite or delete legacy scale key")

        // 7. Pre-baked 2x Retina CGImage display cache returns valid 40x40 CGImage for zero-lag blitting
        let cgImg = try XCTUnwrap(store4.cachedDisplayCGImage(for: .preset("focus-carafe"), pointSize: 20, tint: .controlAccentColor))
        XCTAssertEqual(cgImg.width, 40)
        XCTAssertEqual(cgImg.height, 40)
    }
}
