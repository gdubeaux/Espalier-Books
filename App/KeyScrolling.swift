import SwiftUI

extension View {
    /// Lets the keyboard scroll a long text, as in any other reader: the arrows, Page Up, Page Down, Home, End and the space bar.
    func scrollsWithKeys() -> some View { modifier(KeyScrolling()) }
}

private struct KeyScrolling: ViewModifier {
    nonisolated private struct Place: Equatable, Sendable {
        var y = 0.0, page = 0.0, end = 0.0
    }

    @State private var position = ScrollPosition()
    @State private var place = Place()
    @FocusState private var isFocused: Bool

    func body(content: Content) -> some View {
        content
            .scrollPosition($position)
            .onScrollGeometryChange(for: Place.self) {
                Place(y: $0.contentOffset.y + $0.contentInsets.top, page: $0.containerSize.height,
                      end: max(0, $0.contentSize.height - $0.containerSize.height))
            } action: { place = $1 }
            .focusable()
            .focusEffectDisabled()
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .home, .end, .space], phases: [.down, .repeat]) { press in
                let page = place.page * 0.9
                let y = switch press.key {
                case .upArrow: place.y - 40
                case .downArrow: place.y + 40
                case .pageUp: place.y - page
                case .space: place.y + (press.modifiers.contains(.shift) ? -page : page)
                case .pageDown: place.y + page
                case .home: 0.0
                default: place.end
                }
                position.scrollTo(y: min(max(y, 0), place.end))
                return .handled
            }
    }
}
