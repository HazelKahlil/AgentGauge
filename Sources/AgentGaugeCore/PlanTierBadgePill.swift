import AppKit
import CoreText
import SwiftUI

@MainActor
public struct PlanTierBadgePill: View {
    public enum SizeStyle: Sendable, Equatable, Hashable, CaseIterable {
        case regular, compact
    }

    @Environment(\.colorScheme) private var colorScheme
    private let text: String
    private let accentColor: NSColor
    private let size: SizeStyle

    nonisolated public init(text: String, accentColor: NSColor, size: SizeStyle = .regular) {
        self.text = text
        self.accentColor = accentColor
        self.size = size
    }

    public var body: some View {
        let parsed = Self.parse(text)
        if parsed.title != nil || parsed.multiplier != nil {
            let tier = Self.classify(parsed.title)
            let reg = size == .regular
            let fontSize: CGFloat = reg ? 10.0 : 9.5
            let pad: CGFloat = reg ? 6.5 : 5.6
            let pal = BadgePalette.resolve(tier: tier, accent: accentColor, isDark: colorScheme == .dark)
            let weight: NSFont.Weight = tier.isEnamel ? .semibold : .medium
            let isEnglish = parsed.title?.unicodeScalars.allSatisfy { $0.isASCII || !CharacterSet.letters.contains($0) } ?? true
            let titleFont = isEnglish
                ? NousType.english(size: fontSize, weight: weight)
                : NSFont.systemFont(ofSize: fontSize, weight: weight)
            let digitFont = NSFont.monospacedDigitSystemFont(ofSize: fontSize, weight: .semibold)
            let timesFont = NSFont.systemFont(ofSize: reg ? 8.5 : 8.0, weight: .semibold)

            HStack(alignment: .center, spacing: 0) {
                if tier.isEnamel {
                    let side: CGFloat = reg ? 8.2 : 7.4
                    EmblemFacetShape(tier: tier)
                        .fill(Self.goldEmblemGradient, style: FillStyle(eoFill: true))
                        .frame(width: side, height: side)
                        .fixedSize()
                        .layoutPriority(2)
                        .padding(.trailing, reg ? 3.8 : 3.2)
                }
                if let title = parsed.title {
                    let tag = (isEnglish ? "f1" : "sy") + (tier.isEnamel ? "s" : "m")
                    alignedText(title, font: titleFont, tag: tag, stripDescenders: isEnglish)
                        .tracking(isEnglish ? 0.12 : 0)
                        .foregroundStyle(pal.titleColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                if let mult = parsed.multiplier {
                    HStack(alignment: .center, spacing: 0.5) {
                        alignedText(mult, font: digitFont, tag: "num")
                        alignedText("×", font: timesFont, tag: "sym")
                    }
                    .foregroundStyle(pal.multiplierColor)
                    .lineLimit(1)
                    .fixedSize()
                    .layoutPriority(2)
                    .padding(.leading, parsed.title != nil ? (reg ? 3.2 : 2.8) : 0)
                }
            }
            .padding(.leading, tier.isEnamel ? pad - 0.9 : pad)
            .padding(.trailing, pad)
            .frame(height: reg ? 18 : 16)
            .background(surfaceBackground(isEnamel: tier.isEnamel, pal: pal, rimWidth: reg ? 1.0 : 0.9))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel([parsed.title, parsed.multiplier.map { "\($0)×" }].compactMap { $0 }.joined(separator: " "))
        }
    }

    private func alignedText(_ content: String, font: NSFont, tag: String, stripDescenders: Bool = false) -> some View {
        let midY = Self.inkMidY(for: content, font: font, tag: tag, stripDescenders: stripDescenders)
        return Text(content)
            .font(Font(font as CTFont))
            .alignmentGuide(VerticalAlignment.center) { $0[.firstTextBaseline] - midY }
    }

    @ViewBuilder
    private func surfaceBackground(isEnamel: Bool, pal: BadgePalette, rimWidth: CGFloat) -> some View {
        let shape = Capsule(style: .continuous)
        if isEnamel {
            ZStack {
                shape.fill(LinearGradient(
                    stops: [.init(color: pal.bodyTop, location: 0.0),
                            .init(color: pal.bodyMid, location: 0.52),
                            .init(color: pal.bodyBottom, location: 1.0)],
                    startPoint: UnitPoint(x: 0.28, y: 0.0), endPoint: UnitPoint(x: 0.68, y: 1.0)))
                shape.inset(by: rimWidth).fill(LinearGradient(
                    stops: [.init(color: .white.opacity(0.13), location: 0.0),
                            .init(color: .white.opacity(0.03), location: 0.38),
                            .init(color: .clear, location: 0.56),
                            .init(color: .black.opacity(0.22), location: 1.0)],
                    startPoint: UnitPoint(x: 0.28, y: 0.0), endPoint: UnitPoint(x: 0.64, y: 1.0)))
                shape.inset(by: rimWidth).strokeBorder(LinearGradient(
                    stops: [.init(color: .white.opacity(0.30), location: 0.0),
                            .init(color: pal.halo, location: 0.28),
                            .init(color: .clear, location: 0.56),
                            .init(color: .black.opacity(0.26), location: 1.0)],
                    startPoint: UnitPoint(x: 0.18, y: 0.0), endPoint: UnitPoint(x: 0.82, y: 1.0)), lineWidth: 0.55)
                shape.strokeBorder(Self.goldRimGradient, lineWidth: rimWidth)
            }
        } else {
            ZStack {
                shape.fill(LinearGradient(
                    colors: [pal.bodyTop, pal.bodyBottom],
                    startPoint: UnitPoint(x: 0.24, y: 0.0), endPoint: UnitPoint(x: 0.76, y: 1.0)))
                shape.strokeBorder(LinearGradient(
                    colors: [pal.rimLight, pal.rimShadow],
                    startPoint: UnitPoint(x: 0.18, y: 0.0), endPoint: UnitPoint(x: 0.82, y: 1.0)), lineWidth: 0.75)
            }
        }
    }

    private static let multiplierRegex = try? NSRegularExpression(
        pattern: #"(?:^|[\s·•∙|/\-–—]+)(\d+(?:\.\d+)?)\s*[xX×]$"#
    )
    private static var inkMidYCache: [String: CGFloat] = [:]

    private static let goldEmblemGradient = LinearGradient(
        stops: [.init(color: Color(red: 0.99, green: 0.93, blue: 0.75), location: 0.0),
                .init(color: Color(red: 0.89, green: 0.75, blue: 0.46), location: 0.55),
                .init(color: Color(red: 0.74, green: 0.58, blue: 0.31), location: 1.0)],
        startPoint: UnitPoint(x: 0.2, y: 0.0), endPoint: UnitPoint(x: 0.8, y: 1.0))

    private static let goldRimGradient = LinearGradient(
        stops: [.init(color: Color(red: 0.98, green: 0.91, blue: 0.72), location: 0.00),
                .init(color: Color(red: 0.88, green: 0.75, blue: 0.48), location: 0.24),
                .init(color: Color(red: 0.73, green: 0.59, blue: 0.34), location: 0.54),
                .init(color: Color(red: 0.50, green: 0.38, blue: 0.20), location: 0.82),
                .init(color: Color(red: 0.64, green: 0.50, blue: 0.28), location: 1.00)],
        startPoint: UnitPoint(x: 0.14, y: 0.0), endPoint: UnitPoint(x: 0.86, y: 1.0))

    private static func parse(_ raw: String) -> (title: String?, multiplier: String?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (nil, nil) }
        let nsRange = NSRange(trimmed.startIndex..<trimmed.endIndex, in: trimmed)
        guard let match = multiplierRegex?.firstMatch(in: trimmed, range: nsRange),
              let fullRange = Range(match.range, in: trimmed),
              let numRange = Range(match.range(at: 1), in: trimmed)
        else { return (trimmed, nil) }
        let seps = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·•∙|/-–—"))
        let prefix = trimmed[..<fullRange.lowerBound].trimmingCharacters(in: seps)
        return (prefix.isEmpty ? nil : prefix, String(trimmed[numRange]))
    }

    private static func classify(_ title: String?) -> BadgeTier {
        guard let title else { return .unknown }
        let t = Set(title.lowercased().split { !$0.isASCII || !$0.isLetter }.map(String.init))
        if !t.isDisjoint(with: ["api", "payg"]) || title.contains("余额") || title.contains("按量") { return .api }
        if !t.isDisjoint(with: ["free", "trial"]) || title.contains("免费") || title.contains("试用") { return .free }
        if t.contains("enterprise") || title.contains("企业") { return .enterprise }
        if !t.isDisjoint(with: ["team", "teams", "business"]) || title.contains("团队") || title.contains("商业") { return .team }
        if t.contains("ultra") { return .ultra }
        if t.contains("max") { return .max }
        if !t.isDisjoint(with: ["pro", "lite", "premium"]) { return .pro }
        return t.contains("plus") ? .plus : .unknown
    }

    private static func inkMidY(for text: String, font: NSFont, tag: String, stripDescenders: Bool = false) -> CGFloat {
        let stripped = stripDescenders
            ? String(text.unicodeScalars.filter { !"gjpqy,;".unicodeScalars.contains($0) }).trimmingCharacters(in: .whitespaces)
            : ""
        let sample = stripped.isEmpty ? text : stripped
        let key = "\(tag)|\(font.fontName)|\(Int((font.pointSize * 100).rounded()))|\(sample)"
        if let cached = inkMidYCache[key] { return cached }
        let attr = NSAttributedString(string: sample, attributes: [.font: font])
        let bounds = CTLineGetBoundsWithOptions(CTLineCreateWithAttributedString(attr as CFAttributedString), .useGlyphPathBounds)
        let midY = (!bounds.isNull && !bounds.isEmpty && bounds.midY.isFinite) ? bounds.midY : font.capHeight * 0.5
        if inkMidYCache.count >= 128 { inkMidYCache.removeAll(keepingCapacity: true) }
        inkMidYCache[key] = midY
        return midY
    }
}

private enum BadgeTier: Sendable {
    case pro, max, ultra, team, enterprise, free, plus, api, unknown
    var isEnamel: Bool {
        switch self {
        case .pro, .max, .ultra, .team, .enterprise: true
        case .free, .plus, .api, .unknown: false
        }
    }
}

private struct BadgePalette: Sendable {
    let bodyTop, bodyMid, bodyBottom, halo, rimLight, rimShadow, titleColor, multiplierColor: Color

