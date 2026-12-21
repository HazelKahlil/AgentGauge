import AgentGaugeCore
import AppKit
import SwiftUI

/// Measure the opaque artwork, ignoring each vendor's transparent margin and faint drop shadow.
/// The original artwork (including that shadow) is still rendered intact.
struct SidebarBrandMetrics {
    let side: CGFloat
    let offset: CGSize
    static let standard = Self(side: 22, offset: .zero)

    static func measure(_ image: CGImage) -> Self {
        let n = 64
        guard let context = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8,
                                      bytesPerRow: n * 4, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return .standard }
        context.draw(image, in: CGRect(x: 0, y: 0, width: n, height: n))
        var left = n, top = n, right = 0, bottom = 0
        for y in 0..<n {
            for x in 0..<n where bytes[(y * n + x) * 4 + 3] >= 128 {
                left = min(left, x)
                top = min(top, y)
                right = max(right, x + 1)
                bottom = max(bottom, y + 1)
            }
        }
        let span = max(right - left, bottom - top)
        guard span > 0 else { return .standard }
        // Keep the visible tile at 18pt. Bound outliers and snap the result to Retina pixels.
        let side = min(24, (18 * CGFloat(n) / CGFloat(span)).rounded(.toNearestOrEven))
        func adjust(_ start: Int, _ end: Int) -> CGFloat {
            min(1, max(-1, (CGFloat(n - start - end) * side / CGFloat(n)).rounded() / 2))
        }
        return Self(side: side, offset: CGSize(width: adjust(left, right), height: adjust(top, bottom)))
    }
}

@MainActor
enum SidebarBrandCache {
    private final class Entry {
        let value: SidebarBrandMetrics
        init(_ value: SidebarBrandMetrics) { self.value = value }
    }
    private static let metrics = NSMapTable<NSImage, Entry>.weakToStrongObjects()

    static func geometry(_ image: NSImage) -> SidebarBrandMetrics {
        if let hit = metrics.object(forKey: image) { return hit.value }
        var rect = CGRect(x: 0, y: 0, width: 64, height: 64)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return .standard }
        let result = SidebarBrandMetrics.measure(cg)
        metrics.setObject(Entry(result), forKey: image)
        return result
    }
}

/// Each app's choice affects only its sidebar row, never the Dock tile or the provider.
struct SidebarIconSourceMenu: ViewModifier {
    let id: AgentID
    @AppStorage private var bundled: Bool

    static func key(_ id: AgentID) -> String { "AgentGauge.sidebarBundledIcon.v1." + id.rawValue }

    init(id: AgentID) {
        self.id = id
        _bundled = AppStorage(wrappedValue: false, Self.key(id))
    }

    @ViewBuilder func body(content: Content) -> some View {
        if AppIconCache.hasSidebarAlternative(for: id) {
            content.contextMenu {
                Picker("侧栏图标", selection: $bundled) {
                    Text("跟随本机应用").tag(false)
                    Text("使用内置图标").tag(true)
                }
                .pickerStyle(.inline)
            }
            .help("右键更换侧栏图标")
        } else {
            content
        }
    }
}

struct SidebarBrandIcon: View {
    let id: AgentID
    @ObservedObject private var codexIcons = CodexDockIcons.shared
    @AppStorage private var bundled: Bool

    init(id: AgentID) {
        self.id = id
        _bundled = AppStorage(wrappedValue: false, SidebarIconSourceMenu.key(id))
    }

    var body: some View {
        let override = bundled && AppIconCache.hasSidebarAlternative(for: id)
        if let image = override ? AppIconCache.bundledIcon(for: id) : AppIconCache.icon(for: id) {
            let metrics = SidebarBrandCache.geometry(image)
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: metrics.side, height: metrics.side)
                .offset(metrics.offset)
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
        } else {
            SettingsIcon(id: id, size: 22)
        }
    }
}
