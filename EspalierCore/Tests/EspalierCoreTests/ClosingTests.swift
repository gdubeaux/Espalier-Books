@testable import EspalierCore
import Foundation
import Testing

struct ClosingTests {
    private let new = BookPlace(name: "A", existing: nil), old = BookPlace(name: "B", existing: "B"), other = BookPlace(name: "C", existing: "C")

    @Test func asksOnceIfTheAnswerIsForAll() {
        var answers = ReplaceAnswers()
        #expect(answers.step(for: new) == .copy && answers.step(for: old) == .ask)
        // Each answer, only for this book.
        #expect(answers.answer(replace: true, sameForOthers: false) == .replace && answers.step(for: other) == .ask)
        #expect(answers.answer(replace: false, sameForOthers: false) == .skip && answers.step(for: other) == .ask)
        // And for the others too.
        #expect(answers.answer(replace: false, sameForOthers: true) == .skip)
        #expect(answers.step(for: other) == .skip && answers.step(for: new) == .copy)
        #expect(answers.answer(replace: true, sameForOthers: true) == .replace)
        #expect(answers.step(for: other) == .replace)
    }

    @Test func alwaysAsksAboutABookThatIsTwiceInTheList() {
        var answers = ReplaceAnswers()
        _ = answers.answer(replace: true, sameForOthers: true)
        answers.didCopy(to: old)
        #expect(answers.step(for: old) == .ask && answers.step(for: other) == .replace)
    }

    @Test func theOfferStaysUntilSomethingWasTried() throws {
        let untested = try #require(UntestedKobo(KoboVersions(software: nil, library: nil), tested: [], fixesNames: false))
        #expect(SeriesOffer.stays(after: untested))
        #expect(SeriesOffer.stays(after: EspalierError.severalKobosForLibrary))
        #expect(!SeriesOffer.stays(after: nil))
        #expect(!SeriesOffer.stays(after: EspalierError.koboReadOnly))
        #expect(!SeriesOffer.stays(after: LibraryProblem.unpluggedBeforeWriting))
    }

    @Test func saysHowWorkEnded() {
        func ended(_ done: Int, _ failed: Int, stopped: Bool = false) -> Notice? {
            Notice.ended(done: done, failed: failed, stopped: stopped) { "Saved \($0)." }
        }
        #expect(ended(2, 0) == .info("Saved 2."))
        #expect(ended(0, 0) == nil)
        #expect(ended(0, 1) == .problem("1 book failed. The reason is in the list."))
        #expect(ended(2, 3) == .problem("Saved 2. 3 books failed. The reasons are in the list."))
        #expect(ended(0, 0, stopped: true) == .info("Stopped."))
        #expect(ended(1, 0, stopped: true) == .info("Stopped. Saved 1."))
        #expect(ended(1, 1, stopped: true) == .problem("Saved 1. 1 book failed. The reason is in the list."))
    }

    @Test func saysWhatToDoAfterCopying() {
        #expect(Notice.copied(1, hasSeries: false) == "Copied 1 book. Eject the Kobo before you unplug it.")
        #expect(Notice.copied(3, hasSeries: false) == "Copied 3 books. Eject the Kobo before you unplug it.")
        #expect(Notice.copied(1, hasSeries: true) == "Copied 1 book. Eject the Kobo so it adds the book, then reconnect it to add the series.")
        #expect(Notice.copied(3, hasSeries: true) == "Copied 3 books. Eject the Kobo so it adds them, then reconnect it to add the series.")
    }

    private func outcome(_ change: (inout KoboLibrary.Outcome) -> Void) -> KoboLibrary.Outcome {
        var outcome = KoboLibrary.Outcome()
        change(&outcome)
        return outcome
    }

