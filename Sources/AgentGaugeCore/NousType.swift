import AppKit
import CoreText
import SwiftUI

private struct FontKey: Hashable { let size, weight: CGFloat }

@MainActor public enum NousType {
    private static var cache: [FontKey: NSFont] = [:]
    private static let baseDescriptor: CTFontDescriptor? = {
        guard let url = Bundle.main.url(forResource: "CabinetGrotesk-Variable", withExtension: "ttf") else { return nil }
        _ = CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        return (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first
    }()

    public static func english(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        guard let base = baseDescriptor else { return NSFont.systemFont(ofSize: size, weight: weight) }
        let w = wght(for: weight)
        let key = FontKey(size: size, weight: w)
        if let cached = cache[key] { return cached }
        if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
        let varied: CTFontDescriptor? = CTFontDescriptorCreateCopyWithVariation(base, NSNumber(value: 0x77676874) as CFNumber, w)
        let font = CTFontCreateWithFontDescriptor(varied ?? base, size * 1.06, nil) as NSFont
        cache[key] = font
        return font
    }

    public static func label(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> Font {
        Font(labelFont(text, size: size, weight: weight) as CTFont)
    }

    public static func labelFont(_ text: String, size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        isEnglishBrand(text) ? english(size: size, weight: weight) : NSFont.systemFont(ofSize: size, weight: weight)
    }

    private static func wght(for weight: NSFont.Weight) -> CGFloat {
        if weight.rawValue >= NSFont.Weight.bold.rawValue { return 700 }
        if weight.rawValue >= NSFont.Weight.semibold.rawValue { return 600 }
        return weight.rawValue >= NSFont.Weight.medium.rawValue ? 500 : 400
    }

    private static func isEnglishBrand(_ text: String) -> Bool {
        var hasLatin = false
        for s in text.unicodeScalars {
            if s.properties.isAlphabetic && s.value < 0x250 { hasLatin = true }
            else if !((0x30...0x39).contains(s.value) || s.value == 0x20) { return false }
        }
        return hasLatin
    }
}
