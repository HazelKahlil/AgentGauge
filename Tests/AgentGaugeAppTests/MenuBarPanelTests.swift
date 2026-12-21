import AppKit
import AgentGaugeCore
import XCTest
@testable import AgentGaugeApp

final class MenuBarPanelTests: XCTestCase {
    func testPanelHugsButtonAndStaysOnItsDisplay() {
        let display = CGRect(x: -1920, y: 100, width: 1920, height: 1050)
        for x in [-1918.0, -985.25, -32] {
            let button = CGRect(x: x, y: 1150, width: 30, height: 24)
            let layout = MenuBarPanelPlacement(button: button, visibleFrame: display, scale: 2)
            XCTAssertTrue(display.contains(layout.frame))
            XCTAssertEqual(layout.frame.maxY, button.minY - 4)
            if x == -985.25 {
                XCTAssertEqual(layout.frame.midX, button.midX, accuracy: 0.25)
            } else {
                XCTAssertTrue((layout.frame.minX...layout.frame.maxX).contains(button.midX))
            }
            XCTAssertEqual(layout.frame.minX * 2, (layout.frame.minX * 2).rounded())
        }
    }

    @MainActor
    func testCardScaleKeepsAnchorAndButtonHitCoordinatesInSync() {
        let full = CGRect(origin: .zero, size: MenuBarPanelPlacement.size)
        let viewport = NSView(frame: full)
        let wrapper = NSView(frame: full)
        wrapper.autoresizesSubviews = false
        let contents = NSView(frame: full)
        viewport.addSubview(wrapper)
        wrapper.addSubview(contents)
        for x in [15.0, 525, 975] {
            let button = CGRect(x: x, y: 880, width: 24, height: 24)
            let layout = MenuBarPanelPlacement(button: button, visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 880), scale: 2)
            XCTAssertEqual(layout.frame.minX + layout.anchor.x, button.midX)
            for p in stride(from: 0.0, through: 1, by: 0.05) {
                let frame = MenuBarPanelFrame(progress: p, reduceMotion: false)
                let surface = frame.surfaceRect(anchor: layout.anchor)
                wrapper.frame = surface
                wrapper.bounds = full
                XCTAssertEqual(contents.frame, full)
                XCTAssertEqual(surface.width / full.width, surface.height / full.height, accuracy: 1e-10)
                XCTAssertEqual(surface.minX + layout.anchor.x * frame.scale, layout.anchor.x, accuracy: 1e-10)
                XCTAssertEqual(surface.maxY, full.maxY, accuracy: 1e-10)
                for tabX in [180.5, 223.5, 224.5, 267.5] {
                    let point = CGPoint(x: surface.minX + tabX * frame.scale, y: surface.minY + 21 * frame.scale)
                    let hit = contents.convert(point, from: viewport)
                    XCTAssertEqual(hit.x, tabX, accuracy: 0.01)
                    XCTAssertEqual(hit.y, 21, accuracy: 0.01)
                }
                if p == 1 { XCTAssertEqual(surface, full) }
            }
        }
    }

    @MainActor
    func testNativeTabsOwnBottomEdgeAndCentreDuringReveal() throws {
        let full = CGRect(origin: .zero, size: MenuBarPanelPlacement.size)
        let viewport = NSView(frame: full)
        let wrapper = NSView(frame: full)
        wrapper.autoresizesSubviews = false
        viewport.addSubview(wrapper)
        let size = MenuBarPopoverView.tabSize
        let tabs = SegmentPressTargets(frame: CGRect(x: full.midX - size.width / 2, y: 0,
                                                    width: size.width, height: size.height),
                                       titles: MenuBarPopoverView.PopoverTab.allCases.map(\.rawValue))
        wrapper.addSubview(tabs)
        tabs.layoutSubtreeIfNeeded()
        let quota = try XCTUnwrap(tabs.subviews.first as? NSButton)
        let spend = try XCTUnwrap(tabs.subviews.last as? NSButton)
        XCTAssertFalse(quota === spend)
        XCTAssertTrue(quota.acceptsFirstMouse(for: nil))
        XCTAssertTrue(spend.acceptsFirstMouse(for: nil))

        for p in [0.35, 0.75, 0.99, 1.0] {
            let frame = MenuBarPanelFrame(progress: p, reduceMotion: false)
            wrapper.frame = frame.surfaceRect(anchor: CGPoint(x: 32, y: full.maxY))
            wrapper.bounds = full
            for y in [0.5, 2, 4.5, 21, 38, 41.5] {
                for x in [172.5, 180, 202, 223.75, 224.25, 246, 268, 275.5] {
                    let point = viewport.convert(CGPoint(x: x, y: y), from: wrapper)
                    XCTAssertTrue(viewport.hitTest(point) === (x < 224 ? quota : spend),
                                  "miss at (\(x), \(y)) at progress \(p)")
                }
            }
            for x in [171.5, 276.5] {
                let point = viewport.convert(CGPoint(x: x, y: 21), from: wrapper)
                XCTAssertFalse(viewport.hitTest(point) is NSButton)
            }
        }
    }

    @MainActor
    func testNativeSegmentsUseOnlyDownAndDispatchTheRightAction() throws {
        let spans = TokenSpendSpan.allCases.map(\.compactLabel)
        let kinds = [(MenuBarPopoverView.tabSize, MenuBarPopoverView.PopoverTab.allCases.map(\.rawValue)),
                     (CGSize(width: 150, height: 23), spans), (CGSize(width: 205, height: 26), spans)]
        for (size, titles) in kinds {
            let targets = SegmentPressTargets(frame: CGRect(origin: .zero, size: size), titles: titles)
            targets.layoutSubtreeIfNeeded()
            var delivered = [Int]()
            targets.onSelect = { delivered.append($0) }
            for (index, title) in titles.enumerated() {
                let button = try XCTUnwrap(targets.subviews[index] as? NSButton)
                XCTAssertEqual(button.accessibilityLabel(), title)
                XCTAssertTrue(button.acceptsFirstMouse(for: nil))
                XCTAssertEqual(button.sendAction(on: .leftMouseDown), Int(NSEvent.EventTypeMask.leftMouseDown.rawValue))
                let target = try XCTUnwrap(button.target as? NSObject)
                let action = try XCTUnwrap(button.action)
                _ = target.perform(action, with: button)
            }
            XCTAssertEqual(delivered, Array(titles.indices))
            for x in stride(from: 0.0, to: size.width, by: 0.5) {
                for y in [0.5, size.height / 2, size.height - 0.5] {
                    let index = Int(x * CGFloat(titles.count) / size.width)
                    XCTAssertTrue(targets.hitTest(CGPoint(x: x, y: y)) === targets.subviews[index])
                }
            }
        }
    }

    func testSpendPlotAndHeatmapGeometryIncludesEdgesAndSkipsGutters() {
        for count in [7, 24, 30, 36, 42] {
            let grid = SpendBarGrid(width: 422, count: count)
            for index in 0..<count {
                let left = CGFloat(index) * grid.pitch
                XCTAssertEqual(grid.index(at: left), index)
                XCTAssertEqual(grid.index(at: left + grid.barWidth - 0.01), index)
            }
            XCTAssertNil(grid.index(at: -0.01))
            XCTAssertNil(grid.index(at: 422))
        }
        XCTAssertNil(SpendBarGrid(width: 422, count: 0).index(at: 5))
        let grid = SpendHeatmapGrid(width: 598)
        for index in 0..<112 {
            let cell = grid.rect(for: index)
            XCTAssertEqual(grid.index(at: CGPoint(x: cell.midX, y: cell.midY)), index)
            XCTAssertNil(grid.index(at: CGPoint(x: cell.maxX + 1, y: cell.midY)))
            XCTAssertNil(grid.index(at: CGPoint(x: cell.midX, y: cell.maxY + 1)))
        }
    }

    func testHeatmapHighlightsThePeriodWithoutChangingTheSixteenWeekWindow() throws {
        let calendar = Calendar(identifier: .gregorian)
        let jan = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 1, day: 3)))
        let dec = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 1)))
        XCTAssertEqual(TokenSpendSpan.allCases.map {
            SpendHeatmapGrid.selectedDays($0, ending: jan, calendar: calendar)
        }, [1, 7, 30, 3, 112])
        XCTAssertEqual(SpendHeatmapGrid.selectedDays(.thisYear, ending: dec, calendar: calendar), 112)
    }

    @MainActor
    func testMenuBarArrowSitsOnePointLowerWithoutMovingSelectionOrStealingClicks() throws {
        let view = MenuBarSelectionView(frame: .zero)
        for (width, height, iconSize) in [(34, 22, 16), (36, 30, 18), (38, 30, 20)] {
            view.frame = NSRect(x: 0, y: 0, width: width, height: height)
            view.setIcon(NSImage(size: NSSize(width: iconSize, height: iconSize)))
            view.layoutSubtreeIfNeeded()
            view.render(MenuBarPanelFrame(progress: 1, reduceMotion: false))
            let effect = try XCTUnwrap(view.subviews.compactMap { $0 as? NSVisualEffectView }.first)
            XCTAssertEqual(effect.blendingMode, .behindWindow)
            XCTAssertNotNil(effect.maskImage)
            let layer = try XCTUnwrap(view.layer)
            let arrow = try XCTUnwrap(layer.sublayers?.compactMap { $0 as? CAShapeLayer }.first)
            let tint = try XCTUnwrap(layer.sublayers?.compactMap { $0 as? CAGradientLayer }.first)
            let icon = try XCTUnwrap(view.subviews.compactMap { $0 as? NSImageView }.first)
            XCTAssertGreaterThan(tint.zPosition, try XCTUnwrap(effect.layer).zPosition)
            XCTAssertGreaterThan(try XCTUnwrap(icon.layer).zPosition, tint.zPosition)
            XCTAssertGreaterThan(arrow.zPosition, tint.zPosition)
            XCTAssertNotNil(arrow.strokeColor)
            XCTAssertEqual(tint.frame, effect.frame)
            let path = try XCTUnwrap(arrow.path)
            let ink = path.copy(strokingWithWidth: arrow.lineWidth, lineCap: .round,
                                lineJoin: .round, miterLimit: 1).boundingBoxOfPath
            XCTAssertEqual(ink.width, 9.5, accuracy: 0.01)
            XCTAssertEqual(ink.height, 5.5, accuracy: 0.01)
            XCTAssertEqual(ink.midX, effect.frame.midX, accuracy: 0.01)
            XCTAssertEqual(ink.midY, effect.frame.midY - 1, accuracy: 0.01)
            XCTAssertEqual(ink.midX, view.bounds.midX, accuracy: 0.01)
            XCTAssertEqual(effect.frame.midY, view.bounds.midY, accuracy: 0.01)
            XCTAssertTrue(arrow.affineTransform().isIdentity)
            XCTAssertNil(view.hitTest(CGPoint(x: ink.midX, y: ink.midY)))
            XCTAssertEqual(arrow.opacity, 1)
            view.render(MenuBarPanelFrame(progress: 0.3, reduceMotion: false))
            view.layoutSubtreeIfNeeded()
            XCTAssertLessThan(icon.frame.midY, view.bounds.midY)
            view.render(MenuBarPanelFrame(progress: 0, reduceMotion: false))
            XCTAssertEqual(icon.frame, view.bounds)
            XCTAssertEqual(arrow.opacity, 0)
            XCTAssertEqual(effect.alphaValue, 0)
        }
    }

    func testCatLeadsCardAndHighlightLastsUntilRetraction() {
        var opening = MenuBarPanelTransition(start: 0, opening: true, reduceMotion: false)
        var closing = MenuBarPanelTransition(start: 1, opening: false, reduceMotion: false)
        for index in 0...66 {
            let time = Double(index) / 120
            let a = MenuBarPanelFrame(progress: opening.progress(at: time), reduceMotion: false)
            let b = MenuBarPanelFrame(progress: closing.progress(at: time), reduceMotion: false)
            if index == 1 { XCTAssertLessThan(a.iconOffset, 0) }
            if index == 12 {
                XCTAssertGreaterThan(a.iconOpacity, 0.35)
                XCTAssertEqual(a.chevronOpacity, 0)
                XCTAssertGreaterThan(a.alpha, 0)
                XCTAssertLessThan(a.scale, 0.5)
            }
            if index == 24 { XCTAssertGreaterThan(a.chevronOpacity, 0) }
            if index >= 10 { XCTAssertEqual(a.highlightOpacity, 1) }
            if time <= 0.20 { XCTAssertEqual(b.highlightOpacity, 1) }
            if time <= 0.05 { XCTAssertEqual(b.chevronOpacity, 1) }
            if index == 24 { XCTAssertGreaterThan(b.iconOpacity, 0) }
            if time >= 0.3 {
                XCTAssertEqual(b.highlightOpacity, 0)
                XCTAssertEqual(b.iconOpacity, 1)
                XCTAssertEqual(b.alpha, 0)
            }
            if time >= 0.52 { XCTAssertEqual(a.scale, 1) }
        }
    }

    func testSettingsSegmentsHaveNoDeadInsetOrSeparator() {
        for track in [SegmentTrack(width: 186, count: 3), SegmentTrack(width: 156, count: 2)] {
            for x in stride(from: 0.0, through: track.width, by: 0.25) {
                let index = track.index(at: x)
                XCTAssertTrue((0..<track.count).contains(index))
                for selected in 0..<track.count {
                    XCTAssertEqual(track.destination(from: x, to: x, selected: selected, predictedExtra: 0), index)
                    XCTAssertEqual(track.destination(from: x - 2, to: x, selected: selected, predictedExtra: 16), index)
                }
            }
            for i in 1..<track.count {
                let boundary = track.inset + track.itemWidth * CGFloat(i)
                XCTAssertEqual(track.index(at: boundary - 0.001), i - 1)
                XCTAssertEqual(track.index(at: boundary), i)
            }
            XCTAssertEqual(track.index(at: 0), 0)
            XCTAssertEqual(track.index(at: track.width), track.count - 1)
            XCTAssertEqual(track.destination(from: 10, to: track.width, selected: 0, predictedExtra: 100), track.count - 1)
            XCTAssertEqual(track.destination(from: track.width, to: 0, selected: track.count - 1, predictedExtra: -100), 0)
        }
    }

    func testStatusItemPressIsNotAnOutsideDismissal() {
        let anchor = CGRect(x: 210, y: 700, width: 30, height: 24)
        let panel = CGRect(x: 1, y: 352, width: 448, height: 344)
        for point in [CGPoint(x: 210, y: 700), CGPoint(x: 240, y: 724),
                      CGPoint(x: 225, y: 712), CGPoint(x: 270, y: 565)] {
            XCTAssertFalse(MenuBarPanelController.isOutside(point, anchor: anchor, panel: panel))
        }
        XCTAssertTrue(MenuBarPanelController.isOutside(CGPoint(x: 280, y: 711), anchor: anchor, panel: panel))
    }

    func testIconDropsAndFadesBeforeChevronReplacesIt() {
        let closed = MenuBarPanelFrame(progress: 0, reduceMotion: false)
        XCTAssertEqual(closed.iconOpacity, 1)
        XCTAssertEqual(closed.iconOffset, 0)
        XCTAssertEqual(closed.alpha, 0)
        let early = MenuBarPanelFrame(progress: 0.1, reduceMotion: false)
        XCTAssertLessThan(early.iconOffset, 0)
        XCTAssertGreaterThan(early.iconOpacity, 0)
        XCTAssertLessThan(early.iconOpacity, 1)
        XCTAssertEqual(early.chevronOpacity, 0)
        XCTAssertLessThan(early.alpha, 1 - early.iconOpacity)
        let mid = MenuBarPanelFrame(progress: 0.7, reduceMotion: false)
        XCTAssertLessThan(mid.iconOffset, early.iconOffset)
        XCTAssertEqual(mid.iconOpacity, 0)
        XCTAssertGreaterThan(mid.chevronOpacity, 0)
        XCTAssertLessThan(mid.chevronOpacity, 1)
        XCTAssertGreaterThan(mid.scale, early.scale)
        let open = MenuBarPanelFrame(progress: 1, reduceMotion: false)
        XCTAssertEqual(open.alpha, 1)
        XCTAssertEqual(open.chevronOpacity, 1)
        XCTAssertEqual(open.chevronOffset, 0)
    }

    func testReduceMotionKeepsTheIconAndPanelStationary() {
        for p in stride(from: 0.0, through: 1, by: 0.05) {
            let frame = MenuBarPanelFrame(progress: p, reduceMotion: true)
            XCTAssertEqual(frame.scale, 1)
            XCTAssertEqual(frame.iconOffset, 0)
            XCTAssertEqual(frame.chevronOffset, 0)
            XCTAssertEqual(frame.alpha, p)
        }
    }

    func testLateFrameDoesNotSkipHalfThePanelOnDismiss() {
        var motion = MenuBarPanelTransition(start: 1, opening: false, reduceMotion: false)
        var last: CGFloat = 1
        // Replay observed intervals around an app activation hitch.
        for time in [0.0, 0.037, 0.141, 0.168, 0.183, 0.200, 0.217, 0.234, 0.250, 0.267, 0.284, 0.301, 0.318, 0.335, 0.352, 0.369, 0.386, 0.403] {
            let frame = MenuBarPanelFrame(progress: motion.progress(at: time), reduceMotion: false)
            XCTAssertLessThanOrEqual(frame.scale, last)
            XCTAssertLessThan(last - frame.scale, 0.25)
            last = frame.scale
        }
        XCTAssertEqual(last, 0.12)
    }

    func testDelayedFirstFrameDoesNotSkipBeginningOfSlide() {
        var motion = MenuBarPanelTransition(start: 0, opening: true, reduceMotion: false)
        XCTAssertEqual(motion.progress(at: 100.050), 0)
        let early = MenuBarPanelFrame(progress: motion.progress(at: 100.067), reduceMotion: false)
        XCTAssertLessThan(early.alpha, 0.1)
        XCTAssertLessThan(early.iconOffset, 0)
    }

    func testOpenAndCloseReachExactEndpointsWithoutOvershoot() {
        for opening in [true, false] {
            for reduced in [true, false] {
                let start: CGFloat = opening ? 0 : 1
                var m = MenuBarPanelTransition(start: start, opening: opening, reduceMotion: reduced)
                XCTAssertEqual(m.progress(at: 1), start)
                var previous = start
                for i in 1...70 {
                    let p = m.progress(at: 1 + Double(i)/120)
                    XCTAssertTrue((0...1).contains(p))
                    XCTAssertTrue(opening ? p >= previous : p <= previous)
                    previous = p
                }
                XCTAssertEqual(previous, 1 - start)
                XCTAssertEqual(m.progress(at: 1 + m.duration + 0.001), 1 - start)
                if reduced { XCTAssertLessThanOrEqual(m.duration, 0.12) }
            }
        }
    }

    func testRapidReversalKeepsLastVisibleFrameAndHandlesZeroDistance() {
        var progress: CGFloat = 0
        for target in [true, false, true, false, true] {
            var motion = MenuBarPanelTransition(start: progress, opening: target, reduceMotion: false)
            XCTAssertEqual(motion.progress(at: 0), progress)
            progress = motion.progress(at: 0.045)
            XCTAssertTrue(progress > 0 && progress < 1)
        }
        for target in [true, false] {
            let end: CGFloat = target ? 1 : 0
            var motion = MenuBarPanelTransition(start: end, opening: target, reduceMotion: false)
            XCTAssertEqual(motion.duration, 0)
            XCTAssertEqual(motion.progress(at: 0), end)
        }
    }
}
