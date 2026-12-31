import AppKit

/// Decides what a window's close button does. Each window of the app has one.
///
/// The main window's button is the same as quitting, so the question about your edits comes before the window goes. macOS otherwise
/// closes the window first and quits after it, and Cancel then leaves an app with edits and no window to show them.
///
/// The button of any other window closes that window and no other. With ⌥, macOS would close all of them, the main window too, and
/// ask nothing.
///
/// Only the button changes. The window's delegate stays SwiftUI's own: SwiftUI needs it to know its window again, for example when
/// a book is opened from Finder.
@MainActor public final class CloseGuard: NSObject {
    private static let all = NSMapTable<NSWindow, CloseGuard>.weakToWeakObjects()

    private let quit: (() -> Void)?
    private weak var window: NSWindow?

    /// `quit` only for the main window.
    public init(quit: (() -> Void)? = nil) { self.quit = quit }

    /// Safe to call again, for example if macOS has made a new button.
    public func protect(_ window: NSWindow) {
        self.window = window
        Self.all.setObject(self, forKey: window)
        guard let button = window.standardWindowButton(.closeButton) else { return }
        button.target = self
        button.action = #selector(close)
    }

    /// For the Close item in the menu. It does the same as the window's own button, so that no way of closing is different, but
    /// it doesn't press that button: in full screen, macOS takes the title bar out of the window, and code can't press a button
    /// that is turned off. A sheet has buttons of its own, and so does a question or a panel that everything else waits for.
    public static func close(_ window: NSWindow?) {
        guard let window, !window.isSheet, NSApp.modalWindow == nil else { return }
        // A window that can't be closed, such as one that macOS made for a title bar, stands for the main one.
        let keeper = all.object(forKey: window) ?? (window.styleMask.contains(.closable) ? nil : NSApp.mainWindow.flatMap(all.object))
        if let keeper { keeper.close() } else { window.performClose(nil) }
    }

    @objc private func close() {
        // Quitting closes the main window, if nobody cancels.
        if let quit { return quit() }
        guard let window, window.delegate?.windowShouldClose?(window) ?? true else { return }
        window.close()
    }
}
