import SwiftUI

/// One gesture followed by a smaller, delayed response. Both settle at the SVG's rest pose.
struct SidebarPose {
    var lead = 0.0
    var follow = 0.0

    private static let pegs = [
        SidebarArtwork.Lyre.left, SidebarArtwork.Lyre.string, SidebarArtwork.Lyre.right
    ].map { $0.intersection(Path(CGRect(x: 0, y: 0, width: 24, height: 7))) }

    // A fixed 24-unit canvas keeps labels and hit regions stationary as the ink moves.
    func layers(for page: SettingsPage) -> [Path] {
        switch page {
        case .overview:
            typealias Temple = SidebarArtwork.Temple
            func lift(_ path: Path, by height: Double) -> Path {
                path.applying(.init(translationX: 0, y: 18.4)
                    .scaledBy(x: 1, y: 1 + height / 9)
                    .translatedBy(x: 0, y: -18.4))
            }
            return [
                Temple.pediment.offsetBy(dx: 0, dy: -1.45 * lead),
                lift(Temple.left, by: lead), lift(Temple.column, by: 1.18 * follow),
                lift(Temple.right, by: lead), Temple.steps
            ]
        case .general:
            typealias Lyre = SidebarArtwork.Lyre
            // Bend just the sounding length of the string, keeping both ends anchored.
            func pluck(_ peg: Path, by displacement: Double) -> Path {
                let x = peg.boundingRect.midX
                var wire = Path()
                wire.move(to: CGPoint(x: x, y: 7))
                wire.addQuadCurve(to: CGPoint(x: x, y: 18),
                                  control: CGPoint(x: x + displacement * 2, y: 12.5))
                var path = peg
                path.addPath(wire.strokedPath(.init(lineWidth: 1.32)))
                return path
            }
            return [Lyre.frame, Lyre.bridge,
                    pluck(Self.pegs[0], by: -0.95 * lead), pluck(Self.pegs[1], by: 0.84 * follow),
                    pluck(Self.pegs[2], by: 0.95 * lead)]
        case .appearance:
            let tilt = rotation(-7.25 * lead, x: 12, y: 16)
            return [SidebarArtwork.Amphora.handles.applying(tilt),
                    SidebarArtwork.Amphora.vessel.applying(tilt)]
        case .alerts:
            let swing = rotation(10 * lead, x: 12, y: 3)
            return [SidebarArtwork.Bell.bell.applying(swing),
                    SidebarArtwork.Bell.clapper.applying(rotation(7 * follow + 3 * lead, x: 12, y: 3))]
        case .spend:
            let flip = rotation(38 * lead, x: 9.23, y: 10.45)
            return [SidebarArtwork.Drachma.edge.offsetBy(dx: 0.8 * follow, dy: 0.25 * follow),
                    SidebarArtwork.Drachma.coin.applying(flip).offsetBy(dx: -0.84 * lead, dy: -1.9 * lead)]
        case .agent:
            return []
        }
    }

    private func rotation(_ degrees: Double, x: Double, y: Double) -> CGAffineTransform {
        CGAffineTransform(translationX: x, y: y).rotated(by: degrees * .pi / 180).translatedBy(x: -x, y: -y)
    }
}

struct SidebarLyreIcon: View {
    let page: SettingsPage
    let selected: Bool
    let hovered: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var windowState
    @State private var pulse = 0

    var body: some View {
        let enabled = !reduceMotion && windowState != .inactive
        let active = hovered && enabled
        Color.clear
            .frame(width: 22, height: 20)
            .keyframeAnimator(initialValue: SidebarPose(), trigger: pulse) { base, pose in
                base.overlay {
                    Canvas { context, size in
                        let scale = min(size.width, size.height) / 24
                        context.translateBy(x: (size.width - 24 * scale) / 2, y: 0)
                        context.scaleBy(x: scale, y: scale)
                        for path in (enabled ? pose : SidebarPose()).layers(for: page) {
                            context.fill(path, with: .foreground, style: FillStyle(eoFill: true))
                        }
                    }
                }
            } keyframes: { _ in
                KeyframeTrack(\.lead) {
                    CubicKeyframe(1.0, duration: 0.15)
                    CubicKeyframe(-0.24, duration: 0.15)
                    CubicKeyframe(0.0, duration: 0.14)
                }
                KeyframeTrack(\.follow) {
                    CubicKeyframe(0.0, duration: 0.055)
                    CubicKeyframe(1.0, duration: 0.15)
                    CubicKeyframe(-0.18, duration: 0.14)
                    CubicKeyframe(0.0, duration: 0.14)
                }
            }
            .foregroundStyle(selected || hovered ? Color.accentColor : Color.primary)
            .opacity(selected || hovered ? 1 : 0.58)
            .animation(GaugeMotion.hover(reduceMotion), value: hovered)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
            .task(id: active) {
                guard active else { return }
                // Only a deliberate hover animates the paths. A selection already
                // changes the tint and must not restart the gesture during a page swap.
                do { try await Task.sleep(for: .milliseconds(48)) } catch { return }
                pulse += 1
            }
    }
}
