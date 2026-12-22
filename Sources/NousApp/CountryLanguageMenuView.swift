import NousCore
import AppKit
import ImageIO
import SwiftUI
import os

// MARK: - 1. 10-Country Diorama Scene Definitions (232 × 124pt Horizon)

private struct CountryBurst: Sendable {
    let x: Double
    let y: Double
    let r: Double
    let late: Double
    let color: Color
}

private struct CountryBird: Sendable {
    let fromX: Double
    let fromY: Double
    let toX: Double
    let toY: Double
    let late: Double
    let takes: Double
    let size: Double
    let beat: Double
    let lift: Double
}

private struct CountryPlane: Sendable {
    let x: Double
    let y: Double
    let colorIndex: Int
}

private enum CountryPartKind: Sendable {
    case rise(src: String)
    case lay(src: String)
    case spin(src: String, x: Double, y: Double, speed: Double)
    case float(src: String, sway: Double)
    case cross(src: String, from: Double, to: Double, takes: Double, bob: Double, climb: Double)
    case birds(src: String, frames: Int, flock: [CountryBird])
    case petals(src: String, frames: Int, count: Int)
    case sea(src: String, frames: Int, high: Double)
    case lights(src: String, isLamps: Bool)
    case smoke(src: String, frames: Int, from: Double, to: Double, takes: Double, planes: [CountryPlane])
    case fireworks(bursts: [CountryBurst])

    var spriteSpec: CountrySpriteSpec? {
        switch self {
        case .rise(let s), .lay(let s), .spin(let s, _, _, _), .float(let s, _),
             .cross(let s, _, _, _, _, _), .lights(let s, _):
            return CountrySpriteSpec(key: s, layout: .stageFull)
        case .birds(let s, let n, let flock):
            let maxPts = flock.map(\.size).max() ?? 24.0
            let pxSide = max(28, min(120, Int(ceil(maxPts * 2.0))))
            return CountrySpriteSpec(key: s, layout: .horizontalStrip(frames: n, targetWidth: pxSide, targetHeight: pxSide))
        case .petals(let s, let n, _):
            return CountrySpriteSpec(key: s, layout: .horizontalStrip(frames: n, targetWidth: 24, targetHeight: 24))
        case .smoke(let s, let n, _, _, _, _):
            return CountrySpriteSpec(key: s, layout: .horizontalStrip(frames: n, targetWidth: 24, targetHeight: 24))
        case .sea(let s, let n, let high):
            let pxH = max(16, Int(ceil(high * 2.0)))
            return CountrySpriteSpec(key: s, layout: .verticalStrip(frames: n, targetWidth: 464, targetHeight: pxH))
        case .fireworks:
            return nil
        }
    }
}

private struct CountrySpriteSpec: Hashable, Sendable {
    enum Layout: Hashable, Sendable {
        case stageFull
        case horizontalStrip(frames: Int, targetWidth: Int, targetHeight: Int)
        case verticalStrip(frames: Int, targetWidth: Int, targetHeight: Int)
    }

    let key: String
    let layout: Layout
}

private struct CountryPart: Sendable {
    let late: Double
    let kind: CountryPartKind
}

private enum CountryCatalog {
    static let wide: Double = 232
    static let tall: Double = 124
    static let stagePixelWidth: Int = 464
    static let stagePixelHeight: Int = 248
    static let staySeconds: Double = 1.72
    static let awaySeconds: Double = 0.46
    static let rapidSwitchMultiplier: Double = 3.6
    static let waitSeconds: Double = 0.0

    private static func hexColor(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(red: r / 255.0, green: g / 255.0, blue: b / 255.0)
    }

    /// Pre-built static scene table: O(1) lookup, zero per-frame allocations.
    static let cachedParts: [AppLanguage: [CountryPart]] = {
        var map: [AppLanguage: [CountryPart]] = [:]
        for lang in AppLanguage.allCases {
            map[lang] = buildParts(for: lang)
        }
        return map
    }()

    /// Unique sprite specs across all 10 countries so shared strips (e.g. `tr/sea`) decode once.
    static let allUniqueSpecs: [CountrySpriteSpec] = {
        var seen = Set<String>()
        var result: [CountrySpriteSpec] = []
        for lang in AppLanguage.allCases {
            for part in cachedParts[lang] ?? [] {
                if let spec = part.kind.spriteSpec, seen.insert(spec.key).inserted {
                    result.append(spec)
                }
            }
        }
        return result
    }()

    static func parts(for lang: AppLanguage) -> [CountryPart] {
        cachedParts[lang] ?? []
    }

    static func specs(for lang: AppLanguage) -> [CountrySpriteSpec] {
        var seen = Set<String>()
        var result: [CountrySpriteSpec] = []
        for part in parts(for: lang) {
            if let spec = part.kind.spriteSpec, seen.insert(spec.key).inserted {
                result.append(spec)
            }
        }
        return result
    }

