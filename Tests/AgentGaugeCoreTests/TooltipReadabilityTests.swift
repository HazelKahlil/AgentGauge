import AppKit
import SwiftUI
import XCTest
@testable import AgentGaugeCore

final class TooltipReadabilityTests: XCTestCase {

    func testDayAndNightTextAndSemanticColorsMeetWCAGContrastAcrossBackdrops() {
        let schemes: [ColorScheme] = [.light, .dark]
        let modes: [(reduceTransparency: Bool, increasedContrast: Bool, minContrast: Double)] = [
            (false, false, 4.5),
            (true, false, 4.5),
            (false, true, 5.5),
            (true, true, 5.5)
        ]

        for scheme in schemes {
            for mode in modes {
                let palette = TooltipReadabilityPalette.resolve(
                    colorScheme: scheme,
                    accent: .defaultAccent,
                    reduceTransparency: mode.reduceTransparency,
                    increasedContrast: mode.increasedContrast
                )

                let tokens: [(name: String, color: TooltipSRGB)] = [
                    ("primaryText", palette.primaryText),
                    ("secondaryText", palette.secondaryText),
                    ("semanticRed", palette.semanticRed),
                    ("semanticOrange", palette.semanticOrange),
                    ("semanticGreen", palette.semanticGreen)
                ]

                for token in tokens {
                    let nominalContrast = palette.surface.nominalCompositeSurface.contrastRatio(with: token.color)
                    let worstCaseContrast = palette.minimumContrastAcrossBackdrops(for: token.color)

                    XCTAssertGreaterThanOrEqual(
                        nominalContrast,
                        mode.minContrast,
                        "\(scheme) nominal contrast failed for \(token.name): \(nominalContrast)"
                    )
                    XCTAssertGreaterThanOrEqual(
                        worstCaseContrast,
                        4.5,
                        "\(scheme) extreme-backdrop contrast failed for \(token.name): \(worstCaseContrast)"
                    )
                }

                // Primary text must maintain clear hierarchy above secondary text.
                let primaryNominal = palette.surface.nominalCompositeSurface.contrastRatio(with: palette.primaryText)
                let secondaryNominal = palette.surface.nominalCompositeSurface.contrastRatio(with: palette.secondaryText)
                XCTAssertGreaterThan(primaryNominal, secondaryNominal + 2.5)

                // Red, orange, and green semantic colors must stay chromatically distinct.
                XCTAssertNotEqual(palette.semanticRed, palette.semanticOrange)
                XCTAssertNotEqual(palette.semanticOrange, palette.semanticGreen)
                XCTAssertGreaterThan(palette.semanticOrange.green, palette.semanticRed.green * 0.8)
                XCTAssertGreaterThan(palette.semanticGreen.green, palette.semanticGreen.red)
            }
        }
    }

