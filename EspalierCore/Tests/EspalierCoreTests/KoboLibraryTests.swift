@testable import EspalierCore
import Foundation
import Testing

/// A fake Kobo with a small library database, or a copy of a real one.
///
/// One at a time: SQLite tells open files apart by their drive's number, and a new fake Kobo can get the number of one that
/// was just unplugged by another test.
@Suite(.serialized) struct KoboLibraryTests {
    let fake: FakeKobo

    init() throws { fake = try FakeKobo() }

    var database: URL { fake.volume.appending(path: ".kobo/KoboReader.sqlite") }
    var support: URL { fake.scratch.file("support") }
    var folders: BackupFolders { BackupFolders(support: support, home: fake.scratch.url) }
    var backups: URL { folders.current }
    var work: WorkFolders { WorkFolders(in: fake.scratch.file("work"), name: "test") }

    func library(_ reached: @escaping @Sendable (KoboLibrary.Step) throws -> Void = { _ in }) throws -> KoboLibrary {
        var library = KoboLibrary(kobo: try fake.kobo, backups: folders, work: work, scan: { [fake] in fake.findings })
        library.tested = [KoboVersions(software: "4.38.23171", library: "100")]
        library.reached = reached
        return library
    }

    /// Puts a book with this series in the Espalier folder.
    func put(_ name: String, series: String?, number: String = "") throws {
        let edited = try fake.scratch.edit(.epub2()) { edit in
            edit.series = series ?? ""
            edit.seriesNumber = series == nil ? "" : number
        }.epub.url
        try fake.sender.send(edited, as: name, replacing: true)
    }

    func makeDatabase(_ rows: [String], columns: String = "Series TEXT, SeriesNumber TEXT, SeriesNumberFloat REAL, SeriesID TEXT",
                      journal: String = "WAL") throws {
        for ending in ["", "-wal", "-journal"] { unlink(database.path + ending) }
        FileManager.default.createFile(atPath: database.path, contents: nil)
        let db = try Database(database, on: .kobo)
        for sql in ["PRAGMA locking_mode = EXCLUSIVE", "PRAGMA journal_mode = \(journal)",
                    "CREATE TABLE DbVersion (version TEXT)", "INSERT INTO DbVersion VALUES ('100')",
                    "CREATE TABLE content (ContentID TEXT NOT NULL, ContentType TEXT NOT NULL, Title TEXT, ReadStatus INTEGER, \(columns), PRIMARY KEY (ContentID))"]
            + rows.map({ "INSERT INTO content VALUES \($0)" }) { _ = try db.rows(sql) }
        db.close()
    }

    /// Looks at a copy, so that the test itself never touches the database on the fake Kobo.
    private func copy() throws -> Database {
        let local = fake.scratch.file("\(UUID().uuidString).sqlite")
        try FileManager.default.copyItem(at: database, to: local)
        #expect(!FileManager.default.fileExists(atPath: database.path + "-wal"))
        return try Database(local, on: .mac)
    }

    func dump() throws -> [[String?]] {
        let db = try copy()
        defer { db.close() }
        return try db.rows("SELECT * FROM content ORDER BY ContentID")
    }

    let id = "file:///mnt/onboard/\(Kobo.folderName)/"