    private static func buildParts(for lang: AppLanguage) -> [CountryPart] {
        switch lang {
        case .zh:
            return [
                .init(late: 0.24, kind: .float(src: "zh/lantern2", sway: 1.3)),
                .init(late: 0.00, kind: .rise(src: "zh/hills")),
                .init(late: 0.07, kind: .rise(src: "zh/temple")),
                .init(late: 0.13, kind: .rise(src: "zh/front")),
                .init(late: 0.20, kind: .float(src: "zh/lantern1", sway: 2.4)),
                .init(late: 0.16, kind: .float(src: "zh/lantern3", sway: 0.7)),
                .init(late: 0.12, kind: .float(src: "zh/lantern0", sway: 0.0)),
            ]
        case .en:
            return [
                .init(late: 0.00, kind: .rise(src: "en/towers")),
                .init(late: 0.08, kind: .rise(src: "en/street")),
                .init(late: 0.14, kind: .rise(src: "en/liberty")),
                .init(late: 0.00, kind: .lay(src: "en/road")),
                .init(late: 0.10, kind: .cross(src: "en/cab2", from: 122, to: -96, takes: 1.9, bob: 0.15, climb: 0)),
                .init(late: 0.00, kind: .cross(src: "en/cab1", from: -134, to: 92, takes: 1.95, bob: 0.15, climb: 0)),
                .init(late: 0.00, kind: .birds(src: "en/pigeon", frames: 16, flock: [
                    .init(fromX: -14, fromY: 40, toX: 190, toY: 26, late: 0.10, takes: 1.8, size: 13, beat: 4.2, lift: 10),
                    .init(fromX: -24, fromY: 48, toX: 182, toY: 32, late: 0.14, takes: 1.8, size: 12, beat: 4.6, lift: 11),
                    .init(fromX: -20, fromY: 28, toX: 186, toY: 16, late: 0.20, takes: 1.8, size: 11, beat: 4.4, lift: 9),
                    .init(fromX: -36, fromY: 38, toX: 172, toY: 24, late: 0.16, takes: 1.8, size: 12, beat: 4.1, lift: 12),
                    .init(fromX: -40, fromY: 56, toX: 168, toY: 42, late: 0.22, takes: 1.8, size: 10, beat: 4.8, lift: 10),
                ])),
            ]
        case .ja:
            return [
                .init(late: 0.00, kind: .rise(src: "ja/fuji")),
                .init(late: 0.06, kind: .rise(src: "ja/trees")),
                .init(late: 0.10, kind: .rise(src: "ja/pagoda")),
                .init(late: 0.15, kind: .rise(src: "ja/torii")),
                .init(late: 0.18, kind: .rise(src: "ja/sakura")),
                .init(late: 0.00, kind: .lay(src: "ja/track")),
                .init(late: 0.05, kind: .cross(src: "ja/train", from: -190, to: 40, takes: 1.95, bob: 0, climb: 0)),
                .init(late: 0.10, kind: .petals(src: "ja/petal", frames: 24, count: 46)),
            ]
        case .de:
            return [
                .init(late: 0.00, kind: .rise(src: "de/alps")),
                .init(late: 0.03, kind: .rise(src: "de/valley")),
                .init(late: 0.46, kind: .cross(src: "de/train", from: 172, to: -122, takes: 1.95, bob: 0, climb: 0)),
                .init(late: 0.08, kind: .rise(src: "de/village")),
                .init(late: 0.06, kind: .rise(src: "de/hill")),
                .init(late: 0.10, kind: .rise(src: "de/castle")),
                .init(late: 0.00, kind: .lay(src: "de/road")),
                .init(late: 0.00, kind: .cross(src: "de/beetle", from: -132, to: 70, takes: 1.95, bob: 0.25, climb: 0)),
                .init(late: 0.10, kind: .petals(src: "de/leaf", frames: 24, count: 30)),
            ]
        case .es:
            return [
                .init(late: 0.00, kind: .rise(src: "es/sagrada")),
                .init(late: 0.06, kind: .rise(src: "es/land")),
                .init(late: 0.06, kind: .rise(src: "es/mills")),
                .init(late: 0.06, kind: .spin(src: "es/sails1", x: 171.0, y: 102.6, speed: 95)),
                .init(late: 0.06, kind: .spin(src: "es/sails0", x: 157.5, y: 97.3, speed: 80)),
                .init(late: 0.10, kind: .petals(src: "es/rose", frames: 24, count: 34)),
            ]
        case .fr:
            let planes: [CountryPlane] = (-3...3).map { k in
                CountryPlane(
                    x: 219.4 - Double(abs(k)) * 7.6,
                    y: 10.6 - Double(k) * 2.48,
                    colorIndex: k > 1 ? 0 : (k < -1 ? 2 : 1)
                )
            }
            return [
                .init(late: 0.08, kind: .rise(src: "fr/fields")),
                .init(late: 0.12, kind: .rise(src: "fr/park")),
                .init(late: 0.00, kind: .rise(src: "fr/tower")),
                .init(late: 0.04, kind: .rise(src: "fr/hill")),
                .init(late: 0.10, kind: .rise(src: "fr/houses")),
                .init(late: 0.08, kind: .rise(src: "fr/place")),
                .init(late: 0.00, kind: .lay(src: "fr/road")),
                .init(late: 0.00, kind: .birds(src: "fr/riders", frames: 40, flock: [
                    .init(fromX: -30, fromY: 102.6, toX: 262, toY: 102.6, late: 0, takes: 2.0, size: 54, beat: 1.5, lift: 0),
                ])),
                .init(late: 0.12, kind: .smoke(src: "fr/smoke", frames: 24, from: -238, to: 236, takes: 1.75, planes: planes)),
                .init(late: 0.12, kind: .cross(src: "fr/jets", from: -238, to: 236, takes: 1.75, bob: 0, climb: 0)),
            ]
        case .pt:
            return [
                .init(late: 0.04, kind: .rise(src: "pt/sugarloaf")),
                .init(late: 0.04, kind: .cross(src: "pt/car", from: 0, to: 12, takes: 2.0, bob: 0, climb: 19)),
                .init(late: 0.00, kind: .sea(src: "tr/sea", frames: 24, high: 8.27)),
                .init(late: 0.00, kind: .rise(src: "pt/corcovado")),
                .init(late: 0.00, kind: .rise(src: "pt/christ")),
                .init(late: 0.12, kind: .rise(src: "pt/town")),
                .init(late: 0.17, kind: .rise(src: "pt/palms")),
                .init(late: 0.00, kind: .birds(src: "pt/macaw", frames: 16, flock: [
                    .init(fromX: -16, fromY: 70, toX: 206, toY: 20, late: 0.04, takes: 1.95, size: 25, beat: 2.8, lift: 10),
                    .init(fromX: -26, fromY: 92, toX: 180, toY: 38, late: 0.16, takes: 1.95, size: 20, beat: 3.1, lift: 12),
                    .init(fromX: -18, fromY: 40, toX: 190, toY: 6, late: 0.28, takes: 1.95, size: 16, beat: 3.3, lift: 6),
                ])),
            ]
        case .tr:
            return [
                .init(late: 0.00, kind: .sea(src: "tr/sea", frames: 24, high: 8.27)),
                .init(late: 0.26, kind: .float(src: "tr/balloon2", sway: 1.3)),
                .init(late: 0.22, kind: .float(src: "tr/balloon3", sway: 2.6)),
                .init(late: 0.00, kind: .rise(src: "tr/back")),
                .init(late: 0.04, kind: .rise(src: "tr/mosque")),
                .init(late: 0.18, kind: .float(src: "tr/balloon1", sway: 0.0)),
                .init(late: 0.10, kind: .rise(src: "tr/tower")),
                .init(late: 0.15, kind: .rise(src: "tr/houses")),
                .init(late: 0.00, kind: .cross(src: "tr/ferry", from: -118, to: 6, takes: 2.1, bob: 0.4, climb: 0)),
                .init(late: 0.00, kind: .birds(src: "tr/gull", frames: 16, flock: [
                    .init(fromX: -16, fromY: 74, toX: 214, toY: 14, late: 0.02, takes: 2.0, size: 25, beat: 2.3, lift: 12),
                    .init(fromX: -20, fromY: 100, toX: 176, toY: 44, late: 0.16, takes: 2.0, size: 19, beat: 2.7, lift: 10),
                    .init(fromX: -14, fromY: 50, toX: 196, toY: 2, late: 0.28, takes: 2.0, size: 15, beat: 3.0, lift: 6),
                    .init(fromX: 40, fromY: 128, toX: 250, toY: 52, late: 0.10, takes: 1.9, size: 21, beat: 2.5, lift: 16),
                    .init(fromX: -24, fromY: 30, toX: 150, toY: 12, late: 0.40, takes: 2.0, size: 12, beat: 3.2, lift: 4),
                ])),
            ]
        case .ar:
            return [
                .init(late: 0.50, kind: .fireworks(bursts: [
                    .init(x: 178, y: 33, r: 19, late: 0.00, color: hexColor(216, 150, 26)),
                    .init(x: 224, y: 26, r: 17, late: 0.20, color: hexColor(201, 119, 43)),
                    .init(x: 184, y: 14, r: 12, late: 0.44, color: hexColor(227, 174, 60)),
                    .init(x: 163, y: 50, r: 13, late: 0.62, color: hexColor(201, 119, 43)),
                    .init(x: 217, y: 14, r: 14, late: 0.80, color: hexColor(216, 150, 26)),
                    .init(x: 175, y: 28, r: 16, late: 1.00, color: hexColor(227, 174, 60)),
                ])),
                .init(late: 0.04, kind: .rise(src: "ar/oldtown")),
                .init(late: 0.04, kind: .rise(src: "ar/creek")),
                .init(late: 0.56, kind: .cross(src: "ar/dhow", from: 60, to: 26, takes: 1.95, bob: 0.3, climb: 0)),
                .init(late: 0.60, kind: .cross(src: "ar/abra", from: -52, to: -16, takes: 1.95, bob: 0.25, climb: 0)),
                .init(late: 0.00, kind: .rise(src: "ar/skyline")),
                .init(late: 0.05, kind: .rise(src: "ar/burj")),
                .init(late: 0.05, kind: .lights(src: "ar/lines-lit", isLamps: false)),
                .init(late: 0.05, kind: .lights(src: "ar/lamps-lit", isLamps: true)),
                .init(late: 0.10, kind: .rise(src: "ar/sail")),
                .init(late: 0.15, kind: .rise(src: "ar/front")),
                .init(late: 0.34, kind: .rise(src: "ar/fountain")),
                .init(late: 0.00, kind: .lay(src: "ar/road")),
                .init(late: 0.05, kind: .cross(src: "ar/car", from: -134, to: 72, takes: 1.8, bob: 0.1, climb: 0)),
                .init(late: 0.00, kind: .birds(src: "ar/falcon", frames: 32, flock: [
                    .init(fromX: -18, fromY: 74, toX: 216, toY: 16, late: 0.06, takes: 1.9, size: 28, beat: 1.9, lift: 14),
                    .init(fromX: -24, fromY: 44, toX: 170, toY: 8, late: 0.24, takes: 1.95, size: 17, beat: 2.3, lift: 8),
                ])),
            ]
        case .hi:
            return [
                .init(late: 0.06, kind: .rise(src: "hi/bazaar")),
                .init(late: 0.00, kind: .rise(src: "hi/taj")),
                .init(late: 0.07, kind: .rise(src: "hi/gates")),
                .init(late: 0.13, kind: .rise(src: "hi/garden")),
                .init(late: 0.16, kind: .float(src: "hi/kite0", sway: 0.0)),
                .init(late: 0.22, kind: .float(src: "hi/kite1", sway: 1.7)),
                .init(late: 0.00, kind: .lay(src: "hi/road")),
                .init(late: 0.00, kind: .cross(src: "hi/truck", from: 150, to: -28, takes: 1.95, bob: 0.25, climb: 0)),
                .init(late: 0.00, kind: .cross(src: "hi/tuk3", from: 118, to: -78, takes: 1.95, bob: 0.35, climb: 0)),
                .init(late: 0.00, kind: .cross(src: "hi/tuk4", from: 196, to: 22, takes: 1.95, bob: 0.35, climb: 0)),
                .init(late: 0.00, kind: .cross(src: "hi/tuk1", from: -164, to: 22, takes: 1.95, bob: 0.30, climb: 0)),
                .init(late: 0.00, kind: .cross(src: "hi/tuk0", from: -132, to: 62, takes: 1.95, bob: 0.35, climb: 0)),
                .init(late: 0.00, kind: .cross(src: "hi/tuk2", from: -196, to: -14, takes: 1.95, bob: 0.35, climb: 0)),
                .init(late: 0.00, kind: .birds(src: "hi/parakeet", frames: 16, flock: [
                    .init(fromX: -16, fromY: 62, toX: 206, toY: 18, late: 0.06, takes: 1.85, size: 19, beat: 3.4, lift: 12),
                    .init(fromX: -26, fromY: 78, toX: 186, toY: 32, late: 0.16, takes: 1.85, size: 16, beat: 3.7, lift: 13),
                    .init(fromX: -18, fromY: 38, toX: 192, toY: 6, late: 0.26, takes: 1.85, size: 13, beat: 3.9, lift: 8),
                ])),
                .init(late: 0.10, kind: .petals(src: "hi/marigold", frames: 24, count: 34)),
            ]
        }
    }
}

