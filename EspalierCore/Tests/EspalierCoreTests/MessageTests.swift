@testable import EspalierCore
import Foundation
import Testing

/// The words of messages and labels, and that nothing raw ever gets into them.
struct MessageTests {
    private let backup: KoboBackup
    private let kept: String

    init() throws {
        let scratch = try Scratch()
        backup = try KoboBackup(of: "KOBOeReader", serialEnding: "0000", in: BackupFolders(support: scratch.file("support"), home: scratch.url))
        kept = "The backup Espalier Books made just before the change is on this Mac: “KOBOeReader”, \(backup.time)."
    }

    @Test func saysWhatHappenedToTheLibrary() {
        let full = EspalierError.koboLibrary("The Kobo is full.")
        let problems: [(LibraryProblem, String, String, Bool)] = [
            (.unpluggedBeforeWriting, "The Kobo was unplugged before its library was changed.",
             "Nothing was written to the library. Connect the Kobo, then choose Add Series to Kobo Library in the Books menu.", false),
            (.unpluggedWhileWriting(backup), "The Kobo was unplugged while its library was being changed.",
             "The series may or may not have been added. The library is probably fine, but Espalier Books can’t check it until you reconnect the Kobo. \(kept)\n\nLook at your books on the Kobo. If they’re all there, connect it and choose Add Series to Kobo Library in the Books menu. Espalier Books checks the library before it changes anything. If books are missing, go back to the backup.", true),
            (.unpluggedBeforeCheck(backup), "The Kobo was unplugged before its library was checked.",
             "The series were written, but Espalier Books couldn’t read them back. \(kept)\n\nLook at your books on the Kobo. If they’re all there, connect it and choose Add Series to Kobo Library in the Books menu to check the series. If books are missing, go back to the backup.", true),
            (.nothingChanged(full), "The series couldn’t be added.", "The Kobo’s library wasn’t changed. The Kobo is full.", false),
            (.nothingChanged(nil), "The series couldn’t be added.", "The Kobo’s library wasn’t changed.", false),
            (.unfinished(backup, full), "The series were added, but the Kobo couldn’t finish saving its library.",
             "The Kobo is full. Keep the Kobo connected, and make some room on it if it’s full. Then choose Add Series to Kobo Library in the Books menu again. Espalier Books checks the library first. \(kept)", true),
            (.unchecked(full), "Espalier Books couldn’t check the Kobo’s library.",
             "The series may have been added. The Kobo is full. Keep the Kobo connected, and choose Add Series to Kobo Library in the Books menu again.", false),
            (.mismatch(backup), "The Kobo’s library didn’t read back as expected.", "Keep the Kobo connected, and go back to the backup. \(kept)", true),
        ]
        for (problem, title, detail, hasBackup) in problems {
            #expect(problem.title == title && problem.detail == detail)
            #expect((problem.backup != nil) == hasBackup)
        }
    }

    @Test func looksForABackupOnlyIfTheLibraryIsDamaged() {
        #expect(EspalierError.koboLibraryDamaged.plainReason == "The Kobo’s library looks damaged.")
        #expect(LibraryProblem.unfinished(backup, EspalierError.koboLibraryDamaged).detail.hasPrefix("The Kobo’s library looks damaged. Keep the Kobo connected"))
        for reason in [nil, DriveError(), EspalierError.koboReadOnly] as [(any Error)?] {
            let problem = LibraryProblem.nothingChanged(reason) {
                Issue.record("looked")
                return .init(newest: nil, unreadable: [])
            }
            #expect(problem.earlier == nil && !problem.detail.contains("backup"))
        }
    }

    /// Another Mac is no help if this one has a folder that nobody could look into.
    @Test func sendsNobodyToAnotherMacIfAFolderCannotBeOpened() {
        let search = BackupFolders.Search(newest: nil, unreadable: ["~/x"])
        let problem = LibraryProblem.nothingChanged(EspalierError.koboLibraryDamaged) { search }
        #expect(problem.detail == "The Kobo’s library wasn’t changed. It looks damaged. Espalier Books couldn’t open ~/x, so it can’t tell if you have backups. Check that folder’s permissions in Finder, then try again.")
        #expect(problem.earlier == nil)
    }

