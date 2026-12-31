import AppKit

/// A question before something that can't be undone.
public struct Question: Equatable, Sendable {
    public let title: String
    public let detail: String
    /// The button that goes on.
    public let confirm: String
    /// The other button.
    var cancel = "Cancel"
    /// A checkbox to give the same answer from now on.
    var repeats: String?

    /// Asks, and returns whether to go on.
    @MainActor public func ask() -> Bool { answer().goesOn }

    @MainActor public func answer() -> (goesOn: Bool, repeats: Bool) {
        let alert = alert()
        return (alert.runModal() == .alertSecondButtonReturn, alert.suppressionButton?.state == .on)
    }

    /// Esc cancels, and Return does nothing, so that people read the question.
    @MainActor func alert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        // Set here, because macOS usually gives the first button Return.
        alert.addButton(withTitle: cancel).keyEquivalent = "\u{1B}"
        alert.addButton(withTitle: confirm).hasDestructiveAction = true
        alert.showsSuppressionButton = repeats != nil
        if let repeats { alert.suppressionButton?.title = repeats }
        return alert
    }
}

extension Question {
    /// Before a book on the Kobo is replaced. `isOneOfSeveral` if others are being copied too.
    public static func replacing(_ title: String, isOneOfSeveral: Bool) -> Question {
        Question(title: "“\(title)” is already on the Kobo.", detail: "Do you want to replace it or skip this book?",
                 confirm: "Replace", cancel: "Skip", repeats: isOneOfSeveral ? "Do the same for the other books" : nil)
    }
}