// MARK: - 2. Pre-Warmed, @2x Downsampled, Lock-Fast Sprite Store (0ms Switch Latency)

private struct DecodedSprite: @unchecked Sendable {
    let image: Image
    let frameImages: [Image]
}

final class CountrySpriteStore: @unchecked Sendable {
    static let shared = CountrySpriteStore()

    private struct PrewarmState {
        var didStartAll = false
        var inFlightKeys = Set<String>()
    }

    private let spritesLock = OSAllocatedUnfairLock(initialState: [String: DecodedSprite]())
    private let stateLock = OSAllocatedUnfairLock(initialState: PrewarmState())

    private static let sRGBColorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()

    private static let countriesRootURL: URL? = {
        if let bundleRes = Bundle.main.resourceURL?.appendingPathComponent("Countries", isDirectory: true),
           FileManager.default.fileExists(atPath: bundleRes.path) {
            return bundleRes
        }
        let cwdRes = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Countries", isDirectory: true)
        if FileManager.default.fileExists(atPath: cwdRes.path) {
            return cwdRes
        }
        let sourceRes = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Resources/Countries", isDirectory: true)
        if FileManager.default.fileExists(atPath: sourceRes.path) {
            return sourceRes
        }
        return nil
    }()

    /// Lock-fast lookup safe from `Canvas(rendersAsynchronously: true)` background render threads.
    fileprivate func sprite(for key: String) -> DecodedSprite? {
        spritesLock.withLock { $0[key] }
    }

    /// Parallel background decode + exact `@2x` Retina downsampling for all 10 countries.
    /// Reduces GPU texture footprint by 12x–49x and brings language switch latency down to 0ms.
    func prewarmAllAsync() {
        let shouldStart = stateLock.withLock { state -> Bool in
            if state.didStartAll { return false }
            state.didStartAll = true
            return true
        }
        guard shouldStart, let root = Self.countriesRootURL else { return }
        let specs = CountryCatalog.allUniqueSpecs

        Task.detached(priority: .userInitiated) {
            await withTaskGroup(of: Void.self) { group in
                let chunkSize = max(1, (specs.count + 5) / 6)
                for start in stride(from: 0, to: specs.count, by: chunkSize) {
                    let end = min(specs.count, start + chunkSize)
                    let slice = Array(specs[start..<end])
                    group.addTask(priority: .userInitiated) {
                        for spec in slice {
                            Self.decodeIfNeeded(spec, root: root)
                        }
                    }
                }
            }
        }
    }

    /// High-priority decode for a single country when triggered before full prewarm completes.
    func preload(_ lang: AppLanguage) {
        guard let root = Self.countriesRootURL else { return }
        let specs = CountryCatalog.specs(for: lang)
        let pending = specs.filter { sprite(for: $0.key) == nil }
        guard !pending.isEmpty else { return }

        Task.detached(priority: .userInitiated) {
            for spec in pending {
                Self.decodeIfNeeded(spec, root: root)
            }
        }
    }

    private static func decodeIfNeeded(_ spec: CountrySpriteSpec, root: URL) {
        let store = CountrySpriteStore.shared
        if store.spritesLock.withLock({ $0[spec.key] != nil }) { return }
        let claimed = store.stateLock.withLock { state -> Bool in
            state.inFlightKeys.insert(spec.key).inserted
        }
        guard claimed else { return }
        defer {
            store.stateLock.withLock { _ = $0.inFlightKeys.remove(spec.key) }
        }

        guard let decoded = decodeSprite(spec, root: root) else { return }
        store.spritesLock.withLock { dict in
            dict[spec.key] = decoded
        }
    }

    private static func decodeSprite(_ spec: CountrySpriteSpec, root: URL) -> DecodedSprite? {
        let fileURL = root.appendingPathComponent("\(spec.key).webp")
        guard let src = CGImageSourceCreateWithURL(fileURL as CFURL, nil) else { return nil }

        switch spec.layout {
        case .stageFull:
            // ImageIO downsamples 1624x868 / 3248x1736 WebP straight to exact 464x248 (@2x)
            // in a single pass, avoiding multi-megabyte intermediate buffers.
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceThumbnailMaxPixelSize: CountryCatalog.stagePixelWidth,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                    ?? CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else {
                return nil
            }
            let baked = downsample(thumb, width: CountryCatalog.stagePixelWidth, height: CountryCatalog.stagePixelHeight) ?? thumb
            return DecodedSprite(image: Image(decorative: baked, scale: 2), frameImages: [])

        case .horizontalStrip(let count, let targetW, let targetH):
            guard let full = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                return nil
            }
            let n = max(1, count)
            let fw = max(1, full.width / n)
            let fh = full.height
            var frames: [Image] = []
            frames.reserveCapacity(n)
            for i in 0..<n {
                guard let sub = full.cropping(to: CGRect(x: i * fw, y: 0, width: fw, height: fh)) else { continue }
                let baked = downsample(sub, width: targetW, height: targetH) ?? sub
                frames.append(Image(decorative: baked, scale: 2))
            }
            guard let first = frames.first else { return nil }
            return DecodedSprite(image: first, frameImages: frames)

        case .verticalStrip(let count, let targetW, let targetH):
            guard let full = CGImageSourceCreateImageAtIndex(src, 0, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                return nil
            }
            let n = max(1, count)
            let fw = full.width
            let fh = max(1, full.height / n)
            var frames: [Image] = []
            frames.reserveCapacity(n)
            for i in 0..<n {
                guard let sub = full.cropping(to: CGRect(x: 0, y: i * fh, width: fw, height: fh)) else { continue }
                let baked = downsample(sub, width: targetW, height: targetH) ?? sub
                frames.append(Image(decorative: baked, scale: 2))
            }
            guard let first = frames.first else { return nil }
            return DecodedSprite(image: first, frameImages: frames)
        }
    }

    private static func downsample(_ image: CGImage, width: Int, height: Int) -> CGImage? {
        guard width > 0, height > 0 else { return nil }
        let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: sRGBColorSpace,
            bitmapInfo: bitmapInfo
        ) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}

