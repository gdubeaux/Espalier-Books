@testable import EspalierCore
import SwiftUI
import Testing

/// Lays the list out beside the fields, in a window that's never shown.
@MainActor struct ListColumnTests {
    private struct Row: Identifiable { let id: Int }
    @Observable final class Shown {
        var books = true
        var fields = true
    }

    private struct List: View {
        let shown: Shown

        var body: some View {
            Columns(width: InspectorWidth(), showsFields: shown.books && shown.fields) {
                if shown.books {
                    Table((1...11).map(Row.init)) {
                        TableColumn("Title") { Text("Title \($0.id)") }.width(.title)
                        TableColumn("Author") { Text("Author \($0.id)") }.width(.author)
                        TableColumn("Series") { Text("Series \($0.id)") }.width(.series)
                        TableColumn("Status") { Text("Status \($0.id)") }.width(.status)
                    }
                } else {
                    Color.clear
                }
            } edge: { _ in
                Divider()
            } fields: {
                Color.clear
            }
        }
    }

    private func open(_ shown: Shown, width: CGFloat) -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 500), styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let view = NSHostingView(rootView: List(shown: shown))
        view.sizingOptions = []
        window.contentView = view
        settle(window)
        return window
    }

    private func settle(_ window: NSWindow) {
        for _ in 0..<6 {
            window.contentView?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02))
        }
    }

    private func table(in view: NSView?) -> NSTableView? {
        guard let view else { return nil }
        if let table = view as? NSTableView { return table }
        return view.subviews.lazy.compactMap { table(in: $0) }.first
    }

    /// All columns can be seen, and no room is left over beside them.
    private func expectFit(_ window: NSWindow, _ when: String) throws {
        let table = try #require(table(in: window.contentView)), clip = try #require(table.enclosingScrollView).contentView
        let widths = table.tableColumns.map(\.width)
        #expect(widths.count == ListColumn.allCases.count)
        #expect(clip.bounds.minX == 0, "\(when): scrolled to the right")
        #expect(table.frame.width <= clip.bounds.width, "\(when): \(widths) in \(clip.bounds.width)")
        let last = table.rect(ofColumn: widths.count - 1).maxX
        #expect(clip.bounds.width - last < 20, "\(when): \(widths) leave room in \(clip.bounds.width)")
    }

    @Test(arguments: [810, 817, 1141, 2560] as [CGFloat]) func fitsWhenTheWindowOpens(at width: CGFloat) throws {
        let window = open(Shown(), width: width)
        try expectFit(window, "at first")
        for next in [1300, InspectorWidth.window, width] {
            window.setContentSize(NSSize(width: next, height: 500))
            settle(window)
            try expectFit(window, "then \(next)")
        }
    }

    @Test func fitsWithTheFirstBooks() throws {
        let shown = Shown()
        shown.books = false
        let window = open(shown, width: InspectorWidth.window)
        shown.books = true
        settle(window)
        try expectFit(window, "with books")
    }

    @Test func fitsWhenTheFieldsComeAndGo() throws {
        let shown = Shown()
        shown.fields = false
        let window = open(shown, width: InspectorWidth.window)
        for shows in [false, true, false] {
            shown.fields = shows
            settle(window)
            try expectFit(window, "fields: \(shows)")
        }
    }

    /// With a mouse, macOS can show the scroll bar all the time, and it takes some of the list's place.
    @Test func fitsBesideAScrollBar() throws {
        let window = open(Shown(), width: InspectorWidth.window)
        let table = try #require(table(in: window.contentView))
        let around = table.frame.width - table.tableColumns.map(\.width).reduce(0, +)
        let least = ListColumn.allCases.map(\.least).reduce(0, +)
        #expect(around > 0 && least + around + NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) <= InspectorWidth.list)
    }
}
