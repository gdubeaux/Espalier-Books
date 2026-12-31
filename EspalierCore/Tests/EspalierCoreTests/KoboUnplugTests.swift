@testable import EspalierCore
import Foundation
import SQLite3
import Testing

/// What happens to the library, and what Espalier says, if adding series is cut off.
extension KoboLibraryTests {
    private static let steps: [KoboLibrary.Step] = [
        .looking, .readBook(0), .readBook(1), .copying, .backedUp, .named, .begun, .updated(1), .committing, .committed, .written,
    ]
    /// Kobos use WAL. In the other mode, SQLite makes and removes its journal at different moments.
    private static let cuts = steps.map { (step: $0, journal: "WAL") } + steps[6...9].map { (step: $0, journal: "DELETE") }

    /// Two books of ours that need a series, and other rows that must stay as they are.
    func makeLibrary(journal: String = "WAL") throws {
        if names(in: try fake.kobo.booksFolder).isEmpty {
            try put("A.kepub.epub", series: "Été", number: "1")
            try put("B.kepub.epub", series: "Été", number: "2")
        }
        try makeDatabase([
            "('\(id)A.kepub.epub', '6', 'A', 1, NULL, NULL, 0.0, NULL)", "('\(id)B.kepub.epub', '6', 'B', 0, NULL, NULL, 0.0, NULL)",
            "('\(id)A.kepub.epub!!chapter1', '9', 'Chapter', 0, NULL, NULL, NULL, NULL)",
            "('guid-1', '6', 'Bought', 2, 'Other', '1', 1.0, 'guid-series')",
        ], journal: journal)
    }

    /// The rows the Kobo would find, with what a cut-off write left behind. Looks at a copy, and checks that it's whole.
    private func rows(in database: URL) throws -> [[String?]] {
        let copy = fake.scratch.file("\(UUID().uuidString).sqlite")
        for ending in ["", "-wal", "-journal"] where FileManager.default.fileExists(atPath: database.path + ending) {
            try FileManager.default.copyItem(atPath: database.path + ending, toPath: copy.path + ending)
        }
        let db = try Database(copy, on: .mac)
        defer { db.close() }
        #expect(try db.rows("PRAGMA integrity_check") == [["ok"]])
        return try db.rows("SELECT * FROM content ORDER BY ContentID")
    }

    private func withSeries(_ rows: [[String?]]) -> [[String?]] {
        rows.map { row in
            guard row[1] == "6", let number = ["A": "1", "B": "2"][row[2]] else { return row }
            return row[..<4] + ["Été", number, number + ".0", "Été"]
        }
    }

    private func names(in folder: URL) -> [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }

    /// Cuts off the change at each step, and checks what Espalier says, the library, the backup, and that a second try works.
    /// `cut` leaves the Kobo connected again.
    private func cutOffAtEachStep(_ cut: @escaping @Sendable (FakeKobo) throws -> Void, thenConnect connect: () throws -> Void = {}) throws {
        for (index, (step, journal)) in Self.cuts.enumerated() {
            try makeLibrary(journal: journal)
            let before = try rows(in: database), place = Comment(rawValue: "\(step), \(journal)")
            let folders = BackupFolders(support: fake.scratch.file("support-\(index)"), home: fake.scratch.url), backups = folders.current
            var library = KoboLibrary(kobo: try fake.kobo, backups: folders, work: work, scan: { [fake] in fake.findings })
            library.tested = [KoboVersions(software: "4.38.23171", library: "100")]
            library.reached = { [fake] in if $0 == step { try cut(fake) } }
            let problem = try #require(#expect(throws: LibraryProblem.self, place) { try library.addSeries() }, place)
            try connect()

            #expect(!problem.detail.contains("copy the book"), "nothing about copying a book")
            #expect(problem.detail.contains("choose Add Series to Kobo Library in the Books menu"), place)
            let now = try rows(in: database), kept = names(in: backups)
            let isWhole = now == before || now == withSeries(before)
            #expect(isWhole, "all the series or none, and nothing else: \(place)")
            switch step {
            case .looking, .readBook, .copying, .backedUp, .named:
                #expect(problem == .unpluggedBeforeWriting, place)
                expectSame(now, before, place)
                #expect(kept.isEmpty, place)
            default:
                let isWritten = step == .written, backup = try #require(problem.backup, place)
                #expect(problem == (isWritten ? .unpluggedBeforeCheck(backup) : .unpluggedWhileWriting(backup)), place)
                #expect(problem.detail.contains("The backup Espalier Books made just before the change is on this Mac: “KOBOEREADER”, \(backup.time)."))
                expectSame(now, isWritten || step == .committed ? withSeries(before) : before, place)
                #expect(kept == [backup.folder.lastPathComponent], place)
                #expect(Set(names(in: backup.folder)) == ["KoboReader.sqlite", KoboBackup.noteName], place)
                try expectSame(rows(in: backup.library), before, place)
            }

            library.reached = { _ in }
            let outcome = try library.addSeries()
            #expect(outcome.updated + outcome.unchanged == 2, place)
            try expectSame(rows(in: database), withSeries(before), place)
        }
    }