// MARK: - 3. 3D Meridian Globe View (360° Smooth Rotation on Language Switch)

struct MeridianGlobeView: View {
    let turn: Int
    var size: CGFloat = 14

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinStart: Date? = nil
    @State private var stopTask: Task<Void, Never>? = nil

    private static let longitudes: [Double] = [25, -25, 155, 205]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: spinStart == nil)) { timeline in
            let deg = currentAngle(at: timeline.date)
            Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: true) { ctx, canvasSize in
                let scale = min(canvasSize.width, canvasSize.height) / 24.0
                ctx.scaleBy(x: scale, y: scale)
                let strokeStyle = StrokeStyle(lineWidth: 2.0, lineCap: .round)

                var outer = Path()
                outer.addEllipse(in: CGRect(x: 3, y: 3, width: 18, height: 18))
                outer.move(to: CGPoint(x: 3, y: 12))
                outer.addLine(to: CGPoint(x: 21, y: 12))
                ctx.stroke(outer, with: .foreground, style: strokeStyle)

                for lon in Self.longitudes {
                    let rad = (lon + deg) * .pi / 180.0
                    let s = sin(rad)
                    let near = cos(rad) > 0
                    let rx = max(0.05, abs(s) * 9.0)
                    var p = Path()
                    p.move(to: CGPoint(x: 12, y: 3))
                    let steps = 16
                    let dir: Double = s >= 0 ? 1.0 : -1.0
                    for step in 1...steps {
                        let theta = -.pi / 2.0 + (.pi * Double(step) / Double(steps))
                        let px = 12.0 + dir * rx * cos(theta)
                        let py = 12.0 + 9.0 * sin(theta)
                        p.addLine(to: CGPoint(x: px, y: py))
                    }
                    var sub = ctx
                    sub.opacity = near ? 1.0 : 0.28
                    sub.stroke(p, with: .foreground, style: strokeStyle)
                }
            }
        }
        .frame(width: size, height: size)
        .onChange(of: turn) { _, _ in
            guard !reduceMotion else { return }
            spinStart = Date()
            stopTask?.cancel()
            stopTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1250))
                guard !Task.isCancelled else { return }
                spinStart = nil
            }
        }
        .onDisappear {
            stopTask?.cancel()
            spinStart = nil
        }
        .accessibilityHidden(true)
    }

    private func currentAngle(at now: Date) -> Double {
        guard let start = spinStart else { return 0 }
        let t = min(1.0, max(0.0, now.timeIntervalSince(start) / 1.2))
        if t >= 1.0 { return 0 }
        if t < 0.3 {
            return 360.0 * (t * t / 0.51)
        } else {
            return 360.0 * (1.0 - pow(1.0 - t, 3) * (1.0 - 0.09 / 0.51) / 0.343)
        }
    }
}

// MARK: - 4. GPU-Only Letter-by-Letter TurningWordText (Zero Offscreen Blur Stalls)

struct TurningWordText: View {
    let text: String
    let lang: AppLanguage
    var lateMs: Double = 0
    var font: Font = .system(size: 13.5, weight: .regular)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    fileprivate struct WordToken: Identifiable {
        let id: Int
        let pieces: [String]
        let isRTL: Bool
        var phase: Phase
        enum Phase { case idle, entering, exiting }
    }

    @State private var tokens: [WordToken] = []
    @State private var nextID: Int = 1
    @State private var cleanupTask: Task<Void, Never>? = nil

    var body: some View {
        ZStack(alignment: .leading) {
            // Invisible sizing anchor keeps layout calm while old & new letters cross-fade
            Text(text)
                .font(font)
                .opacity(0)
                .accessibilityLabel(text)

            ForEach(tokens) { tok in
                HStack(spacing: 0) {
                    ForEach(Array(tok.pieces.enumerated()), id: \.offset) { idx, piece in
                        LetterPieceView(
                            piece: piece,
                            index: idx,
                            lateMs: lateMs,
                            phase: tok.phase,
                            font: font
                        )
                    }
                }
                .environment(\.layoutDirection, tok.isRTL ? .rightToLeft : .leftToRight)
                .accessibilityHidden(true)
            }
        }
        .onAppear {
            if tokens.isEmpty {
                tokens = [WordToken(id: 0, pieces: AppLanguage.segmentWord(text), isRTL: lang.isRTL, phase: .idle)]
            }
        }
        .onDisappear {
            cleanupTask?.cancel()
        }
        .onChange(of: text) { _, newValue in
            transition(to: newValue, targetLang: lang)
        }
    }

    private func transition(to newValue: String, targetLang: AppLanguage) {
        cleanupTask?.cancel()
        if reduceMotion {
            let id = nextID
            nextID += 1
            tokens = [WordToken(id: id, pieces: AppLanguage.segmentWord(newValue), isRTL: targetLang.isRTL, phase: .idle)]
            return
        }

        for i in tokens.indices {
            tokens[i].phase = .exiting
        }
        let incomingID = nextID
        nextID += 1
        let incoming = WordToken(
            id: incomingID,
            pieces: AppLanguage.segmentWord(newValue),
            isRTL: targetLang.isRTL,
            phase: .entering
        )
        tokens.append(incoming)

        let cleanupMs = Int(lateMs + 520.0)
        cleanupTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(cleanupMs))
            guard !Task.isCancelled else { return }
            tokens.removeAll { $0.id != incomingID }
            if let idx = tokens.firstIndex(where: { $0.id == incomingID }) {
                tokens[idx].phase = .idle
            }
        }
    }
}

private struct LetterPieceView: View {
    let piece: String
    let index: Int
    let lateMs: Double
    let phase: TurningWordText.WordToken.Phase
    let font: Font

    @State private var settled: Bool = true
    @State private var gone: Bool = false

    var body: some View {
        Text(piece)
            .font(font)
            .opacity(opacity)
            .scaleEffect(scale)
            .rotationEffect(.degrees(rotation))
            .offset(y: yOffset)
            .onAppear {
                if phase == .entering {
                    settled = false
                    let delay = (lateMs * 0.55 + 32.0 + Double(index) * 10.0) / 1000.0
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.78).delay(delay)) {
                        settled = true
                    }
                }
            }
            .onChange(of: phase) { _, nextPhase in
                if nextPhase == .exiting {
                    let delay = (lateMs * 0.45 + Double(index) * 7.0) / 1000.0
                    withAnimation(.easeIn(duration: 0.16).delay(delay)) {
                        gone = true
                    }
                }
            }
    }

    private var opacity: Double {
        if gone || !settled { return 0 }
        return 1
    }

    private var scale: CGFloat {
        if gone { return 0.88 }
        if !settled { return 0.84 }
        return 1.0
    }

    private var rotation: Double {
        if gone { return -6 }
        if !settled { return 8 }
        return 0
    }

    private var yOffset: CGFloat {
        if gone { return -6.5 }
        if !settled { return 7.5 }
        return 0
    }
}

// MARK: - 5. Zero-Stutter Async 60–120fps Country Diorama Stage (232 × 124pt)