    static func resolve(tier: BadgeTier, accent: NSColor, isDark: Bool) -> BadgePalette {
        func rgb(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1) -> Color { Color(red: r, green: g, blue: b).opacity(a) }
        if tier.isEnamel {
            let (top, mid, bot, halo): (Color, Color, Color, Color) = switch tier {
            case .pro: (rgb(0.10, 0.25, 0.46), rgb(0.06, 0.17, 0.34), rgb(0.04, 0.11, 0.23), rgb(0.40, 0.66, 0.96, 0.18))
            case .max: (rgb(0.47, 0.11, 0.20), rgb(0.34, 0.07, 0.14), rgb(0.22, 0.04, 0.09), rgb(0.95, 0.46, 0.58, 0.17))
            case .ultra: (rgb(0.31, 0.15, 0.50), rgb(0.21, 0.09, 0.37), rgb(0.13, 0.05, 0.24), rgb(0.74, 0.54, 0.98, 0.18))
            default: (rgb(0.09, 0.33, 0.25), rgb(0.05, 0.23, 0.17), rgb(0.03, 0.14, 0.11), rgb(0.40, 0.85, 0.67, 0.17))
            }
            return BadgePalette(
                bodyTop: top, bodyMid: mid, bodyBottom: bot, halo: halo, rimLight: .clear, rimShadow: .clear,
                titleColor: rgb(0.98, 0.96, 0.90), multiplierColor: rgb(0.97, 0.88, 0.65))
        }
        var h: CGFloat = 0.61, s: CGFloat = 0.0, b: CGFloat = 0.50
        accent.usingColorSpace(.sRGB)?.getHue(&h, saturation: &s, brightness: &b, alpha: nil)
        let (hue, sat): (CGFloat, CGFloat) = switch tier {
        case .free: (0.61, 0.06)
        case .api: (0.56, 0.34)
        case .plus: s >= 0.10 ? (h, max(s, 0.46)) : (0.60, 0.50)
        default: s >= 0.10 ? (h, min(s, 0.65)) : (0.61, 0.08)
        }
        func hsb(_ sc: CGFloat, _ br: CGFloat, _ al: Double = 1) -> Color {
            Color(hue: hue, saturation: min(max(sc, 0), 1), brightness: br).opacity(al)
        }
        return isDark
            ? BadgePalette(
                bodyTop: hsb(sat * 0.52, 0.33, 0.46), bodyMid: .clear, bodyBottom: hsb(sat * 0.58, 0.23, 0.38),
                halo: .clear, rimLight: hsb(sat * 0.35, 0.88, 0.28), rimShadow: hsb(sat * 0.42, 0.52, 0.12),
                titleColor: hsb(min(sat * 0.46, 0.34), 0.91), multiplierColor: hsb(min(sat * 0.54, 0.42), 0.98))
            : BadgePalette(
                bodyTop: hsb(min(sat * 0.18, 0.13), 0.975), bodyMid: .clear, bodyBottom: hsb(min(sat * 0.26, 0.18), 0.942),
                halo: .clear, rimLight: hsb(min(sat * 0.40, 0.30), 0.58, 0.18), rimShadow: hsb(min(sat * 0.48, 0.36), 0.42, 0.28),
                titleColor: hsb(min(sat * 0.85, 0.72), 0.33), multiplierColor: hsb(min(sat * 0.95, 0.80), 0.23))
    }
}

private struct EmblemFacetShape: Shape {
    let tier: BadgeTier

