import SwiftUI

/// The list, and the fields beside it. Here and not in the app, so that a test can lay it out in windows of any width.
///
/// It isn't macOS's own inspector: in full screen, that leaves a box in another color in the title bar.
public struct Columns<Main: View, Edge: View, Fields: View>: View {
    private let width: InspectorWidth
    private let showsFields: Bool
    private let main: Main
    private let edge: (CGFloat) -> Edge
    private let fields: Fields
    /// What the window offers, and not what the columns take: those would keep it as wide as they are.
    @State private var window = InspectorWidth.window

    /// `edge` gets the width of the window.
    public init(width: InspectorWidth, showsFields: Bool, @ViewBuilder main: () -> Main, @ViewBuilder edge: @escaping (CGFloat) -> Edge,
                @ViewBuilder fields: () -> Fields) {
        self.width = width
        self.showsFields = showsFields
        self.main = main()
        self.edge = edge
        self.fields = fields()
    }

    public var body: some View {
        HStack(spacing: 0) {
            main.frame(minWidth: InspectorWidth.list, maxWidth: .infinity)
            if showsFields {
                edge(window)
                fields.frame(width: width.shown(in: window))
            }
        }
        .frame(minWidth: InspectorWidth.window, maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { window = $0 }
    }
}
