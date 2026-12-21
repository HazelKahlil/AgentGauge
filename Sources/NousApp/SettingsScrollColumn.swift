import SwiftUI

/// A legacy macOS scroller consumes part of the clip view when content starts overflowing.
/// Size the column from the outer viewport instead, leaving the trailing inset for the scroller.
struct SettingsColumnLayout: Equatable {
    let width: CGFloat
    let leading: CGFloat

    init(viewport: CGFloat, inset: CGFloat, maximum: CGFloat = .infinity) {
        let available = max(0, viewport)
        let padding = min(available / 2, max(inset, 20))
        width = min(maximum, available - 2 * padding)
        leading = (available - width) / 2
    }
}

struct SettingsScrollColumn<Content: View>: View {
    var inset: CGFloat = SettingsWindowMetrics.inset
    var maximum: CGFloat = .infinity
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { viewport in
            let column = SettingsColumnLayout(viewport: viewport.size.width, inset: inset, maximum: maximum)
            ScrollView(.vertical) {
                content()
                    .frame(width: column.width, alignment: .leading)
                    .padding(.leading, column.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}
