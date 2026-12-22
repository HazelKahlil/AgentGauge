import XCTest
import ImageIO
@testable import NousCore

final class AppLocalizationTests: XCTestCase {
    override func tearDown() async throws {
        await MainActor.run {
            AppLanguageStore.shared.setLanguage(.zh, persist: false, animatedTurn: false)
        }
        try await super.tearDown()
    }

    func testTenLanguagesMetadataAndNormalization() {
        XCTAssertEqual(AppLanguage.allCases.count, 10)
        XCTAssertEqual(AppLanguage.allCases.map(\.rawValue), ["zh", "en", "ja", "de", "es", "fr", "pt", "tr", "ar", "hi"])
        XCTAssertEqual(AppLanguage.normalize("zh-Hans"), .zh)
        XCTAssertEqual(AppLanguage.normalize("en_US"), .en)
        XCTAssertEqual(AppLanguage.normalize("ja-JP"), .ja)
        XCTAssertEqual(AppLanguage.normalize("ar-AE"), .ar)
        XCTAssertTrue(AppLanguage.ar.isRTL)
        XCTAssertFalse(AppLanguage.zh.isRTL)
    }

    func testTurningWordSegmentationPreservesArabicWordsAndDevanagariClusters() {
        XCTAssertEqual(AppLanguage.segmentWord("Nous"), ["N", "o", "u", "s"])
        XCTAssertEqual(AppLanguage.segmentWord("简体中文"), ["简", "体", "中", "文"])
        // Arabic joined letters must move as whole word runs, never broken into isolated glyph forms
        XCTAssertEqual(AppLanguage.segmentWord("تسجيل الدخول"), ["تسجيل", " ", "الدخول"])
        // Hindi consonant + matra clusters stay intact per extended grapheme cluster
        let hindiPieces = AppLanguage.segmentWord("भाषा")
        XCTAssertEqual(hindiPieces, ["भा", "षा"])
    }

    @MainActor
    func testDictionaryTranslationAcrossAllTenLanguages() {
        let coreKeys = ["概览", "通用", "外观", "监控预警", "Token 花费", "语言", "额度", "花费", "运行中", "已暂停", "即将重置", "未消耗"]
        for lang in AppLanguage.allCases {
            for key in coreKeys {
                let value = L10n.tr(key, lang: lang)
                XCTAssertFalse(value.isEmpty, "Missing translation for '\(key)' in \(lang.rawValue)")
                if lang != .zh && key != "Token 花费" {
                    XCTAssertNotEqual(value, key, "Untranslated '\(key)' in \(lang.rawValue)")
                }
            }
        }

        AppLanguageStore.shared.setLanguage(.ja, persist: false, animatedTurn: true)
        XCTAssertEqual(AppLanguageStore.currentLanguage, .ja)
        XCTAssertEqual(L10n.tr("语言"), "言語")

        AppLanguageStore.shared.setLanguage(.zh, persist: false, animatedTurn: false)
        XCTAssertEqual(L10n.tr("语言"), "语言")
    }

    func testAllTenCountryDioramaFoldersDecodeCleanlyViaImageIO() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let countriesDir = repoRoot.appendingPathComponent("Resources/Countries", isDirectory: true)
        let webCountriesDir = repoRoot.appendingPathComponent("Website/assets/countries", isDirectory: true)

        for lang in AppLanguage.allCases {
            let appFolder = countriesDir.appendingPathComponent(lang.rawValue, isDirectory: true)
            let webFolder = webCountriesDir.appendingPathComponent(lang.rawValue, isDirectory: true)
            let appFiles = try FileManager.default.contentsOfDirectory(at: appFolder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "webp" }
            let webFiles = try FileManager.default.contentsOfDirectory(at: webFolder, includingPropertiesForKeys: nil)
                .filter { $0.pathExtension == "webp" }
            XCTAssertFalse(appFiles.isEmpty, "Missing country WebP sprites for \(lang.rawValue) in Resources/Countries")
            XCTAssertEqual(appFiles.count, webFiles.count, "Mismatch between App and Website country sprites for \(lang.rawValue)")

            // Decode at least the first sprite of every country via ImageIO to prove native WebP decoding
            let sample = try XCTUnwrap(appFiles.first)
            let src = try XCTUnwrap(CGImageSourceCreateWithURL(sample as CFURL, nil))
            let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)
            XCTAssertNotNil(cg, "ImageIO failed to decode WebP \(sample.lastPathComponent)")
        }
    }
}