private struct CountryDioramaStageView: View {
    let activeLanguage: AppLanguage
    let turn: Int
    let hoveredLanguage: AppLanguage?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var shownLang: AppLanguage? = nil
    @State private var wantedLang: AppLanguage? = nil
    @State private var playStart: Date? = nil
    @State private var leaveStart: Date? = nil
    @State private var lifecycleTask: Task<Void, Never>? = nil

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: shownLang == nil)) { timeline in
            let currentLang = shownLang
            let currentStart = playStart
            let currentLeave = leaveStart
            let currentWanted = wantedLang

            Canvas(opaque: false, colorMode: .nonLinear, rendersAsynchronously: true) { ctx, size in
                guard let lang = currentLang, let start = currentStart else { return }
                let now = timeline.date
                let since = now.timeIntervalSince(start) - CountryCatalog.waitSeconds
                let leaving: Double
                if let ls = currentLeave {
                    let mult = (currentWanted != nil && currentWanted != lang) ? CountryCatalog.rapidSwitchMultiplier : 1.0
                    leaving = now.timeIntervalSince(ls) * mult
                } else if since > CountryCatalog.staySeconds {
                    leaving = since - CountryCatalog.staySeconds
                } else {
                    leaving = -1
                }

                guard leaving <= CountryCatalog.awaySeconds else { return }
                Self.drawCountry(lang: lang, since: since, leaving: leaving, in: &ctx, size: size)
            }
        }
        .frame(width: CountryCatalog.wide, height: CountryCatalog.tall)
        .clipShape(
            UnevenRoundedRectangle(
                topLeadingRadius: 18,
                bottomLeadingRadius: 0,
                bottomTrailingRadius: 0,
                topTrailingRadius: 18,
                style: .continuous
            )
        )
        .allowsHitTesting(false)
        .onAppear {
            CountrySpriteStore.shared.prewarmAllAsync()
        }
        .onDisappear {
            lifecycleTask?.cancel()
            shownLang = nil
            playStart = nil
            leaveStart = nil
        }
        .onChange(of: hoveredLanguage) { _, next in
            if let next {
                CountrySpriteStore.shared.preload(next)
            }
        }
        .onChange(of: turn) { _, _ in
            guard !reduceMotion else { return }
            triggerCountry(activeLanguage)
        }
    }

    private func triggerCountry(_ code: AppLanguage) {
        wantedLang = code
        CountrySpriteStore.shared.preload(code)

        if shownLang == nil {
            shownLang = code
            playStart = Date()
            leaveStart = nil
            scheduleAdvance(afterSeconds: CountryCatalog.waitSeconds + CountryCatalog.staySeconds + CountryCatalog.awaySeconds + 0.02, finished: code)
        } else if let active = shownLang, active != code {
            if leaveStart == nil {
                leaveStart = Date()
            }
            let elapsedLeave = Date().timeIntervalSince(leaveStart ?? Date())
            let remaining = max(0.01, (CountryCatalog.awaySeconds / CountryCatalog.rapidSwitchMultiplier) - elapsedLeave)
            scheduleAdvance(afterSeconds: remaining + 0.01, finished: active)
        } else {
            playStart = Date()
            leaveStart = nil
            scheduleAdvance(afterSeconds: CountryCatalog.waitSeconds + CountryCatalog.staySeconds + CountryCatalog.awaySeconds + 0.02, finished: code)
        }
    }

    private func scheduleAdvance(afterSeconds delay: Double, finished lang: AppLanguage) {
        lifecycleTask?.cancel()
        let ms = max(10, Int((delay * 1000.0).rounded()))
        lifecycleTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(ms))
            guard !Task.isCancelled else { return }
            advanceAfterExit(finished: lang)
        }
    }

    private func advanceAfterExit(finished: AppLanguage) {
        guard shownLang == finished else { return }
        let next = (wantedLang != finished) ? wantedLang : nil
        shownLang = nil
        playStart = nil
        leaveStart = nil
        if let next {
            shownLang = next
            playStart = Date()
            scheduleAdvance(afterSeconds: CountryCatalog.waitSeconds + CountryCatalog.staySeconds + CountryCatalog.awaySeconds + 0.02, finished: next)
        }
    }

    @inline(__always)
    private static func smooth(_ a: Double, _ b: Double, _ v: Double) -> Double {
        let t = min(1.0, max(0.0, (v - a) / (b - a)))
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    private static func glide(_ t: Double) -> Double {
        guard t > 0 else { return 0 }
        return 1.0 - (1.0 + t * 7.5) * exp(-t * 7.5)
    }

    /// 2-cycle deterministic SplitMix hash replacing thousands of per-frame `sin()` calls.
    @inline(__always)
    private static func fastChance(_ i: Int, _ k: Int) -> Double {
        var z = UInt64(bitPattern: Int64(i)) &* 0x9E3779B97F4A7C15 &+ UInt64(bitPattern: Int64(k)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        z = z ^ (z >> 31)
        return Double(z >> 11) * (1.0 / 9007199254740992.0)
    }

    private static func drawCountry(
        lang: AppLanguage,
        since: Double,
        leaving: Double,
        in ctx: inout GraphicsContext,
        size: CGSize
    ) {
        let parts = CountryCatalog.parts(for: lang)
        let store = CountrySpriteStore.shared
        let fullRect = CGRect(origin: .zero, size: size)

        for part in parts {
            let t = since - part.late
            let out: Double = leaving < 0
                ? 0
                : pow(smooth(0, 0.44, leaving - max(0, 0.16 - part.late) * 0.7), 1.2)

            switch part.kind {
            case .rise(let src):
                guard let sp = store.sprite(for: src) else { continue }
                let op = smooth(0, 0.36, t)
                guard op > 0.002 else { continue }
                let downPts = ((1.0 - glide(t)) * 1.04 + out * 1.04) * size.height
                var sub = ctx
                sub.opacity = op
                sub.translateBy(x: 0, y: downPts)
                sub.draw(ctx.resolve(sp.image), in: fullRect)

            case .spin(let src, let ox, let oy, let speed):
                guard let sp = store.sprite(for: src) else { continue }
                let op = smooth(0, 0.36, t)
                guard op > 0.002 else { continue }
                let downPts = (1.0 - glide(t)) * 128.96 + out * 128.96
                var sub = ctx
                sub.opacity = op
                sub.translateBy(x: ox, y: oy + downPts)
                sub.rotate(by: .degrees(since * speed))
                sub.translateBy(x: -ox, y: -oy)
                sub.draw(ctx.resolve(sp.image), in: fullRect)

            case .lay(let src):
                guard let sp = store.sprite(for: src) else { continue }
                let head = min(1.0, smooth(0, 0.72, t))
                let tail = leaving < 0 ? 0.0 : min(1.0, smooth(0, 0.46, leaving))
                guard head > tail + 0.01 else { continue }
                var sub = ctx
                let clipX = size.width * tail
                let clipW = size.width * max(0, head - tail)
                sub.clip(to: Path(CGRect(x: clipX, y: 0, width: clipW, height: size.height)))
                sub.draw(ctx.resolve(sp.image), in: fullRect)

            case .float(let src, let sway):
                guard let sp = store.sprite(for: src) else { continue }
                let op = smooth(0, 0.50, t) * (1.0 - out)
                guard op > 0.002 else { continue }
                let dy = (1.0 - smooth(0, 1, t)) * 24.0 - since * 1.6 - out * 14.0
                let dx = sin(since * 0.9 + sway * 2.0) * 1.6
                var sub = ctx
                sub.opacity = op
                sub.translateBy(x: dx, y: dy)
                sub.draw(ctx.resolve(sp.image), in: fullRect)

            case .cross(let src, let from, let to, let takes, let bob, let climb):
                guard let sp = store.sprite(for: src) else { continue }
                let op = smooth(0, 0.30, t)
                guard op > 0.002 else { continue }
                let u = max(0, t) / takes
                let dx = from + (to - from) * u
                let dy = sin(since * 5.0) * bob - climb * u + (climb > 0 ? out * 130.0 + (1.0 - glide(t)) * 130.0 : 0)
                var sub = ctx
                sub.opacity = op
                if climb == 0 && out > 0 {
                    sub.clip(to: Path(CGRect(x: -260, y: 0, width: 760, height: size.height * max(0, 1.0 - out))))
                }
                sub.translateBy(x: dx, y: dy)
                sub.draw(ctx.resolve(sp.image), in: fullRect)

            case .birds(let src, let framesCount, let flock):
                guard let sp = store.sprite(for: src), !sp.frameImages.isEmpty else { continue }
                let frameTotal = sp.frameImages.count
                var resolved = Array<GraphicsContext.ResolvedImage?>(repeating: nil, count: frameTotal)
                let baseOp = max(0, 1.0 - out)
                guard baseOp > 0.01 else { continue }
                for bird in flock {
                    let u = (since - bird.late) / bird.takes
                    guard u > 0, u < 1 else { continue }
                    let frac = (u * bird.takes * bird.beat + bird.late * 7.0).truncatingRemainder(dividingBy: 1.0)
                    let fIdx = min(frameTotal - 1, max(0, Int(floor(frac * Double(framesCount)))))
                    let img: GraphicsContext.ResolvedImage
                    if let cached = resolved[fIdx] {
                        img = cached
                    } else {
                        let r = ctx.resolve(sp.frameImages[fIdx])
                        resolved[fIdx] = r
                        img = r
                    }
                    let bx = bird.fromX + (bird.toX - bird.fromX) * u
                    let by = bird.fromY + (bird.toY - bird.fromY) * u - sin(u * .pi) * bird.lift - out * 20.0
                    var sub = ctx
                    sub.opacity = baseOp
                    let rect = CGRect(x: bx - bird.size / 2.0, y: by - bird.size / 2.0, width: bird.size, height: bird.size)
                    sub.draw(img, in: rect)
                }

            case .petals(let src, let framesCount, let count):
                guard t > 0, let sp = store.sprite(for: src), !sp.frameImages.isEmpty else { continue }
                let outFade = max(0, 1.0 - out)
                guard outFade > 0.01 else { continue }
                let frameTotal = sp.frameImages.count
                var resolved = Array<GraphicsContext.ResolvedImage?>(repeating: nil, count: frameTotal)
                for n in 0..<count {
                    let near = fastChance(n, 1)
                    let begin = fastChance(n, 2) * 1.1 - 0.35
                    let own = t - max(0, begin)
                    guard own > 0 else { continue }
                    let fall = 30.0 + near * 42.0
                    let drift = 20.0 + near * 30.0
                    let px = fastChance(n, 3) * (size.width + 60.0) - drift * own + sin(own * (2.6 + fastChance(n, 4) * 2.0) + Double(n)) * (2.0 + near * 3.0)
                    guard px > -12, px < size.width + 12 else { continue }
                    let py = -8.0 + max(0, -begin) * 210.0 * fastChance(n, 5) + fall * own * (1.0 + own * 0.12) + cos(own * 3.4 + Double(n)) * 1.6
                    guard py < size.height + 12 else { continue }
                    let pSize = 3.2 + near * near * 5.2
                    let frac = (own * (0.7 + fastChance(n, 6) * 0.9) + fastChance(n, 7)).truncatingRemainder(dividingBy: 1.0)
                    let fIdx = min(frameTotal - 1, max(0, Int(floor(frac * Double(framesCount)))))
                    let img: GraphicsContext.ResolvedImage
                    if let cached = resolved[fIdx] {
                        img = cached
                    } else {
                        let r = ctx.resolve(sp.frameImages[fIdx])
                        resolved[fIdx] = r
                        img = r
                    }
                    var sub = ctx
                    sub.opacity = smooth(0, 0.36, own) * outFade
                    sub.translateBy(x: px, y: py)
                    sub.rotate(by: .radians(fastChance(n, 8) * 6.28 + own * (fastChance(n, 9) - 0.5) * 3.0))
                    let rect = CGRect(x: -pSize / 2.0, y: -pSize / 2.0, width: pSize, height: pSize)
                    sub.draw(img, in: rect)
                }

            case .sea(let src, let framesCount, let high):
                guard let sp = store.sprite(for: src), !sp.frameImages.isEmpty else { continue }
                let head = min(1.0, smooth(0, 0.72, t))
                let tail = leaving < 0 ? 0.0 : min(1.0, smooth(0, 0.46, leaving))
                guard head > tail + 0.01 else { continue }
                let f = (max(0, since) * 9.0).truncatingRemainder(dividingBy: Double(framesCount))
                let a = min(sp.frameImages.count - 1, max(0, Int(floor(f))))
                let b = (a + 1) % sp.frameImages.count
                let seaRect = CGRect(x: 0, y: size.height - high, width: size.width, height: high)
                var sub = ctx
                sub.clip(to: Path(CGRect(x: size.width * tail, y: seaRect.minY, width: size.width * max(0, head - tail), height: high)))
                sub.draw(ctx.resolve(sp.frameImages[a]), in: seaRect)
                sub.opacity = f - floor(f)
                sub.draw(ctx.resolve(sp.frameImages[b]), in: seaRect)

            case .lights(let src, let isLamps):
                guard let sp = store.sprite(for: src) else { continue }
                let showT = t - 0.3
                guard showT > 0 else { continue }
                let downPts = ((1.0 - glide(t)) * 1.04 + out * 1.04) * size.height
                let pulse = isLamps
                    ? (0.55 + 0.45 * sin(showT * 5.2))
                    : min(1.0, smooth(0, 0.6, showT))
                let op = pulse * max(0, 1.0 - out)
                guard op > 0.002 else { continue }
                var sub = ctx
                sub.opacity = op
                sub.translateBy(x: 0, y: downPts)
                sub.draw(ctx.resolve(sp.image), in: fullRect)

            case .smoke(let src, _, let from, let to, let takes, let planes):
                guard t > 0, let sp = store.sprite(for: src), !sp.frameImages.isEmpty else { continue }
                let outFade = max(0, 1.0 - out)
                guard outFade > 0.01 else { continue }
                let frameTotal = sp.frameImages.count
                var resolved = Array<GraphicsContext.ResolvedImage?>(repeating: nil, count: frameTotal)
                let speed = (to - from) / takes
                let invSpeed = 1.0 / speed
                let each = max(1, frameTotal / 3)

                for (n, plane) in planes.enumerated() {
                    let planeOrigin = plane.x + from
                    for j in stride(from: 0, to: 96, by: 2) {
                        let atX = -10.0 + (Double(j) + fastChance(j, n + 40) * 0.7) * 2.1
                        let age = t - (atX - planeOrigin) * invSpeed
                        guard age > 0, age < 1.9 else { continue }
                        let alpha = smooth(0, 0.03, age) * (0.92 - 0.70 * smooth(0.1, 1.6, age)) * outFade
                        guard alpha > 0.015 else { continue }
                        let px = atX + 5.5 * (1.0 - exp(-age * 7.0)) + age * 2.5
                        guard px > -12, px < size.width + 12 else { continue }
                        let own = fastChance(j, n + 50)
                        let swell = 1.0 - exp(-age * 1.9)
                        let pSize = 1.4 + swell * (4.6 + own * 3.4)
                        let stir = pow(min(1.0, age * 1.15), 1.4)
                        let wave = sin(atX * 0.085 + Double(n) * 1.7 + t * 0.8) * 1.5 + (fastChance(j, n + 60) - 0.5) * 2.0
                        let py = plane.y + wave * stir - age * age * 0.5 - out * 5.0
                        let fIdx = min(frameTotal - 1, plane.colorIndex * each + Int(floor(fastChance(j, n + 90) * Double(each))))
                        let img: GraphicsContext.ResolvedImage
                        if let cached = resolved[fIdx] {
                            img = cached
                        } else {
                            let r = ctx.resolve(sp.frameImages[fIdx])
                            resolved[fIdx] = r
                            img = r
                        }
                        var sub = ctx
                        sub.opacity = alpha
                        let rect = CGRect(x: px - pSize / 2.0, y: py - pSize / 2.0, width: pSize, height: pSize)
                        sub.draw(img, in: rect)
                    }
                }

            case .fireworks(let bursts):
                for (n, burst) in bursts.enumerated() {
                    drawFireworkBurst(burst, t: t - burst.late, seed: n, out: out, in: &ctx)
                }
            }
        }
    }

    private static func drawFireworkBurst(
        _ b: CountryBurst,
        t: Double,
        seed: Int,
        out: Double,
        in ctx: inout GraphicsContext
    ) {
        let upDur = 0.20
        let lifeDur = 1.05
        guard t > 0, t < upDur + lifeDur else { return }
        let baseFade = max(0, 1.0 - out)
        guard baseFade > 0.01 else { return }

        if t < upDur {
            let u = t / upDur
            let atY = b.y + 34.0 * pow(1.0 - u, 2)
            var p = Path()
            p.move(to: CGPoint(x: b.x, y: atY))
            p.addLine(to: CGPoint(x: b.x, y: atY + 9.0 * (1.2 - u)))
            var sub = ctx
            sub.opacity = u * baseFade
            sub.stroke(p, with: .color(b.color), style: StrokeStyle(lineWidth: 0.75, lineCap: .round))
            return
        }

        let u = (t - upDur) / lifeDur
        let reach1 = 1.0 - exp(-4.6 * max(0, u))
        let reach0 = 1.0 - exp(-4.6 * max(0, u - 0.06))
        let drop1 = b.r * 0.42 * u * u
        let uPrev = max(0, u - 0.06)
        let drop0 = b.r * 0.42 * uPrev * uPrev

        for i in 0..<56 {
            let up = 1.0 - 2.0 * (Double(i) + 0.5) / 56.0
            let round = sqrt(max(0, 1.0 - up * up))
            let a = Double(i) * 2.39996 + Double(seed)
            let own = 0.84 + fastChance(i, seed + 3) * 0.2
            let dx = cos(a) * round * b.r * own
            let dy = up * b.r * own
            let life = u / (0.72 + fastChance(i, seed + 5) * 0.28)
            guard life < 1.0 else { continue }
            let near = 0.5 + (sin(a) * round + 1.0) * 0.25
            let fade = (1.0 - smooth(0.5, 1.0, life)) * near * baseFade
            guard fade > 0.02 else { continue }

            var ray = Path()
            ray.move(to: CGPoint(x: b.x + dx * reach1, y: b.y + dy * reach1 + drop1))
            ray.addLine(to: CGPoint(x: b.x + dx * reach0, y: b.y + dy * reach0 + drop0))
            var sub = ctx
            sub.opacity = fade
            sub.stroke(ray, with: .color(b.color), style: StrokeStyle(lineWidth: 0.65 * near, lineCap: .round))
        }
    }
}

// MARK: - 6. Full Multi-Option CountryMenu Card (Footer Bar Entry)

struct NousCountryMenuCard: View {
    @ObservedObject var langStore = AppLanguageStore.shared
    @ObservedObject var spendStore = TokenSpendStore.shared
    @AppStorage(SettingsLayoutPreference.topNavigationKey) private var useTopNavigation = SettingsLayoutPreference.defaultTopNavigation

    var onOpenSpend: (() -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    @Environment(\.colorScheme) private var systemScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var reelOpen: Bool = false
    @State private var hoveredLang: AppLanguage? = nil
    @State private var cardScale: CGFloat = 1.0
    @State private var rowBounce: Bool = false

    private let langs = AppLanguage.allCases
    private let rowHeight: CGFloat = 32
    private let visibleRows: Int = 7
    private let reelPad: CGFloat = 4

    private var isDark: Bool { systemScheme == .dark }

    private var paperFill: Color {
        isDark ? Color(white: 0.115) : Color.white
    }

    private var tintFill: Color {
        isDark ? Color.white.opacity(0.08) : Color.black.opacity(0.055)
    }

    private var pillClosedFill: Color {
        isDark ? Color(white: 0.185) : Color(red: 0.949, green: 0.945, blue: 0.929)
    }

    private var reelOpenHeight: CGFloat {
        CGFloat(min(langs.count, visibleRows)) * rowHeight + reelPad * 2
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                // Upper 3 rows (5 + 3*38 + 5 = 124pt horizon matching CountryDioramaStageView)
                menuActionRow(
                    icon: "sparkles",
                    title: L10n.tr("Token 花费", lang: langStore.language),
                    lateMs: 70
                ) {
                    reelOpen = false
                    onOpenSpend?()
                    onDismiss?()
                }

                menuActionRow(
                    icon: "text.bubble",
                    title: L10n.tr("更新日志", lang: langStore.language),
                    lateMs: 55
                ) {
                    reelOpen = false
                    NSWorkspace.shared.open(GeneralUpdatesSection.historyURL)
                    onDismiss?()
                }

                menuActionRow(
                    icon: "chevron.left.forwardslash.chevron.right",
                    title: "GitHub",
                    lateMs: 42
                ) {
                    reelOpen = false
                    if let url = URL(string: "https://github.com/HazelKahlil/AgentGauge") {
                        NSWorkspace.shared.open(url)
                    }
                    onDismiss?()
                }

                Rectangle()
                    .fill(tintFill)
                    .frame(height: 1)
                    .padding(.vertical, 5)
                    .padding(.horizontal, 6)

                // Lower 3 settings rows
                menuSettingRow(
                    title: L10n.tr("设置导航", lang: langStore.language),
                    lateMs: 30
                ) {
                    miniSegmentedControl(
                        isRightSelected: !useTopNavigation,
                        leftSymbol: "menubar.rectangle",
                        rightSymbol: "sidebar.left",
                        onLeft: { useTopNavigation = true },
                        onRight: { useTopNavigation = false }
                    )
                }

                menuSettingRow(
                    title: L10n.tr("币种", lang: langStore.language),
                    lateMs: 18
                ) {
                    miniCurrencyControl(
                        isCNY: spendStore.currency == .cny,
                        onSelect: { cny in
                            if (spendStore.currency == .cny) != cny {
                                spendStore.toggleCurrency()
                            }
                        }
                    )
                }

                // Bottom Language Row (pill anchors over its trailing side)
                HStack {
                    TurningWordText(
                        text: L10n.tr("语言", lang: langStore.language),
                        lang: langStore.language,
                        lateMs: 8,
                        font: .system(size: 13.5, weight: .regular)
                    )
                    .foregroundStyle(.secondary)
                    Spacer()
                }
                .frame(height: 38)
                .padding(.leading, 10)
                .padding(.trailing, 4)
                .offset(y: rowBounce ? -2.0 : 0)
            }
            .padding(5)
            .background(alignment: .top) {
                CountryDioramaStageView(
                    activeLanguage: langStore.language,
                    turn: langStore.turnCount,
                    hoveredLanguage: reelOpen ? hoveredLang : nil
                )
                .padding(.top, 0.5)
            }
            .background(paperFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.11), lineWidth: 0.6)
            )
            .contentShape(Rectangle())
            .onTapGesture {
                if reelOpen {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        reelOpen = false
                    }
                }
            }

            // Self-expanding LangReel pill anchored at bottom-right
            langReelOverlay
                .padding(.trailing, 9)
                .padding(.bottom, 10)
        }
        .frame(width: CountryCatalog.wide)
        .scaleEffect(cardScale)
        .focusEffectDisabled()
        .onAppear {
            CountrySpriteStore.shared.prewarmAllAsync()
        }
        .onChange(of: langStore.turnCount) { _, _ in
            guard !reduceMotion else { return }
            playCardPulse()
        }
    }

    @ViewBuilder
    private var langReelOverlay: some View {
        if reelOpen {
            ScrollViewReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 0) {
                        ForEach(langs) { code in
                            let selected = (code == langStore.language)
                            let hovered = (hoveredLang == code)
                            Button {
                                withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                                    reelOpen = false
                                }
                                hoveredLang = nil
                                if code != langStore.language {
                                    langStore.setLanguage(code, persist: true, animatedTurn: true)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Text(code.nativeName)
                                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if selected {
                                        Image(systemName: "checkmark")
                                            .font(.system(size: 11, weight: .bold))
                                            .foregroundStyle(.primary)
                                            .transition(.scale.combined(with: .opacity))
                                    }
                                }
                                .padding(.horizontal, 8)
                                .frame(width: 140, height: rowHeight)
                                .background(
                                    RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                                        .fill((hovered || (hoveredLang == nil && selected)) ? tintFill : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .focusEffectDisabled()
                            .id(code)
                            .onHover { inside in
                                if inside {
                                    hoveredLang = code
                                } else if hoveredLang == code {
                                    hoveredLang = nil
                                }
                            }
                        }
                    }
                    .padding(reelPad)
                }
                .onAppear {
                    proxy.scrollTo(langStore.language, anchor: .center)
                }
            }
            .frame(width: 148, height: reelOpenHeight)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(isDark ? Color(white: 0.145) : Color.white)
                    .shadow(color: Color.black.opacity(isDark ? 0.55 : 0.18), radius: 14, y: 6)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.12), lineWidth: 0.6)
            )
            .focusEffectDisabled()
            .transition(.opacity)
        } else {
            Button {
                CountrySpriteStore.shared.prewarmAllAsync()
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    reelOpen = true
                }
            } label: {
                HStack(spacing: 6) {
                    Text(langStore.language.nativeName)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    MeridianGlobeView(turn: langStore.turnCount, size: 13.5)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 9.5)
                .frame(height: 28)
                .background(pillClosedFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focusEffectDisabled()
        }
    }

    private func menuActionRow(
        icon: String,
        title: String,
        lateMs: Double,
        action: @escaping () -> Void
    ) -> some View {
        MenuHoverRowButton(tintFill: tintFill, action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 18)
                    .symbolEffect(.bounce, value: langStore.turnCount)
                TurningWordText(
                    text: title,
                    lang: langStore.language,
                    lateMs: lateMs,
                    font: .system(size: 13.5, weight: .regular)
                )
                .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 38)
            .offset(y: rowBounce ? -2.0 : 0)
        }
    }

    private func menuSettingRow<Control: View>(
        title: String,
        lateMs: Double,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack {
            TurningWordText(
                text: title,
                lang: langStore.language,
                lateMs: lateMs,
                font: .system(size: 13.5, weight: .regular)
            )
            .foregroundStyle(.secondary)
            Spacer(minLength: 6)
            control()
        }
        .padding(.leading, 10)
        .padding(.trailing, 4)
        .frame(height: 38)
        .offset(y: rowBounce ? -2.0 : 0)
    }

    private func miniSegmentedControl(
        isRightSelected: Bool,
        leftSymbol: String,
        rightSymbol: String,
        onLeft: @escaping () -> Void,
        onRight: @escaping () -> Void
    ) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .fill(tintFill)
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.16) : Color.white)
                .shadow(color: Color.black.opacity(isDark ? 0 : 0.08), radius: 1.5, y: 0.5)
                .frame(width: 35, height: 26)
                .offset(x: isRightSelected ? 36 : 1)
                .animation(.spring(response: 0.26, dampingFraction: 0.84), value: isRightSelected)

            HStack(spacing: 0) {
                Button(action: onLeft) {
                    Image(systemName: leftSymbol)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(!isRightSelected ? .primary : .secondary)
                        .frame(width: 36, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Button(action: onRight) {
                    Image(systemName: rightSymbol)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(isRightSelected ? .primary : .secondary)
                        .frame(width: 36, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .frame(width: 72, height: 28)
    }

    private func miniCurrencyControl(
        isCNY: Bool,
        onSelect: @escaping (Bool) -> Void
    ) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .fill(tintFill)
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(isDark ? Color.white.opacity(0.16) : Color.white)
                .shadow(color: Color.black.opacity(isDark ? 0 : 0.08), radius: 1.5, y: 0.5)
                .frame(width: 35, height: 26)
                .offset(x: isCNY ? 36 : 1)
                .animation(.spring(response: 0.26, dampingFraction: 0.84), value: isCNY)

            HStack(spacing: 0) {
                Button { onSelect(false) } label: {
                    Text("$")
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(!isCNY ? .primary : .secondary)
                        .frame(width: 36, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()

                Button { onSelect(true) } label: {
                    Text("¥")
                        .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(isCNY ? .primary : .secondary)
                        .frame(width: 36, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
            }
        }
        .frame(width: 72, height: 28)
    }

    private func playCardPulse() {
        withAnimation(.easeOut(duration: 0.13)) {
            cardScale = 0.985
            rowBounce = true
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.72)) {
                cardScale = 1.0
                rowBounce = false
            }
        }
    }
}

private struct MenuHoverRowButton<Content: View>: View {
    let tintFill: Color
    let action: () -> Void
    @ViewBuilder let content: () -> Content
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            content()
                .background(
                    RoundedRectangle(cornerRadius: 12.5, style: .continuous)
                        .fill(hovered ? tintFill : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusEffectDisabled()
        .onHover { hovered = $0 }
    }
}

// MARK: - 7. Pure Language-Only Picker Popover (Settings -> General -> Language)

struct NousLanguageOnlyPickerPopover: View {
    @ObservedObject var langStore = AppLanguageStore.shared
    var onDismiss: () -> Void

    @Environment(\.colorScheme) private var systemScheme
    @State private var hoveredLang: AppLanguage? = nil

    private var isDark: Bool { systemScheme == .dark }

    private var paperFill: Color {
        isDark ? Color(white: 0.13) : Color.white
    }

    private var tintFill: Color {
        isDark ? Color.white.opacity(0.09) : Color.black.opacity(0.055)
    }

    var body: some View {
        VStack(spacing: 1) {
            ForEach(AppLanguage.allCases) { code in
                let selected = (code == langStore.language)
                let hovered = (hoveredLang == code)
                Button {
                    if code != langStore.language {
                        langStore.setLanguage(code, persist: true, animatedTurn: true)
                    }
                    onDismiss()
                } label: {
                    HStack(spacing: 8) {
                        Text(code.nativeName)
                            .font(.system(size: 13, weight: selected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 31)
                    .background(
                        RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                            .fill((hovered || (hoveredLang == nil && selected)) ? tintFill : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .focusEffectDisabled()
                .onHover { inside in
                    if inside {
                        hoveredLang = code
                    } else if hoveredLang == code {
                        hoveredLang = nil
                    }
                }
            }
        }
        .padding(5)
        .frame(width: 176)
        .background(paperFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.11), lineWidth: 0.6)
        )
        .focusEffectDisabled()
    }
}

// MARK: - 8. Harmonious Entry Points (Footer Full Menu + General Pure Language Picker)

struct CountryLanguageFooterButton: View {
    @ObservedObject var langStore = AppLanguageStore.shared
    var onOpenSpend: (() -> Void)? = nil
    @State private var showPopover = false

    var body: some View {
        Button {
            CountrySpriteStore.shared.prewarmAllAsync()
            showPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                MeridianGlobeView(turn: langStore.turnCount, size: 13)
                    .foregroundStyle(.secondary)
                TurningWordText(
                    text: langStore.language.nativeName,
                    lang: langStore.language,
                    lateMs: 25,
                    font: .system(size: 12, weight: .medium)
                )
                .foregroundStyle(.primary.opacity(0.86))
            }
        }
        .buttonStyle(SettingsSubtlePillButtonStyle())
        .focusEffectDisabled()
        .accessibilityLabel(L10n.tr("语言", lang: langStore.language))
        .popover(isPresented: $showPopover, arrowEdge: .top) {
            NousCountryMenuCard(
                onOpenSpend: onOpenSpend,
                onDismiss: { showPopover = false }
            )
            .padding(6)
            .focusEffectDisabled()
        }
    }
}

struct CountryLanguageGeneralRow: View {
    @ObservedObject var langStore = AppLanguageStore.shared
    @State private var showPopover = false

    var body: some View {
        SettingsJumpRule(
            "语言",
            hint: "界面显示语言"
        ) {
            HStack(spacing: 6.5) {
                TurningWordText(
                    text: langStore.language.nativeName,
                    lang: langStore.language,
                    lateMs: 20,
                    font: .system(size: 12.5, weight: .medium)
                )
                .foregroundStyle(.primary)
                MeridianGlobeView(turn: langStore.turnCount, size: 13.5)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 10)
            .frame(height: 27)
            .background(Color.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .popover(isPresented: $showPopover, arrowEdge: .bottom) {
                NousLanguageOnlyPickerPopover(onDismiss: { showPopover = false })
                    .padding(6)
                    .focusEffectDisabled()
            }
        } action: {
            showPopover.toggle()
        }
    }
}