    /// What macOS says about its own errors is in the Mac's language, and for programmers.
    @Test func showsNothingRaw() {
        #expect(LibraryProblem.nothingChanged(DriveError()).detail
            == "The Kobo’s library wasn’t changed. Espalier Books couldn’t read or change the Kobo’s library.")
        #expect(DriveError().plainReason == "Espalier Books couldn’t read or change the Kobo’s library.")
        let raw: [any Error] = [POSIXError(.EIO), POSIXError(.EACCES), CocoaError(.fileReadNoPermission), URLError(.timedOut),
                                NSError(domain: "Raw", code: 7, userInfo: [NSLocalizedDescriptionKey: "Raw words"])]
        for error in raw {
            #expect(error.plainReason == "Something went wrong, and Espalier Books can’t say what. Try again.")
            #expect(LibraryProblem.nothingChanged(error).detail == "The Kobo’s library wasn’t changed. Something went wrong, and Espalier Books can’t say what.")
        }
        for error in [POSIXError(.ENOSPC), CocoaError(.fileWriteOutOfSpace)] as [any Error] {
            #expect(error.plainReason == "This Mac’s disk is full.")
            #expect(LibraryProblem.nothingChanged(error).detail == "The Kobo’s library wasn’t changed. This Mac’s disk is full.")
        }
        #expect(CancellationError().plainReason == "Stopped.")
        #expect(LibraryProblem.unpluggedBeforeWriting.plainReason.hasPrefix("The Kobo was unplugged"))
    }

    @Test func saysSoIfAFileCannotBeReadOrSaved() throws {
        let scratch = try Scratch(), file = scratch.file("new.epub")
        try Data("x".utf8).write(to: file)
        #expect(throws: EspalierError.unreadable) {
            try EPUB(url: scratch.file("missing.epub"))
        }
        #expect(throws: EspalierError.fileProblem("The copy couldn’t be saved in that folder. Try again, or choose another folder.")) {
            try CopySaver.save(file, to: scratch.file("missing/copy.epub"), protecting: [])
        }
        let book = try scratch.open(.epub2())
        #expect(throws: EspalierError.fileProblem("The new copy couldn’t be made. Check this Mac’s free space, then try again.")) {
            try book.write(applying: MetadataEdit(), to: scratch.file("missing/copy.epub"))
        }
    }

    @Test func saysSoIfThereIsNoRoomForACopy() throws {
        // Stands in for any small disk.
        let disk = try FakeKobo(megabytes: 40), file = disk.scratch.file("large.epub"), copy = disk.volume.appending(path: "copy.epub")
        try Data(count: 60 << 20).write(to: file)
        #expect(throws: EspalierError.fileProblem("There isn’t enough space for the copy. Make some room, or choose a folder on another disk.")) {
            try CopySaver.save(file, to: copy, protecting: [])
        }
        #expect(!FileManager.default.fileExists(atPath: copy.path), "no half a book")
    }

    @Test func aFileIsReadOnceWhenItIsAdded() {
        let words = "This file can’t be read. Check that you can open it, then remove it from the list and add it again."
        for error in [EspalierError.unreadable, CocoaError(.fileReadNoPermission), POSIXError(.EACCES)] as [any Error] {
            #expect(EspalierError.whileAdding(error).plainReason == words)
        }
        #expect(EspalierError.whileAdding(EspalierError.notAnEPUB) == .notAnEPUB)
        #expect(EspalierError.whileAdding(CocoaError(.fileWriteOutOfSpace)) == .macFull)
        #expect(EspalierError.unreadable.plainReason == "This file can’t be read. Try again.", "later, removing it would lose its edits")
    }

    @Test func saysWhyABookWasNotConverted() {
        #expect(EspalierError.conversionFailed(nil).plainReason == "This book couldn’t be converted to KEPUB. You can still save a copy as EPUB.")
        #expect(EspalierError.conversionFailed("it took too long.").plainReason == "This book couldn’t be converted to KEPUB: it took too long.")
    }

    @Test func twoKobosStopBooksAndTheLibraryInTheirOwnWords() {
        #expect(EspalierError.severalKobos.plainReason == "More than one Kobo is connected, so this book wasn’t copied. Eject all but the one you want to use, then copy it again.")
        #expect(EspalierError.severalKobosForLibrary.plainReason == "More than one Kobo is connected, so no library was changed. Eject all but the one you want to use, then try again.")
    }

    @Test func saysCopy() {
        #expect(EspalierError.koboDisconnected.plainReason == "The Kobo was unplugged before the copy finished. Connect it and copy the book again.")
        #expect(EspalierError.drm("Adobe").plainReason == "This book is protected by DRM (Adobe). Espalier Books can’t edit, convert or copy it.")
        let question = Question.replacing("A", isOneOfSeveral: false)
        #expect(question.title == "“A” is already on the Kobo." && question.cancel == "Skip" && question.repeats == nil)
    }

    @Test func readsAloudWhatIsOnlyShown() {
        #expect(Labels.Spoken.kobo("K", space: "8 GB") == "Kobo connected: K, 8 GB free" && Labels.Spoken.kobos(2) == "2 Kobos connected")
        #expect(Labels.Spoken.noKobo == "No Kobo connected" && Labels.Spoken.ejecting("K") == "Ejecting K")
        #expect(Labels.Spoken.blocked("Stick") == "Espalier Books can’t read Stick")
        #expect(Labels.Spoken.series("Oz", "2") == "Oz, number 2" && Labels.Spoken.series("Oz", "") == "Oz" && Labels.Spoken.series("", "") == "")
        #expect(Labels.Spoken.seriesNumber(of: "A") == "Series number of A")
        #expect(Labels.Spoken.cover(of: "A", isThere: true) == "Cover of A" && Labels.Spoken.cover(of: "A", isThere: false) == "No cover")
        #expect(Labels.Spoken.copying(0.426) == "Copying, 42 percent" && Labels.Spoken.copying(1.2) == "Copying, 100 percent")
        #expect(Labels.Spoken.failed("The reason.") == "Failed. The reason.")
        #expect(Labels.Spoken.inspectorWidth == "Inspector width" && Labels.Spoken.points(310) == "310 points")
    }

    @Test func countsBooks() {
        #expect(Labels.count(selected: 0, of: 0) == nil && Labels.count(selected: 0, of: 0, spoken: true) == nil)
        #expect(Labels.count(selected: 0, of: 1) == "1 book" && Labels.count(selected: 0, of: 5) == "5 books")
        #expect(Labels.count(selected: 2, of: 5) == "2 of 5 selected" && Labels.count(selected: 2, of: 5, spoken: true) == "2 of 5 books selected")
        #expect(Labels.copy(1, hasKobo: true, hasSeveralKobos: false) == "Copy this book to the Kobo (⌘↩)")
        #expect(Labels.copy(3, hasKobo: true, hasSeveralKobos: false) == "Copy 3 books to the Kobo (⌘↩)")
        #expect(Labels.copy(3, hasKobo: false, hasSeveralKobos: true) == "Eject all but one Kobo first")
        #expect(Labels.copy(3, hasKobo: false, hasSeveralKobos: false) == "Connect a Kobo first")
        #expect(Labels.progress("Saving", 1, of: 1) == "Saving…" && Labels.progress("Copying", 2, of: 6) == "Copying 2 of 6…")
        #expect(Labels.blocked("Stick") == "macOS is keeping Espalier Books out of “Stick”. If that’s your Kobo, allow Removable Volumes for Espalier Books in Privacy & Security › Files & Folders.")
        #expect(Labels.renamed(1) == "The Kobo renamed a book, so it doesn’t show it. Fix gives the book its name back and adds series to the Kobo’s library.")
        #expect(Labels.renamed(2) == "The Kobo renamed 2 books, so it doesn’t show them. Fix gives them their names back and adds series to the Kobo’s library.")
    }
}
