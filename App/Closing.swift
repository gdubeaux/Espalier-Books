import EspalierCore
import SwiftUI

extension View {
    /// The red button of the window that this is in asks the same question as quitting, before the window goes.
    func closingQuits() -> some View { background(WindowFinder { CloseGuard { NSApp.terminate(nil) } }) }

    /// The red button of the window that this is in closes only that window.
    func closingLeavesOthers() -> some View { background(WindowFinder { CloseGuard() }) }
}

private struct WindowFinder: NSViewRepresentable {
    let keeper: () -> CloseGuard

    func makeNSView(context: Context) -> Finder { Finder(keeper()) }
    func updateNSView(_ view: Finder, context: Context) {}

    final class Finder: NSView {
        private let keeper: CloseGuard

        init(_ keeper: CloseGuard) {
            self.keeper = keeper
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            guard let window else { return }
            keeper.protect(window)
            // The window may get another button only after this.
            for name in [NSWindow.didBecomeMainNotification, NSWindow.didBecomeKeyNotification] {
                NotificationCenter.default.addObserver(self, selector: #selector(protect), name: name, object: window)
            }
        }

        @objc private func protect() { if let window { keeper.protect(window) } }
    }
}