    @Test func addsOnlyTheSeriesOfItsOwnBooks() throws {
        try put("A - Été.kepub.epub", series: "L'Œuvre", number: "2.5")
        try put("B - Store.kepub.epub", series: "Shared", number: "2")
        try put("C - New.kepub.epub", series: "Later", number: "1")
        try put("D - Plain.kepub.epub", series: nil)
        try put("E - Unnumbered.kepub.epub", series: "Loose")
        try makeDatabase([
            "('\(id)A - Été.kepub.epub', '6', 'Été', 1, NULL, NULL, 0.0, NULL)",
            "('\(id)A - Été.kepub.epub!!chapter1', '9', 'Chapter', 0, NULL, NULL, NULL, NULL)",
            "('\(id)B - Store.kepub.epub', '6', 'Store', 2, NULL, NULL, 0.0, NULL)",
            "('\(id)D - Plain.kepub.epub', '6', 'Plain', 0, 'Mine', '7', 7.0, 'Mine')",
            "('\(id)E - Unnumbered.kepub.epub', '6', 'Loose', 0, NULL, NULL, 0.0, NULL)",
            "('file:///mnt/onboard/Other/A - Été.kepub.epub', '6', 'Other', 0, NULL, NULL, 0.0, NULL)",
            "('guid-1', '6', 'Bought', 1, 'Shared', '1', 1.0, 'guid-series')",
        ])
        let before = try dump(), original = try Data(contentsOf: database)
        let books = try fake.files(in: Kobo.folderName)

        let outcome = try library().addSeries()
        #expect(outcome.updated == 3 && outcome.unchanged == 0 && outcome.notFound == ["C - New.kepub.epub"])
        try expectSame(Data(contentsOf: #require(outcome.backup)), original)

        var expected = before
        for (index, row) in before.enumerated() {
            switch row[0] {
            case id + "A - Été.kepub.epub": expected[index][4...7] = ["L'Œuvre", "2.5", "2.5", "L'Œuvre"]
            case id + "B - Store.kepub.epub": expected[index][4...7] = ["Shared", "2", "2.0", "guid-series"]
            case id + "E - Unnumbered.kepub.epub": expected[index][4...7] = ["Loose", nil, "0.0", "Loose"]
            default: break
            }
        }
        try expectSame(dump(), expected)
        #expect(try fake.files(in: Kobo.folderName) == books)
        #expect(Set(try fake.files(in: ".kobo").keys) == ["version", "KoboReader.sqlite"])

        // A second time there's nothing to write, so the file and the backups stay as they are.
        let after = try Data(contentsOf: database)
        let again = try library().addSeries()
        #expect(again.updated == 0 && again.unchanged == 3 && again.backup == nil)
        try expectSame(Data(contentsOf: database), after)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).count == 1)
    }