    func path(in rect: CGRect) -> Path {
        let cx = rect.midX, cy = rect.midY, r = min(rect.width, rect.height) * 0.5
        var p = Path()
        func poly(_ pts: [(CGFloat, CGFloat)]) {
            guard let first = pts.first else { return }
            p.move(to: CGPoint(x: cx + first.0 * r, y: cy + first.1 * r))
            for pt in pts.dropFirst() { p.addLine(to: CGPoint(x: cx + pt.0 * r, y: cy + pt.1 * r)) }
            p.closeSubpath()
        }
        switch tier {
        case .pro:
            poly([(0, -0.92), (0.76, 0), (0, 0.92), (-0.76, 0)])
            poly([(0, -0.38), (0.31, 0), (0, 0.38), (-0.31, 0)])
        case .max:
            poly([(0, -0.96), (0.27, -0.27), (0.96, 0), (0.27, 0.27), (0, 0.96), (-0.27, 0.27), (-0.96, 0), (-0.27, -0.27)])
        case .ultra:
            poly([(-0.74, 0.80), (0.74, 0.80), (0.92, -0.26), (0.36, 0.20), (0, -0.80), (-0.36, 0.20), (-0.92, -0.26)])
        case .team:
            poly([(-0.17, -0.62), (-0.94, -0.16), (-0.58, 0.62), (-0.17, 0.24)])
            poly([(0.17, -0.62), (0.94, -0.16), (0.58, 0.62), (0.17, 0.24)])
        default:
            for s: CGFloat in [0.90, 0.40] {
                poly((0..<6).map { (i: Int) -> (CGFloat, CGFloat) in
                    let a = CGFloat(i) * (.pi / 3) - .pi / 2
                    return (cos(a) * s, sin(a) * s)
                })
            }
        }
        return p
    }
}