    @Test func saysWhatAddingSeriesDid() {
        func notice(_ change: (inout KoboLibrary.Outcome) -> Void) -> Notice { outcome(change).notice(isStillMissing: false) }
        #expect(notice { $0.updated = 1 } == .info("Added the series of 1 book. Eject the Kobo to see it."))
        #expect(notice { $0.unchanged = 2 } == .info("The series on the Kobo are already up to date."))
        #expect(notice { _ in } == .info("None of the books in the Kobo’s \(Kobo.folderName) folder has a series."))
        #expect(notice { ($0.restored, $0.updated) = (1, 2) }
            == .info("Gave 1 book the right file name again. Added the series of 2 books. Eject the Kobo to see it."))
    }

    @Test func saysWhichBooksAreMissing() {
        func notice(_ updated: Int, _ missing: Set<String>, again: Bool) -> Notice {
            outcome { ($0.updated, $0.notFound) = (updated, missing) }.notice(isStillMissing: again)
        }
        #expect(notice(0, ["A"], again: false) == .problem("The Kobo hasn’t added 1 book to its library yet. Eject the Kobo, wait until it has added the book, then connect it and try again."))
        #expect(notice(0, ["A", "B"], again: false) == .problem("The Kobo hasn’t added 2 books to its library yet. Eject it, wait until it has added them, then connect it and try again."))
        #expect(notice(0, ["A"], again: true) == .problem("Espalier Books can’t find this book in the Kobo’s library. This Kobo’s software may list it in a way Espalier Books doesn’t know. Nothing in the library was changed."))
        #expect(notice(0, ["A", "B"], again: true) == .problem("Espalier Books can’t find these books in the Kobo’s library. This Kobo’s software may list them in a way Espalier Books doesn’t know. Nothing in the library was changed."))
        #expect(notice(1, ["A"], again: true) == .problem("Added the series of 1 book. Espalier Books can’t find 1 other book in the Kobo’s library. This Kobo’s software may list it in a way Espalier Books doesn’t know. Nothing was changed for that book."))
        #expect(notice(3, ["A", "B"], again: true) == .problem("Added the series of 3 books. Espalier Books can’t find the others in the Kobo’s library. This Kobo’s software may list them in a way Espalier Books doesn’t know. Nothing was changed for those."))
    }

    @Test func remindsForEachKobo() {
        func kobo(_ folder: String, _ serial: String?) -> Kobo {
            Kobo(volume: URL(filePath: "/nowhere/\(folder)", directoryHint: .isDirectory), name: "K", freeSpace: 0, firmware: nil, serialEnding: serial)
        }
        let first = kobo("K", "1111"), other = kobo("K", "2222"), unknown = kobo("K", nil)
        var reminders = SeriesReminders()
        for _ in 1...2 { reminders.set(true, for: first) }
        reminders.set(true, for: unknown)
        #expect(reminders.kobos.count == 2 && !reminders.has(other))
        reminders.set(false, for: other)
        #expect(reminders.has(first) && reminders.has(kobo("K 1", "1111")), "adding series on another Kobo doesn't end it")
        reminders = SeriesReminders(reminders.kobos)
        reminders.set(false, for: first)
        #expect(!reminders.has(first) && reminders.has(unknown))
    }

    /// The offer waits until the Kobo has been away, also if another Kobo comes and goes meanwhile.
    @Test func waitsUntilTheKoboWasAway() {
        func kobo(_ folder: String, _ serial: String) -> Kobo {
            Kobo(volume: URL(filePath: "/nowhere/\(folder)", directoryHint: .isDirectory), name: "K", freeSpace: 0, firmware: nil, serialEnding: serial)
        }
        let first = kobo("K", "1111"), other = kobo("K 1", "2222")
        var reminders = SeriesReminders()
        reminders.set(true, for: first)
        reminders.left(other.volume)
        #expect(reminders.has(first) && reminders.isWaiting(first) && !reminders.isWaiting(other))
        reminders.left(URL(filePath: "/nowhere/K"))
        #expect(!reminders.isWaiting(first))
        reminders.set(true, for: first)
        #expect(!reminders.isWaiting(first), "the books from before are ready")
        // After adding series with a book that is still missing.
        reminders.set(false, for: first)
        reminders.set(true, for: first)
        #expect(reminders.isWaiting(first))
        #expect(!SeriesReminders(reminders.kobos).isWaiting(first))
    }

    /// Only a Kobo that was away in the meantime had its chance to add the books.
    @Test func remembersWhichBooksWereMissing() {
        func kobo(_ folder: String, _ serial: String) -> Kobo {
            Kobo(volume: URL(filePath: "/nowhere/\(folder)", directoryHint: .isDirectory), name: "K", freeSpace: 0, firmware: nil, serialEnding: serial)
        }
        let first = kobo("K", "1111"), other = kobo("K 1", "2222")
        var missing = MissingBooks()
        func isStill(_ books: Set<String>, on kobo: Kobo) -> Bool {
            let found = outcome { $0.notFound = books }, notice = missing.notice(for: found, on: kobo)
            #expect([true, false].contains { notice == found.notice(isStillMissing: $0) })
            return notice == found.notice(isStillMissing: true)
        }
        #expect(!isStill(["A", "B"], on: first), "the first time")
        #expect(!isStill(["A", "B"], on: first), "it wasn't ejected")
        missing.left(other.volume)
        #expect(!isStill(["A", "B"], on: first), "another one was ejected")
        missing.left(URL(filePath: "/nowhere/K"))
        #expect(!isStill(["A"], on: other), "nothing is known about that one")
        #expect(isStill(["A", "B"], on: kobo("K 2", "1111")), "now it was, and it can come back at another path")
        #expect(isStill(["B"], on: first), "one of them, and once more without ejecting it")
        #expect(!isStill(["B", "C"], on: first), "one of them is new")
        _ = missing.notice(for: KoboLibrary.Outcome(), on: first)
        missing.left(first.volume)
        #expect(!isStill(["B"], on: first), "all were found in between")
    }
}