    @Test func leavesUnknownOrDamagedLibrariesAlone() throws {
        try put("A.kepub.epub", series: "S", number: "1")
        let garbage = try Data(contentsOf: database)
        let damaged = try #require(#expect(throws: LibraryProblem.self) { try library().addSeries() })
        #expect(damaged.plainReason == "The series couldn’t be added. The Kobo’s library wasn’t changed. It looks damaged. Espalier Books couldn’t find a backup of this Kobo’s library on this Mac. If you added series to this Kobo on another Mac, look for a backup there.")
        #expect(damaged.earlier == nil)
        try expectSame(Data(contentsOf: database), garbage)

        try makeDatabase(["('\(id)A.kepub.epub', '6', 'A', 0, NULL)"], columns: "Series TEXT")
        let old = try Data(contentsOf: database)
        #expect(throws: LibraryProblem.self) { try library().addSeries() }
        try expectSame(Data(contentsOf: database), old)

        try FileManager.default.removeItem(at: database)
        #expect(throws: LibraryProblem.self) { try library().addSeries() }
        #expect(!FileManager.default.fileExists(atPath: database.path))
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).isEmpty)
    }

    /// The way out of a library that a cut-off write has damaged is the backup from before that write.
    @Test func namesTheEarlierBackupIfTheLibraryIsDamaged() throws {
        try put("A.kepub.epub", series: "S", number: "1")
        try makeDatabase(["('\(id)A.kepub.epub', '6', 'A', 0, NULL, NULL, 0.0, NULL)"])
        let backup = try #require(try library().addSeries().backup)
        // A newer one from another Kobo changes nothing.
        try makeBackupOfAnotherKobo()
        let garbage = Data("not a database any more".utf8)
        try garbage.write(to: database)
        let damaged = try #require(#expect(throws: LibraryProblem.self) { try library().addSeries() })
        #expect(damaged.plainReason == "The series couldn’t be added. The Kobo’s library wasn’t changed. It looks damaged. There’s a backup of a Kobo’s library on this Mac. If it’s from this Kobo, you may be able to go back to it. To see the steps, choose How to Go Back.")
        #expect(damaged.backup == nil && damaged.earlier?.path == backup.deletingLastPathComponent().path)
        try expectSame(Data(contentsOf: database), garbage)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).count == 2)
    }

    @Test func doesNotOfferAnotherKobosBackup() throws {
        try put("A.kepub.epub", series: "S", number: "1")
        try Data("not a database any more".utf8).write(to: database)
        try makeBackupOfAnotherKobo()
        let damaged = try #require(#expect(throws: LibraryProblem.self) { try library().addSeries() })
        #expect(damaged.earlier == nil && damaged.detail.contains("couldn’t find a backup of this Kobo’s library on this Mac"))
    }

    private func makeBackupOfAnotherKobo() throws {
        let other = backups.appending(path: "2099-01-01 09.00.00 Kobo 1234 AB12")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("another library".utf8).write(to: other.appending(path: KoboBackup.libraryName))
    }

    @Test func undoesEverythingIfOneBookFails() throws {
        try put("A.kepub.epub", series: "S", number: "1")
        try put("B.kepub.epub", series: "S", number: "2")
        try makeDatabase(["('\(id)A.kepub.epub', '6', 'A', 0, NULL, NULL, 0.0, NULL)", "('\(id)B.kepub.epub', '6', 'B', 0, NULL, NULL, 0.0, NULL)"])
        let db = try Database(database, on: .kobo)
        _ = try db.rows("PRAGMA locking_mode = EXCLUSIVE")
        _ = try db.rows("CREATE TRIGGER stop BEFORE UPDATE ON content WHEN NEW.SeriesNumber = '2' BEGIN SELECT RAISE(ABORT, 'no'); END")
        db.close()
        let before = try dump()
        let error = #expect(throws: LibraryProblem.self) { try library().addSeries() }
        #expect(try #require(error).plainReason.hasPrefix("The series couldn’t be added. The Kobo’s library wasn’t changed."))
        try expectSame(dump(), before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).count == 1)
    }

    @Test func includesChangesTheKoboHadNotMergedYet() throws {
        try put("A.kepub.epub", series: "S", number: "1")
        try makeDatabase([])
        // Copy the files while a connection is still open, which leaves its last change in the log.
        let local = fake.scratch.file("open.sqlite")
        try FileManager.default.copyItem(at: database, to: local)
        let db = try Database(local, on: .mac)
        _ = try db.rows("PRAGMA wal_autocheckpoint = 0")
        _ = try db.rows("INSERT INTO content VALUES ('\(id)A.kepub.epub', '6', 'A', 0, NULL, NULL, 0.0, NULL)")
        try FileManager.default.removeItem(at: database)
        try FileManager.default.copyItem(at: local, to: database)
        try FileManager.default.copyItem(atPath: local.path + "-wal", toPath: database.path + "-wal")
        db.close()
        #expect(try library().addSeries().updated == 1)
        #expect(try dump().first?[4] == "S")
    }

    @Test func restoresBooksTheKoboRenamed() throws {
        let folder = fake.folder
        func rename(_ name: String, _ new: String) throws {
            try FileManager.default.moveItem(at: folder.appending(path: name), to: folder.appending(path: new))
        }
        let original = try fake.scratch.open(.epub2())
        let name = try fake.sender.place(for: original.identity, named: FileNaming.name(for: original.metadata, format: .kepub)).name
        try put(name, series: "S", number: "1")
        let book = try Data(contentsOf: folder.appending(path: name))
        try rename(name, "FSCK0000.000")
        // The bar with Fix is only for what Fix can do: not for a file that isn't a book, nor twice for the same book.
        try Data("not a book".utf8).write(to: folder.appending(path: "FSCK0000.001"))
        try book.write(to: folder.appending(path: "FSCK0000.003"))
        try makeDatabase([])
        #expect(KoboLibrary.renamedBooks(on: try fake.kobo) == ["FSCK0000.000"])
        #expect(unlink(folder.appending(path: "FSCK0000.003").path) == 0)

        let outcome = try library().addSeries()
        #expect(outcome.restored == 1 && outcome.notFound == [name])
        #expect(KoboLibrary.renamedBooks(on: try fake.kobo).isEmpty, "what's left can't be fixed")
        #expect(try fake.files(in: Kobo.folderName) == [name: book, "FSCK0000.001": Data("not a book".utf8)])

        // A book that is there again isn't replaced.
        try FileManager.default.copyItem(at: folder.appending(path: name), to: folder.appending(path: "FSCK0000.002"))
        #expect(KoboLibrary.renamedBooks(on: try fake.kobo).isEmpty)
        #expect(try library().addSeries().restored == 0)
        #expect(try fake.files(in: Kobo.folderName).count == 3)
    }

    @Test func reportsAMissingKobo() throws {
        let library = try library()
        try fake.unplug()
        #expect(throws: LibraryProblem.unpluggedBeforeWriting) { try library.addSeries() }
    }

    /// Runs on a copy of a real library: ESPALIER_KOBO_DB=/path/to/copy.sqlite swift test --filter realLibrary
    /// It needs books in the Espalier folder, or in the one you name with ESPALIER_KOBO_FOLDER.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ESPALIER_KOBO_DB"] != nil)) func realLibrary() throws {
        try FileManager.default.removeItem(at: database)
        try FileManager.default.copyItem(atPath: ProcessInfo.processInfo.environment["ESPALIER_KOBO_DB"]!, toPath: database.path)
        if let other = ProcessInfo.processInfo.environment["ESPALIER_KOBO_FOLDER"] {
            // Books that the library lists in that folder move to the app's own, only on the fake Kobo.
            try #require(other.wholeMatch(of: /[A-Za-z0-9 -]+/) != nil, "letters, digits, spaces and hyphens only")
            let old = "file:///mnt/onboard/\(other)/"
            let db = try Database(database, on: .kobo)
            defer { db.close() }
            _ = try db.rows("PRAGMA locking_mode = EXCLUSIVE")
            _ = try db.rows("UPDATE content SET ContentID = replace(ContentID, '\(old)', '\(id)') WHERE ContentID LIKE '\(old)%'")
        }
        func everything() throws -> [String: [[String?]]] {
            let db = try copy()
            defer { db.close() }
            let tables = try db.rows("SELECT name FROM sqlite_master WHERE type = 'table'").map { $0[0]! }
            return try Dictionary(uniqueKeysWithValues: tables.map { ($0, try db.rows("SELECT * FROM \"\($0)\"")) })
        }
        var before = try everything()
        let names = before["content"]!.compactMap { row in row.compactMap { $0 }.first { $0.hasPrefix(id) && $0.hasSuffix(".epub") } }
        for (index, name) in Set(names).sorted().enumerated() {
            try put(String(name.dropFirst(id.count)), series: "Espalier Test", number: "\(index + 1)")
        }
        var real = try library()
        real.tested = [KoboVersions(software: "4.38.23171", library: "174")]
        let outcome = try real.addSeries()
        #expect(outcome.updated == Set(names).count && outcome.updated > 0 && outcome.notFound.isEmpty)
        var after = try everything()
        let old = before.removeValue(forKey: "content")!, new = after.removeValue(forKey: "content")!
        expectSame(before, after)
        #expect(old.count == new.count)
        let changed = zip(old, new).filter { $0 != $1 }
        #expect(changed.count == outcome.updated)
        #expect(changed.allSatisfy { a, b in zip(a, b).count { $0 != $1 } <= 4 })
        print("REAL tables:", before.count + 1, "content rows:", old.count, "changed rows:", changed.count)
    }
}