    func testPaleAndDarkBrandWaterColorsCalibrateForReadableBarsWithoutMutatingInput() {
        let challengingAccents: [(name: String, srgb: TooltipSRGB)] = [
            ("paleAqua", TooltipSRGB(red: 0.600, green: 0.965, blue: 1.000)),
            ("paleYellow", TooltipSRGB(red: 0.996, green: 0.941, blue: 0.541)),
            ("pastelMint", TooltipSRGB(red: 0.733, green: 0.969, blue: 0.816)),
            ("pureWhite", .white),
            ("midnightNavy", TooltipSRGB(red: 0.059, green: 0.090, blue: 0.165)),
            ("pureDeepBlue", TooltipSRGB(red: 0.000, green: 0.000, blue: 1.000)),
            ("pureBlack", .black),
            ("systemCobalt", .defaultAccent)
        ]

        for sample in challengingAccents {
            let inputNSColor = NSColor(
                srgbRed: sample.srgb.red,
                green: sample.srgb.green,
                blue: sample.srgb.blue,
                alpha: 1.0
            )
            let beforeSRGB = TooltipSRGB(nsColor: inputNSColor)

            for scheme in [ColorScheme.light, ColorScheme.dark] {
                let palette = TooltipReadabilityPalette.resolve(
                    colorScheme: scheme,
                    accentColor: inputNSColor,
                    reduceTransparency: false,
                    colorSchemeContrast: .standard
                )

                let worstContrast = palette.minimumContrastAcrossBackdrops(for: palette.calibratedBarAccent)
                XCTAssertGreaterThanOrEqual(
                    worstContrast,
                    4.5,
                    "\(sample.name) in \(scheme) calibrated bar contrast too low: \(worstContrast)"
                )

                let grad = palette.barGradient(forRemainingPercent: 68)
                XCTAssertEqual(grad.leading.alpha, 1.0, accuracy: 1e-6)
                XCTAssertEqual(grad.trailing.alpha, 1.0, accuracy: 1e-6)
                XCTAssertGreaterThanOrEqual(
                    palette.surface.nominalCompositeSurface.contrastRatio(with: grad.leading),
                    4.0,
                    "\(sample.name) in \(scheme) leading bar gradient lost contrast"
                )

                // Chromatic brand water colors must preserve hue alignment after contrast calibration.
                if sample.srgb.hsv.saturation >= 0.15 {
                    let rawHue = sample.srgb.hsv.hue
                    let calHue = palette.calibratedBarAccent.hsv.hue
                    let hueDistance = min(abs(rawHue - calHue), 1.0 - abs(rawHue - calHue))
                    XCTAssertLessThan(
                        hueDistance,
                        0.05,
                        "\(sample.name) shifted hue unexpectedly in \(scheme): \(rawHue) -> \(calHue)"
                    )
                    XCTAssertGreaterThan(
                        palette.calibratedBarAccent.hsv.saturation,
                        0.20,
                        "\(sample.name) lost chromatic identity in \(scheme)"
                    )
                }
            }

            // Input NSColor instance for Dock water rendering must remain untouched.
            XCTAssertEqual(TooltipSRGB(nsColor: inputNSColor), beforeSRGB)
        }
    }

    func testFrostedMatteUndercoatPreservesSubtleTranslucencyAndSolidAccessibilityFallbacks() {
        let lightStandard = TooltipReadabilityPalette.resolve(
            colorScheme: .light,
            accent: .defaultAccent,
            reduceTransparency: false,
            increasedContrast: false
        )
        let darkStandard = TooltipReadabilityPalette.resolve(
            colorScheme: .dark,
            accent: .defaultAccent,
            reduceTransparency: false,
            increasedContrast: false
        )

        // Standard mode: uses glass/material backdrop + perceptible subtle translucency,
        // while anchoring luminance so light stays light over black and dark never white-flashes over white.
        XCTAssertTrue(lightStandard.surface.usesTranslucentBackdrop)
        XCTAssertTrue(darkStandard.surface.usesTranslucentBackdrop)
        XCTAssertGreaterThan(lightStandard.surface.topFill.alpha, 0.75)
        XCTAssertLessThan(lightStandard.surface.topFill.alpha, 0.92)
        XCTAssertGreaterThan(darkStandard.surface.topFill.alpha, 0.75)
        XCTAssertLessThan(darkStandard.surface.topFill.alpha, 0.92)

        XCTAssertGreaterThan(
            lightStandard.surface.brightestCompositeSurface.relativeLuminance,
            lightStandard.surface.darkestCompositeSurface.relativeLuminance + 0.10
        )
        XCTAssertGreaterThan(lightStandard.surface.darkestCompositeSurface.relativeLuminance, 0.60)
        XCTAssertLessThan(darkStandard.surface.brightestCompositeSurface.relativeLuminance, 0.06)

        // Reduce Transparency: disables translucent material/glass and provides 100% opaque solid base.
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let opaquePalette = TooltipReadabilityPalette.resolve(
                colorScheme: scheme,
                accent: .defaultAccent,
                reduceTransparency: true,
                increasedContrast: false
            )
            XCTAssertFalse(opaquePalette.surface.usesTranslucentBackdrop)
            XCTAssertEqual(opaquePalette.surface.topFill.alpha, 1.0, accuracy: 1e-6)
            XCTAssertEqual(opaquePalette.surface.bottomFill.alpha, 1.0, accuracy: 1e-6)
            XCTAssertEqual(
                opaquePalette.surface.topFill.composited(over: .black),
                opaquePalette.surface.topFill.composited(over: .white)
            )
            XCTAssertEqual(
                opaquePalette.surface.bottomFill.composited(over: .black),
                opaquePalette.surface.bottomFill.composited(over: .white)
            )
        }

