@testable import EspalierCore
import SwiftUI
import Testing

/// Lays the columns out in a window that's never shown.
@MainActor struct ColumnsTests {
    private final class Places { var list = CGRect.zero, fields = CGRect.zero }

    private func lay(out width: InspectorWidth, in windows: [CGFloat], _ look: (CGFloat, Places) -> Void) {
        let places = Places()
        let columns = Columns(width: width, showsFields: true) {
            Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { places.list = $0 }
        } edge: { _ in
            Divider()
        } fields: {
            Color.clear.onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { places.fields = $0 }
        }
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: columns)
        view.sizingOptions = []
        window.contentView = view
        for wide in windows {
            window.setContentSize(NSSize(width: wide, height: 400))
            for _ in 0..<4 {
                view.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
            }
            look(wide, places)
        }
    }

    private func isWhole(_ places: Places, in window: CGFloat) -> Bool {
        places.list.minX == 0 && places.list.width >= InspectorWidth.list && places.fields.minX == places.list.maxX + 1 && places.fields.maxX == window
    }

    /// Also when it leaves full screen for a small window.
    @Test(arguments: [1141, 2560] as [CGFloat]) func theFieldsShrinkWithTheWindow(from wide: CGFloat) {
        var width = InspectorWidth()
        width.set(420, in: wide)
        var seen: [CGFloat] = []
        lay(out: width, in: [wide, InspectorWidth.window, 850, wide]) { window, places in
            #expect(isWhole(places, in: window), "\(window): \(places.list), \(places.fields)")
            seen.append(places.fields.width)
        }
        #expect(seen == [420, 309, 349, 420])
    }

    @Test func theListGetsTheRest() {
        lay(out: InspectorWidth(), in: [2560, 1000, InspectorWidth.window]) { window, places in
            #expect(isWhole(places, in: window), "\(window): \(places.list), \(places.fields)")
        }
    }
}
