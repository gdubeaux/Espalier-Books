import AppKit
@testable import EspalierCore
import Testing

/// Closing windows with their red button and with Close in the menu. The windows are never shown.
@MainActor @Suite(.serialized) struct CloseGuardTests {
    /// Stands in for SwiftUI's own delegate.
    private final class Other: NSObject, NSWindowDelegate {
        var calls: [String] = []
        var agrees = true
        func windowShouldClose(_ sender: NSWindow) -> Bool { calls.append("should close"); return agrees }
        func windowWillClose(_ notification: Notification) { calls.append("will close") }
    }

    private final class Counter { var count = 0 }

    private let quits = Counter(), main = Other(), side = Other()
    private let mainWindow: NSWindow, sideWindow: NSWindow
    private let mainGuard: CloseGuard, sideGuard = CloseGuard()

    init() {
        _ = NSApplication.shared
        func window(_ delegate: Other) -> NSWindow {
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled, .closable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.delegate = delegate
            return window
        }
        mainWindow = window(main)
        sideWindow = window(side)
        mainGuard = CloseGuard { [quits] in quits.count += 1 }
        mainGuard.protect(mainWindow)
        sideGuard.protect(sideWindow)
    }

    /// Presses the red button. With ⌥, macOS's own action closes every window, but only those on the screen, so a test can't see it
    /// do that. What a test can see is that the button has another action, which doesn't look at the keys.
    private func press(_ window: NSWindow, _ keeper: CloseGuard) throws {
        let button = try #require(window.standardWindowButton(.closeButton))
        #expect(button.target === keeper, "not macOS's own action")
        button.performClick(nil)
    }

    @Test func theMainWindowAsksInsteadOfClosing() throws {
        mainGuard.protect(mainWindow)
        #expect(mainWindow.delegate === main, "SwiftUI loses its window without its own delegate")
        try press(mainWindow, mainGuard)
        #expect(quits.count == 1 && main.calls.isEmpty && side.calls.isEmpty, "asked once, and no window went")

        // macOS put its own action back.
        let button = try #require(mainWindow.standardWindowButton(.closeButton))
        button.target = mainWindow
        button.action = #selector(NSWindow.performClose(_:))
        mainGuard.protect(mainWindow)
        try press(mainWindow, mainGuard)
        #expect(quits.count == 2 && main.calls.isEmpty)
    }

    @Test func anotherWindowClosesAlone() throws {
        try press(sideWindow, sideGuard)
        #expect(side.calls == ["should close", "will close"])
        #expect(main.calls.isEmpty && quits.count == 0, "the main window stays, and nobody is asked anything")
        #expect(sideWindow.delegate === side)
        side.agrees = false
        side.calls = []
        try press(sideWindow, sideGuard)
        #expect(side.calls == ["should close"])
    }

    @Test func closeInTheMenuDoesTheSameAsTheButton() {
        CloseGuard.close(sideWindow)
        #expect(side.calls == ["should close", "will close"] && main.calls.isEmpty && quits.count == 0)
        CloseGuard.close(mainWindow)
        #expect(main.calls.isEmpty && quits.count == 1)
        CloseGuard.close(nil)
        #expect(quits.count == 1)
    }

    /// In full screen, macOS takes the title bar and its buttons out of the window, so the button may be anywhere and in any state.
    @Test func closeInTheMenuNeedsNoButton() throws {
        for (window, delegate) in [(mainWindow, main), (sideWindow, side)] {
            let button = try #require(window.standardWindowButton(.closeButton))
            button.isEnabled = false
            CloseGuard.close(window)
            #expect(quits.count == 1 && main.calls.isEmpty && side.calls == (delegate === side ? ["should close", "will close"] : []))
        }
    }
}