        // Increased Contrast: near-solid base, crisper border, and elevated foreground contrast.
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let standard = TooltipReadabilityPalette.resolve(
                colorScheme: scheme,
                accent: .defaultAccent,
                reduceTransparency: false,
                increasedContrast: false
            )
            let highContrast = TooltipReadabilityPalette.resolve(
                colorScheme: scheme,
                accent: .defaultAccent,
                reduceTransparency: false,
                increasedContrast: true
            )
            XCTAssertGreaterThanOrEqual(highContrast.surface.topFill.alpha, 0.95)
            XCTAssertGreaterThan(highContrast.surface.borderLineWidth, standard.surface.borderLineWidth)
            XCTAssertGreaterThan(
                highContrast.minimumContrastAcrossBackdrops(for: highContrast.secondaryText),
                standard.minimumContrastAcrossBackdrops(for: standard.secondaryText)
            )
        }
    }

    func testThresholdBoundariesAndRoundingContract() {
        let palette = TooltipReadabilityPalette.resolve(colorScheme: .light, accent: .defaultAccent)

        // <= 15 critical red, <= 30 warning orange, > 30 normal primary / calibrated brand accent.
        XCTAssertEqual(palette.heroTextColor(forRemainingPercent: -5.0), palette.semanticRed)
        XCTAssertEqual(palette.heroTextColor(forRemainingPercent: 0.0), palette.semanticRed)
        XCTAssertEqual(palette.heroTextColor(forRemainingPercent: 15.0), palette.semanticRed)
        XCTAssertEqual(palette.heroTextColor(forRemainingPercent: 15.01), palette.semanticOrange)
        XCTAssertEqual(palette.heroTextColor(forRemainingPercent: 30.0), palette.semanticOrange)
        XCTAssertEqual(palette.heroTextColor(forRemainingPercent: 30.01), palette.primaryText)
        XCTAssertEqual(palette.heroTextColor(forRemainingPercent: 100.0), palette.primaryText)
        XCTAssertEqual(palette.heroTextColor(forRemainingPercent: .nan), palette.primaryText)

        XCTAssertEqual(palette.rowPercentTextColor(forRemainingPercent: 15.0), palette.semanticRed)
        XCTAssertEqual(palette.rowPercentTextColor(forRemainingPercent: 15.01), palette.primaryText)
        XCTAssertEqual(palette.rowPercentTextColor(forRemainingPercent: 30.0), palette.primaryText)

        XCTAssertEqual(palette.barAccent(forRemainingPercent: 15.0), palette.barRed)
        XCTAssertEqual(palette.barAccent(forRemainingPercent: 15.01), palette.barOrange)
        XCTAssertEqual(palette.barAccent(forRemainingPercent: 30.0), palette.barOrange)
        XCTAssertEqual(palette.barAccent(forRemainingPercent: 30.01), palette.calibratedBarAccent)

        // Boundary-honest display rounding via QuotaSnapshot.displayPercentInt.
        XCTAssertEqual(TooltipReadoutFormatter.formattedPercent(0.0, showPercentageSign: true), "0%")
        XCTAssertEqual(TooltipReadoutFormatter.formattedPercent(0.4, showPercentageSign: true), "1%")
        XCTAssertEqual(TooltipReadoutFormatter.formattedPercent(99.4, showPercentageSign: true), "99%")
        XCTAssertEqual(TooltipReadoutFormatter.formattedPercent(100.0, showPercentageSign: false), "100")

        // Clamping & NaN safety for bar geometry.
        XCTAssertEqual(TooltipReadoutFormatter.barProgressFraction(-12.0), 0.0, accuracy: 1e-6)
        XCTAssertEqual(TooltipReadoutFormatter.barProgressFraction(42.5), 0.425, accuracy: 1e-6)
        XCTAssertEqual(TooltipReadoutFormatter.barProgressFraction(135.0), 1.0, accuracy: 1e-6)
        XCTAssertEqual(TooltipReadoutFormatter.barProgressFraction(.nan), 0.0, accuracy: 1e-6)
        XCTAssertEqual(TooltipReadoutFormatter.barProgressFraction(.infinity), 0.0, accuracy: 1e-6)
    }

    func testMissingPercentNeverFabricates100WhileRealBalanceAndCreditsRemainReadable() {
        let noData = TooltipReadoutFormatter.heroValueText(
            balanceDisplay: nil,
            creditsRemaining: nil as Int?,
            creditsTotal: nil as Int?,
            remainingPercent: nil,
            showPercentageSign: true
        )
        XCTAssertNil(noData)

        let blankBalanceNoPercent = TooltipReadoutFormatter.heroValueText(
            balanceDisplay: "   ",
            creditsRemaining: nil as Int?,
            creditsTotal: nil as Int?,
            remainingPercent: nil,
            showPercentageSign: true
        )
        XCTAssertNil(blankBalanceNoPercent)

        let balanceWithoutPercent = TooltipReadoutFormatter.heroValueText(
            balanceDisplay: "$18.50",
            creditsRemaining: nil as Int?,
            creditsTotal: nil as Int?,
            remainingPercent: nil,
            showPercentageSign: true
        )
        XCTAssertEqual(balanceWithoutPercent, "$18.50")

        let creditsOnlyWithoutPercent = TooltipReadoutFormatter.heroValueText(
            balanceDisplay: nil,
            creditsRemaining: 420,
            creditsTotal: nil,
            remainingPercent: nil,
            showPercentageSign: true
        )
        XCTAssertEqual(creditsOnlyWithoutPercent, "420 积分")

        let creditsWithTotalWithoutPercent = TooltipReadoutFormatter.heroValueText(
            balanceDisplay: nil,
            creditsRemaining: 420,
            creditsTotal: 1000,
            remainingPercent: nil,
            showPercentageSign: true
        )
        XCTAssertEqual(creditsWithTotalWithoutPercent, "420 / 1000")

        let creditsWithZeroTotal = TooltipReadoutFormatter.heroValueText(
            balanceDisplay: nil,
            creditsRemaining: 420,
            creditsTotal: 0,
            remainingPercent: nil,
            showPercentageSign: true
        )
        XCTAssertEqual(creditsWithZeroTotal, "420 积分")

        let darkPalette = TooltipReadabilityPalette.resolve(colorScheme: .dark, accent: .defaultAccent)
        XCTAssertEqual(darkPalette.heroTextColor(forRemainingPercent: nil), darkPalette.primaryText)
    }

    func testMalformedAndSpecialNSColorsFallbackDeterministically() {
        let grayscaleWhite = NSColor(white: 0.96, alpha: 1.0)
        let transparentClear = NSColor.clear
        let extendedP3 = NSColor(displayP3Red: 1.35, green: -0.25, blue: 0.65, alpha: 1.0)
        let patternColor = NSColor(patternImage: NSImage(size: NSSize(width: 2, height: 2)))

        for color in [grayscaleWhite, transparentClear, extendedP3, patternColor] {
            for scheme in [ColorScheme.light, ColorScheme.dark] {
                let palette = TooltipReadabilityPalette.resolve(
                    colorScheme: scheme,
                    accentColor: color,
                    reduceTransparency: false,
                    colorSchemeContrast: .standard
                )
                XCTAssertGreaterThanOrEqual(
                    palette.minimumContrastAcrossBackdrops(for: palette.calibratedBarAccent),
                    4.5
                )
            }
        }
    }

    @MainActor
    func testTooltipContentViewInitializesCleanly() async {
        let view = TooltipContentView(
            snapshot: nil,
            detailMode: .multiModel,
            showPercentageSign: true,
            accentColor: .systemBlue
        )
        XCTAssertNil(view.snapshot)
    }
}
