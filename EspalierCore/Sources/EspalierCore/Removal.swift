import AppKit

/// What keeps edits from being lost when books leave the list, or when you quit.
extension Question {
    /// What to ask before these books go, or `nil` if that loses no edits.
    public static func removing(_ books: [(title: String, hasUnusedEdits: Bool)]) -> Question? {
        let edited = books.count { $0.hasUnusedEdits }
        guard edited > 0 else { return nil }
        let confirm = "Remove and Discard Edits"
        guard books.count > 1 else {
            return Question(title: "Remove “\(books[0].title)” and lose its edits?",
                            detail: "You haven’t copied these edits to a Kobo or saved them. The original file stays as it is.", confirm: confirm)
        }
        return Question(title: "Remove \(books.count) books from the list?", detail: """
            \(edited == 1 ? "1 of these books has" : "\(edited) of these books have") edits you haven’t copied to a \
            Kobo or saved, and they’ll be lost. The original files stay as they are.
            """, confirm: confirm)
    }

    /// What to ask before quitting, or `nil` if that loses nothing. `canStop` is about the work in progress, if there is any.
    public static func quitting(unusedEdits: Int, canStop: Bool?) -> Question? {
        let edits = "\(unusedEdits == 1 ? "1 book has" : "\(unusedEdits) books have") edits you haven’t copied to a Kobo or saved. "
            + "Espalier Books keeps edits only until you quit."
        let more = unusedEdits > 0 ? " " + edits : ""
        return switch canStop {
        case false?: Question(title: "Espalier Books is changing the Kobo’s library.",
                              detail: "Keep the Kobo connected. Espalier Books quits when the change is finished." + more, confirm: "Quit When Finished")
        case true?: Question(title: "Espalier Books is still working.",
                             detail: "If you quit now, the current book won’t be finished." + more, confirm: "Quit Anyway")
        case nil: unusedEdits > 0 ? Question(title: "Quit and lose your edits?", detail: edits, confirm: "Quit and Discard Edits") : nil
        }
    }
}

extension MetadataEdit {
    /// Whether these edits would be lost with the book: there are some, and they aren't the ones that were last copied or saved.
    public func isUnused(after used: MetadataEdit) -> Bool { !isEmpty && self != used }
}

public enum TypingDelete {
    /// The menu gets ⌘⌫ before the text you are typing in. If that is where it was meant to go, this deletes to the start of
    /// the line, as ⌘⌫ does in any text, and returns true. Choosing the menu item with the mouse always means the item.
    @MainActor public static func handle(_ event: NSEvent?, in responder: NSResponder?) -> Bool {
        guard let event, event.type == .keyDown, event.specialKey == .delete,
              let text = responder as? NSText, text.isEditable else { return false }
        text.doCommand(by: #selector(NSResponder.deleteToBeginningOfLine(_:)))
        return true
    }
}
