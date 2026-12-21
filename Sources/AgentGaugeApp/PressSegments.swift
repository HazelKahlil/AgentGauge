import AppKit
import SwiftUI

/// The card can still be travelling when a press begins. Resolve the segment on
/// mouse-down, before the bottom edge moves away from the pointer. The
/// buttons share one edge and never extend over nearby actions.
final class SegmentPressTargets: NSView {
    var onSelect: ((Int) -> Void)?
    private let buttons: [SegmentButton]
    private var selectedIndex: Int?

    private final class SegmentButton: NSButton {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }

    init(frame: NSRect, titles: [String]) {
        precondition(!titles.isEmpty)
        buttons = titles.map { _ in SegmentButton(frame: .zero) }
        super.init(frame: frame)
        for (title, button) in zip(titles, buttons) {
            button.title = ""
            button.isBordered = false
            button.setButtonType(.momentaryChange)
            button.target = self
            button.action = #selector(selectSegment(_:))
            button.sendAction(on: .leftMouseDown)
            button.setAccessibilityLabel(title)
            addSubview(button)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        let width = bounds.width / CGFloat(buttons.count)
        for (index, button) in buttons.enumerated() {
            button.frame = CGRect(x: CGFloat(index) * width, y: 0, width: width, height: bounds.height)
        }
    }

    func updateSelection(_ index: Int?) {
        guard index != selectedIndex else { return }
        if let selectedIndex { buttons[selectedIndex].setAccessibilitySelected(false) }
        if let index { buttons[index].setAccessibilitySelected(true) }
        selectedIndex = index
    }

    @objc private func selectSegment(_ sender: NSButton) {
        guard let index = buttons.firstIndex(where: { $0 === sender }) else { return }
        onSelect?(index)
    }
}

/// Stable AppKit input plane for a fixed set of SwiftUI segment labels.
/// Mouse, keyboard and accessibility all dispatch the same NSButton action.
struct PressSegments: NSViewRepresentable {
    let titles: [String]
    let selected: String
    let onSelect: (Int) -> Void

    func makeNSView(context: Context) -> SegmentPressTargets {
        SegmentPressTargets(frame: .zero, titles: titles)
    }

    func updateNSView(_ view: SegmentPressTargets, context: Context) {
        view.onSelect = onSelect
        view.updateSelection(titles.firstIndex(of: selected))
    }
}
