import AppKit
import Testing
@testable import EspalierCore

struct RemovalTests {
    @Test func asksOnlyIfEditsWouldBeLost() throws {
        #expect(Question.removing([]) == nil)
        #expect(Question.removing([("A", false)]) == nil)
        #expect(Question.removing([("A", false), ("B", false)]) == nil)

        let one = try #require(Question.removing([("Été", true)]))
        #expect(one.title == "Remove “Été” and lose its edits?")
        #expect(one.detail == "You haven’t copied these edits to a Kobo or saved them. The original file stays as it is.")
        #expect(one.confirm == "Remove and Discard Edits")

        let several = try #require(Question.removing([("A", false), ("B", true), ("C", false)]))
        #expect(several.title == "Remove 3 books from the list?")
        #expect(several.detail == """
            1 of these books has edits you haven’t copied to a Kobo or saved, and they’ll be lost. The original files stay as they are.
            """)
        #expect(several.confirm == "Remove and Discard Edits")
        #expect(try #require(Question.removing([("A", true), ("B", true), ("C", false)])).detail
            .hasPrefix("2 of these books have edits you haven’t copied to a Kobo or saved"))
    }

    @Test func asksBeforeQuittingLosesSomething() throws {
        #expect(Question.quitting(unusedEdits: 0, canStop: nil) == nil)
        let edits = try #require(Question.quitting(unusedEdits: 2, canStop: nil))
        #expect(edits.title == "Quit and lose your edits?")
        #expect(edits.detail == "2 books have edits you haven’t copied to a Kobo or saved. Espalier Books keeps edits only until you quit.")
        #expect(edits.confirm == "Quit and Discard Edits")

        // Edits also count while something else is going on.
        let sending = try #require(Question.quitting(unusedEdits: 1, canStop: true)), adding = try #require(Question.quitting(unusedEdits: 1, canStop: false))
        #expect(sending.detail.hasPrefix("If you quit now, the current book won’t be finished. 1 book has edits"))
        #expect(adding.detail.hasPrefix("Keep the Kobo connected. Espalier Books quits when the change is finished. 1 book has edits"))
        #expect(try #require(Question.quitting(unusedEdits: 0, canStop: true)).detail == "If you quit now, the current book won’t be finished.")
        #expect(try #require(Question.quitting(unusedEdits: 0, canStop: false)).confirm == "Quit When Finished")
    }

    /// The same steps as in the app, with a real send to a fake Kobo.
    @Test func knowsWhichEditsWereSent() throws {
        let fake = try FakeKobo()
        let sender = try fake.sender, book = try fake.scratch.open(.epub2())
        var edit = MetadataEdit(), used = MetadataEdit()
        func send(replacing: Bool) throws {
            let file = fake.scratch.file("\(UUID().uuidString).epub")
            try book.write(applying: edit, to: file)
            try sender.send(file, as: "Book.kepub.epub", replacing: replacing)
            used = edit
        }
        #expect(!edit.isUnused(after: used), "nobody edited it")
        edit.title = "One"
        #expect(edit.isUnused(after: used))
        try send(replacing: false)
        #expect(!edit.isUnused(after: used), "sent")

        edit.series = "S"
        #expect(edit.isUnused(after: used), "edited again")
        #expect(throws: EspalierError.self) { try send(replacing: false) }
        #expect(edit.isUnused(after: used), "skipped, because it's already on the Kobo")
        try send(replacing: true)
        #expect(!edit.isUnused(after: used), "sent again")

        edit.title = ""
        #expect(throws: EspalierError.self) { try send(replacing: true) }
        #expect(edit.isUnused(after: used), "an edit that can't be sent")
        edit = MetadataEdit()
        #expect(!edit.isUnused(after: used), "discarded")
    }

    // MARK: Keys

    @MainActor private func key(_ character: String, _ code: UInt16, _ flags: NSEvent.ModifierFlags = [], in window: NSWindow? = nil) throws -> NSEvent {
        try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                      windowNumber: window?.windowNumber ?? 0, context: nil, characters: character,
                                      charactersIgnoringModifiers: character, isARepeat: false, keyCode: code))
    }

    @MainActor private final class Clicks: NSObject {
        var titles: [String] = []
        @objc func add(_ sender: NSButton) { titles.append(sender.title) }
    }

    /// Which buttons a key clicks, with the keyboard focus where macOS puts it or on `focus`. The alert is never shown: the key
    /// goes straight to its window.
    @MainActor private func answers(to character: String, _ code: UInt16, in alert: NSAlert, focus: NSButton? = nil) throws -> [String] {
        // As macOS does before it shows an alert.
        alert.layout()
        if let focus { #expect(alert.window.makeFirstResponder(focus)) }
        let clicks = Clicks()
        for button in alert.buttons {
            button.target = clicks
            button.action = #selector(Clicks.add)
        }
        alert.window.sendEvent(try key(character, code, in: alert.window))
        return clicks.titles
    }

    @MainActor @Test func returnAnswersNoQuestion() throws {
        _ = NSApplication.shared
        let questions = [Question.removing([("A", true)]), .quitting(unusedEdits: 1, canStop: nil), .replacing("A", isOneOfSeveral: true), UntestedKobo(KoboVersions(software: nil, library: nil), tested: [], fixesNames: true)?.question]
        for question in questions.compactMap(\.self) {
            let buttons = question.alert().buttons.indices
            #expect(question.alert().buttons.map(\.title) == [question.cancel, question.confirm])
            for focus in [nil] + buttons.map(Optional.some) {
                func answers(_ character: String, _ code: UInt16) throws -> [String] {
                    let alert = question.alert()
                    return try self.answers(to: character, code, in: alert, focus: focus.map { alert.buttons[$0] })
                }
                let place = Comment(rawValue: "\(question.confirm), focus \(focus ?? -1)")
                #expect(try answers("\r", 36) == [], place)
                #expect(try answers("\u{3}", 76) == [], place)
                #expect(try answers("\u{1B}", 53) == [question.cancel], place)
            }
        }
    }

    /// Nothing depends on the answer to a message.
    @MainActor @Test func returnAndEscapeBothCloseAMessage() throws {
        _ = NSApplication.shared
        let scratch = try Scratch(), backup = try KoboBackup(of: "K", serialEnding: nil, in: BackupFolders(support: scratch.file("support"), home: scratch.url))
        let all = ["OK", "Show Kobo Backups in Finder", "How to Go Back"], damaged = EspalierError.koboLibraryDamaged
        for (problem, buttons) in [(LibraryProblem.mismatch(backup), all), (.unpluggedBeforeWriting, ["OK"]),
                                   (.nothingChanged(damaged) { .init(newest: scratch.url, unreadable: []) }, all), (.nothingChanged(damaged), ["OK"])] {
            #expect(problem.alert().buttons.map(\.title) == buttons)
            for (character, code) in [("\r", UInt16(36)), ("\u{3}", 76), ("\u{1B}", 53)] {
                #expect(try answers(to: character, code, in: problem.alert()) == ["OK"], "key \(code)")
            }
        }
    }

    @MainActor @Test func commandDeleteInTextOnlyDeletesText() throws {
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 50))
        func type() {
            text.string = "one two"
            text.setSelectedRange(NSRange(location: 4, length: 0))
        }
        let delete = try key("\u{7F}", 51, .command)
        type()
        #expect(TypingDelete.handle(delete, in: text))
        #expect(text.string == "two")

        // Everything else is meant for the list: no text, text you can't change, the mouse, another key.
        type()
        #expect(!TypingDelete.handle(delete, in: NSTableView()))
        #expect(!TypingDelete.handle(delete, in: nil))
        #expect(!TypingDelete.handle(nil, in: text))
        #expect(!TypingDelete.handle(try key("\r", 36), in: text))
        let click = try #require(NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                                    context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
        #expect(!TypingDelete.handle(click, in: text))
        text.isEditable = false
        #expect(!TypingDelete.handle(delete, in: text))
        #expect(text.string == "one two")
    }
}