    @Test func survivesBeingUnplugged() throws {
        // The worst place for a file meant for the Kobo: the same path, now on the Mac.
        let leftover = fake.volume.appending(path: ".kobo")
        try cutOffAtEachStep { fake in
            try fake.unplug()
            try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: true)
        } thenConnect: {
            #expect(Kobo.isDirectory(leftover) && names(in: leftover).isEmpty)
            try fake.attach()
        }
    }

    /// macOS often gives the Kobo the same path and numbers again, but it's another connection.
    @Test func noticesAQuickReconnect() throws {
        try cutOffAtEachStep { fake in
            try fake.unplug()
            try fake.attach()
        }
    }

    /// A drive that goes away stops working a moment before macOS says so.
    @Test func waitsForMacOSToNoticeAnUnplug() throws {
        try makeLibrary()
        var library = try library { [fake] in
            guard $0 == .written else { return }
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) { try? fake.unplug() }
            throw DriveError()
        }
        library.patience = 60
        let problem = try #require(#expect(throws: LibraryProblem.self) { try library.addSeries() })
        #expect(problem == .unpluggedBeforeCheck(try #require(problem.backup)))
    }

    /// Books are read from the Kobo in many small steps, so this unplugs it at an arbitrary one, a few times.
    @Test func survivesAnUnplugWhileReadingABook() async throws {
        var large = FakeBook.epub2()
        for index in 0..<4000 { large.files.append(("OEBPS/text/page-\(index).xhtml", Data("x".utf8))) }
        let book = fake.scratch.file("large.epub")
        try large.write(to: book)
        try fake.sender.send(book, as: "Large.kepub.epub")
        let onKobo = fake.folder.appending(path: "Large.kepub.epub")
        #expect(try EPUB(url: onKobo).metadata.authors == "Albert Camus")
        for delay in [0, 0.05, 0.12] {
            let (reads, hasRead) = AsyncStream.makeStream(of: Void.self)
            let reader = Task.detached {
                while (try? EPUB(url: onKobo)) != nil { hasRead.yield() }
                hasRead.finish()
            }
            // However slow this Mac is, it's unplugged only after one whole read, during a later one.
            var first = reads.makeAsyncIterator()
            #expect(await first.next() != nil)
            try await Task.sleep(for: .seconds(delay))
            try fake.unplug()
            await reader.value
            try fake.attach()
        }
    }

    /// The Kobo's own change was cut off earlier. What the library was before it is in a second file.
    @Test func backsUpAHalfWrittenLibraryWhole() throws {
        try makeLibrary(journal: "DELETE")
        let half = fake.scratch.file("half.sqlite")
        try FileManager.default.copyItem(at: database, to: half)
        let before = try rows(in: half)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        #expect(sqlite3_open(half.path, &db) == SQLITE_OK)
        #expect(sqlite3_exec(db, "BEGIN; UPDATE content SET Title = 'Half'", nil, nil, nil) == SQLITE_OK)
        // Writes to the file, which SQLite also does by itself during a large change.
        #expect(sqlite3_db_cacheflush(db) == SQLITE_OK)
        unlink(database.path)
        for ending in ["", "-journal"] { try FileManager.default.copyItem(atPath: half.path + ending, toPath: database.path + ending) }

        let backup = try #require(try library().addSeries().backup)
        try expectSame(rows(in: backup), before)
        try expectSame(rows(in: database), withSeries(before))
    }

    // MARK: Still connected

    @Test func saysSoIfTheKoboCannotFinish() throws {
        try makeLibrary()
        let before = try rows(in: database)
        let library = try library { if $0 == .committed { throw EspalierError.koboLibrary("The Kobo is full.") } }
        let problem = try #require(#expect(throws: LibraryProblem.self) { try library.addSeries() })
        #expect(problem == .unfinished(try #require(problem.backup), EspalierError.koboLibrary("The Kobo is full.")))
        #expect(problem.detail.hasPrefix("The Kobo is full. Keep the Kobo connected"))
        try expectSame(rows(in: database), withSeries(before))
        #expect(names(in: backups).count == 1)
    }

    @Test func saysSoIfOnlyTheCheckFails() throws {
        try makeLibrary()
        var library = try library { if $0 == .written { throw CocoaError(.fileWriteOutOfSpace) } }
        library.patience = 0.2
        let problem = try #require(#expect(throws: LibraryProblem.self) { try library.addSeries() })
        #expect(problem == .unchecked(EspalierError.macFull))
        #expect(problem.detail == "The series may have been added. This Mac’s disk is full. Keep the Kobo connected, and choose Add Series to Kobo Library in the Books menu again.")
    }

    /// The drive lost what was written, while the Mac still remembers it as fine.
    @Test func findsDamageOnTheKoboItself() throws {
        try makeLibrary()
        let library = try library { [fake] in if $0 == .written { try fake.damage("Été") } }
        let problem = try #require(#expect(throws: LibraryProblem.self) { try library.addSeries() })
        #expect(problem == .mismatch(try #require(problem.backup)))
        #expect(problem.detail.hasPrefix("Keep the Kobo connected, and go back to the backup. The backup Espalier Books made just before"))
    }

    /// Whatever little space is left, the library is whole and the message is true.
    @Test func tellsTheTruthOnAFullKobo() throws {
        let long = String(repeating: "A very long series name, ", count: 40) + "the end"
        try put("A.kepub.epub", series: long, number: "1")
        for index in 0..<120 {
            try FileManager.default.copyItem(at: fake.folder.appending(path: "A.kepub.epub"),
                                             to: fake.folder.appending(path: "\(index).kepub.epub"))
        }
        try makeDatabase((0..<120).map { "('\(id)\($0).kepub.epub', '6', 'Book', 0, NULL, NULL, 0.0, NULL)" })
        let pristine = try Data(contentsOf: database), before = try rows(in: database)
        let filler = fake.volume.appending(path: "filler.bin")
        for spare in [0, 64, 160, 256, 400, 700] {
            try pristine.write(to: database)
            let space = Int(try #require(Kobo.freeSpace(of: fake.volume))) - spare << 10
            #expect(FileManager.default.createFile(atPath: filler.path, contents: Data(count: space)))
            do {
                _ = try library().addSeries()
                #expect(try rows(in: database).filter { $0[4] == long }.count == 120)
            } catch let problem as LibraryProblem where problem.backup != nil {
                #expect(problem == .unfinished(try #require(problem.backup), EspalierError.koboLibrary("The Kobo is full.")))
                #expect(try rows(in: database).filter { $0[4] == long }.count == 120)
            } catch {
                #expect(error.plainReason.hasPrefix("The series couldn’t be added. The Kobo’s library wasn’t changed."))
                try expectSame(rows(in: database), before)
            }
            for ending in ["", "-wal"] { unlink(database.path + ending) }
            unlink(filler.path)
        }
    }

    // MARK: Backups

    @Test func eachBackupSaysWhoseItIsAndHowToGoBack() throws {
        try makeLibrary()
        try Data("N418123456789,4.9.77,4.38.23171,4.9.77,4.9.77,00000000-0000-0000-0000-000000000390".utf8)
            .write(to: fake.volume.appending(path: ".kobo/version"))
        let before = try rows(in: database)
        let folder = try #require(try library().addSeries().backup).deletingLastPathComponent()
        #expect(folders.search(for: []).newest?.path == folder.path)
        let note = try String(contentsOf: folder.appending(path: KoboBackup.noteName), encoding: .utf8)
        for line in ["Kobo: KOBOEREADER", "Serial number: ends in 6789", "Kobo software: 4.38.23171", "Library version: 100"] {
            #expect(note.split(separator: "\n").contains(Substring(line)))
        }
        #expect(!note.contains("N4181"), "not the whole serial number")

        // The steps in the note: remove what's next to the library, then copy the backup over it.
        try Data("left behind".utf8).write(to: URL(filePath: database.path + "-wal"))
        let names = try FileManager.default.contentsOfDirectory(atPath: fake.volume.path + "/.kobo")
        for name in names where name.hasPrefix("KoboReader.sqlite") { unlink(fake.volume.path + "/.kobo/" + name) }
        try FileManager.default.copyItem(at: folder.appending(path: "KoboReader.sqlite"), to: database)
        try expectSame(rows(in: database), before)
        #expect(try library().addSeries().updated == 2)
    }

    /// The seven steps in Help and in the note, with files as Finder would copy and delete them.
    @Test(arguments: ["WAL", "DELETE"]) func theStepsInHelpGoBack(journal: String) throws {
        try makeLibrary(journal: journal)
        let before = try rows(in: database)
        let backup = try #require(try library().addSeries().backup)
        try expectSame(rows(in: database), withSeries(before))

        // Later the Kobo itself changes its library and is cut off, so a part of that is in a second file.
        let used = fake.scratch.file("used.sqlite"), change = "UPDATE content SET ReadStatus = 2"
        try FileManager.default.copyItem(at: database, to: used)
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        #expect(sqlite3_open(used.path, &db) == SQLITE_OK)
        #expect(sqlite3_exec(db, "PRAGMA journal_mode = \(journal); \(journal == "WAL" ? change : "BEGIN; \(change)")", nil, nil, nil) == SQLITE_OK)
        if journal == "DELETE" { #expect(sqlite3_db_cacheflush(db) == SQLITE_OK) }
        unlink(database.path)
        for ending in ["", "-wal", "-shm", "-journal"] where FileManager.default.fileExists(atPath: used.path + ending) {
            try FileManager.default.copyItem(atPath: used.path + ending, toPath: database.path + ending)
        }

        // 1 and 2: the backup from just before the change, and this Kobo's.
        let folder = backup.deletingLastPathComponent(), ending = try #require(Kobo.serialEnding(of: fake.volume))
        #expect(folders.search(for: []).newest?.path == folder.path && folder.lastPathComponent.contains(" Kobo \(ending) "))
        // 3 and 4: everything that belongs to the library goes to a new folder on the Mac first.
        let hidden = database.deletingLastPathComponent(), aside = fake.scratch.file("aside")
        let library = names(in: hidden).filter { $0 == "KoboReader.sqlite" || $0.hasPrefix("KoboReader.sqlite-") }
        #expect(library.count > 1)
        try FileManager.default.createDirectory(at: aside, withIntermediateDirectories: false)
        for name in library { try FileManager.default.copyItem(at: hidden.appending(path: name), to: aside.appending(path: name)) }
        // 5 and 6
        for name in library where name != "KoboReader.sqlite" { try FileManager.default.removeItem(at: hidden.appending(path: name)) }
        try FileManager.default.removeItem(at: database)
        try FileManager.default.copyItem(at: folder.appending(path: "KoboReader.sqlite"), to: database)
        // 7
        try fake.unplug()
        try fake.attach()

        #expect(names(in: hidden).filter { $0.hasPrefix("KoboReader.sqlite") } == ["KoboReader.sqlite"])
        try expectSame(rows(in: database), before)
        // What was put aside is whole too, and could go back.
        let kept = withSeries(before).map { row in journal == "WAL" ? Array(row[..<3] + ["2"] + row[4...]) : row }
        try expectSame(rows(in: aside.appending(path: "KoboReader.sqlite")), kept)
        #expect(try self.library().addSeries().updated == 2)
    }

    @Test func aMissingNoteChangesNothing() throws {
        try makeLibrary()
        try FileManager.default.removeItem(at: fake.volume.appending(path: ".kobo/version"))
        #expect(Kobo.serialEnding(of: fake.volume) == nil)
        let library = try library { [backups] in
            // A folder where the note should go, so it can't be written.
            guard $0 == .copying else { return }
            let name = try #require(try FileManager.default.contentsOfDirectory(atPath: backups.path).first)
            try FileManager.default.createDirectory(at: backups.appending(path: "\(name)/\(KoboBackup.noteName)"), withIntermediateDirectories: true)
        }
        let outcome = try library.addSeries(accepting: untested(nil))
        #expect(outcome.updated == 2 && outcome.backup != nil)
    }

    /// Two Kobos take turns, and there are backups that don't say which Kobo they are from.
    @Test func keepsTheLastTenBackupsOfEachKobo() throws {
        // Some are from a clock that was ahead.
        func old(_ kobo: String) -> [String] {
            (10..<18).map { "2026-10-\($0) 09.00.00 \(kobo)AB12" } + (10..<20).map { "2099-01-\($0) 09.00.00 \(kobo)AB12" }
        }
        let first = old("Kobo 0000 "), second = old("Kobo 6789 ")
        var others = old("") + ["my own copy", "2026-10-10 09.00.00 Kobo 0000 AB12 to keep"]
        for name in first + second + others { try makeBackup(name, in: backups) }
        // Not whole, so neither counted nor deleted.
        let empty = "2026-10-01 09.00.00 Kobo 0000 AB12"
        try FileManager.default.createDirectory(at: backups.appending(path: empty), withIntermediateDirectories: false)
        others.append(empty)
        func backUp() throws -> String {
            try makeLibrary()
            return try #require(try library().addSeries(accepting: untested(nil)).backup).deletingLastPathComponent().lastPathComponent
        }

        others.append(try backUp())
        #expect(others.last!.contains(" Kobo 0000 "))
        #expect(Set(names(in: backups)) == Set(first.suffix(10) + second + others))

        let version = fake.volume.appending(path: ".kobo/version")
        try Data("N418123456789,4.9.77,4.38.23171,4.9.77".utf8).write(to: version)
        others.append(try backUp())
        #expect(others.last!.contains(" Kobo 6789 "))
        #expect(Set(names(in: backups)) == Set(first.suffix(10) + second.suffix(10) + others))

        // A Kobo that doesn't say which one it is.
        try FileManager.default.removeItem(at: version)
        others.append(try backUp())
        #expect(!others.last!.contains("Kobo"))
        #expect(Set(names(in: backups)) == Set(first.suffix(10) + second.suffix(10) + others))
    }
}
