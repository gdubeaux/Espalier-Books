@testable import EspalierCore
import Foundation
import SQLite3
import Testing

/// The check after a write, and what a full disk is called.
extension KoboLibraryTests {
    /// Makes a change of its own once the series are written.
    private func addSeries(thenRun sql: String) throws -> KoboLibrary.Outcome {
        try library { [database] step in
            guard step == .written else { return }
            let db = try Database(database, on: .kobo)
            defer { db.close() }
            _ = try db.rows("PRAGMA locking_mode = EXCLUSIVE")
            _ = try db.rows(sql)
        }.addSeries()
    }

    @Test func findsAnyOtherDifference() throws {
        let bought = "ContentID = 'guid-1'", own = "ContentID = '\(id)A.kepub.epub'"
        let planted = [
            "UPDATE content SET ReadStatus = 1 WHERE \(bought)", "UPDATE content SET Series = 'Changed' WHERE \(bought)",
            "UPDATE content SET ReadStatus = 2 WHERE \(own)", "UPDATE content SET Title = 'a' WHERE \(own)", "UPDATE content SET Title = NULL WHERE \(own)",
            "UPDATE content SET SeriesID = 'Changed' WHERE \(own)", "UPDATE content SET SeriesNumberFloat = 7 WHERE \(own)",
            "DELETE FROM content WHERE ContentType = '9'", "INSERT INTO content VALUES ('new', '6', 'N', 0, NULL, NULL, NULL, NULL)",
            "UPDATE DbVersion SET version = '101'", "UPDATE Highlight SET Text = 'other'",
            "CREATE TABLE Extra (a)", "CREATE INDEX extra ON content (Title)", "DROP TABLE Highlight",
            "CREATE TRIGGER extra AFTER UPDATE ON content BEGIN SELECT 1; END",
        ]
        func start() throws {
            try makeLibrary()
            let db = try Database(database, on: .kobo)
            defer { db.close() }
            _ = try db.rows("PRAGMA locking_mode = EXCLUSIVE")
            _ = try db.rows("CREATE TABLE Highlight (Text TEXT, Data BLOB, Place REAL)")
            _ = try db.rows("INSERT INTO Highlight VALUES ('mine', x'00FF', 0.5), (NULL, NULL, NULL)")
        }
        for sql in planted {
            try start()
            let problem = try #require(#expect(throws: LibraryProblem.self, Comment(rawValue: sql)) { try addSeries(thenRun: sql) })
            #expect(problem == .mismatch(try #require(problem.backup)), Comment(rawValue: sql))
        }
        // Nothing planted.
        try start()
        #expect(try addSeries(thenRun: "SELECT 1").updated == 2)
    }

    /// How long the check takes for a library of 1,000 books with 30 chapters each.
    @Test func checksALargeLibraryQuickly() throws {
        let file = fake.scratch.file("large.sqlite")
        FileManager.default.createFile(atPath: file.path, contents: nil)
        let db = try Database(file, on: .mac)
        defer { db.close() }
        let extra = (0..<60).map { "c\($0)" }
        _ = try db.rows("CREATE TABLE content (ContentID TEXT PRIMARY KEY, ContentType TEXT, Series TEXT, \(extra.joined(separator: ", ")))")
        _ = try db.rows("""
            WITH RECURSIVE n(i) AS (SELECT 0 UNION ALL SELECT i + 1 FROM n WHERE i < 30999)
            INSERT INTO content SELECT 'file:///mnt/onboard/book-' || (i / 31) || '!!chapter-' || i, '9', NULL,
            \(extra.indices.map { $0 % 3 == 0 ? "'some text ' || i" : $0 % 3 == 1 ? "i" : "NULL" }.joined(separator: ", ")) FROM n
            """)
        let clock = ContinuousClock()
        let time = try clock.measure { _ = try db.contents(withoutSeriesOf: ["file:///mnt/onboard/book-1!!chapter-31"]) }
        // It runs twice, for the backup and for the Kobo.
        print("TIME of the whole check:", time * 2)
        #expect(time * 2 < .seconds(20), "far more than it should take, even on a busy Mac and without optimization")
    }

    @Test func saysWhichDiskIsFull() throws {
        for (side, words) in [(Database.Side.kobo, "The Kobo is full."), (.mac, "This Mac’s disk is full.")] {
            let file = fake.scratch.file("\(UUID().uuidString).sqlite")
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let db = try Database(file, on: side)
            defer { db.close() }
            _ = try db.rows("CREATE TABLE t (a)")
            _ = try db.rows("PRAGMA max_page_count = 2")
            let error = #expect(throws: EspalierError.self) { _ = try db.rows("INSERT INTO t VALUES (zeroblob(100000))") }
            #expect(error?.plainReason == words)
        }
    }

    /// The Mac's disk fills up at each moment when something is copied to it.
    @Test func saysSoIfThisMacIsFull() throws {
        // Another disk image stands in for the Mac's disk.
        let mac = try FakeKobo(megabytes: 40)
        let folders = BackupFolders(support: mac.volume.appending(path: "support"), home: mac.volume)
        try makeLibrary()
        let before = try fake.everything(), filler = mac.volume.appending(path: "filler.bin")
        var library = KoboLibrary(kobo: try fake.kobo, backups: folders, work: work, scan: { [fake] in fake.findings })
        library.tested = [KoboVersions(software: "4.38.23171", library: "100")]
        // First with no room at all, then with room for the folder but not for all of the library.
        let space = Int(try #require(Kobo.freeSpace(of: mac.volume)))
        #expect(try Data(contentsOf: database).count > 8192)
        #expect(FileManager.default.createFile(atPath: filler.path, contents: Data(count: space)))
        for room in [0, 8192] {
            #expect(truncate(filler.path, off_t(space - room)) == 0)
            #expect(throws: LibraryProblem.nothingChanged(EspalierError.macFull), "\(room)") { try library.addSeries() }
            var other = KoboLibrary(kobo: try fake.kobo, backups: self.folders, work: WorkFolders(in: mac.volume.appending(path: "work"), name: "test"),
                                    scan: { [fake] in fake.findings })
            other.tested = library.tested
            #expect(throws: LibraryProblem.nothingChanged(EspalierError.macFull), "\(room)") { try other.addSeries() }
        }
        try expectSame(fake.everything(), before)
    }

    @Test func showsNoWordsOfTheDatabase() throws {
        for side in [Database.Side.kobo, .mac] {
            let file = fake.scratch.file("\(UUID().uuidString).sqlite")
            FileManager.default.createFile(atPath: file.path, contents: nil)
            let db = try Database(file, on: side)
            defer { db.close() }
            let error = #expect(throws: EspalierError.self) { _ = try db.rows("SELECT nothing FROM nowhere") }
            #expect(error?.plainReason == (side == .kobo ? "The Kobo’s library reported an error." : "Espalier Books couldn’t read the Kobo’s library."))
        }
    }

    /// A folder in the database's place opens, but can't be read. That's the Kobo's side, and the message says so.
    @Test func saysThatTheKoboCouldNotBeRead() throws {
        for ending in ["", "-wal", "-journal"] { unlink(database.path + ending) }
        try FileManager.default.createDirectory(at: database, withIntermediateDirectories: false)
        #expect(throws: LibraryProblem.nothingChanged(DriveError())) { try library().addSeries() }
        #expect(LibraryProblem.nothingChanged(DriveError()).detail.hasSuffix("Espalier Books couldn’t read or change the Kobo’s library."))
    }
}
