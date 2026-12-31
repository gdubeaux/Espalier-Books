import CryptoKit
import Foundation
import SQLite3

/// Fills in the series of books in the "Espalier" folder, which the Kobo itself leaves empty.
/// Blocks, so call it off the main thread.
///
/// This is the only code that opens the Kobo's database. It backs it up to the Mac first, and then changes
/// four fields (`Series`, `SeriesNumber`, `SeriesNumberFloat`, `SeriesID`) of existing rows, all or nothing.
public struct KoboLibrary: Sendable {
    public struct Outcome: Equatable, Sendable {
        /// Books whose series was written.
        public var updated = 0
        /// Books that already had the right series.
        public var unchanged = 0
        /// The files of books with a series that aren't in the library. The Kobo adds them once it's ejected.
        public var notFound: Set<String> = []
        /// Books that got their name back, see `KoboLibrary.renamedBooks`. The Kobo imports them once it's ejected.
        public var restored = 0
        /// The copy of the database from before the change, if anything changed.
        public var backup: URL?
    }

    struct Entry: Equatable {
        var series: String
        var number: String
    }

    private struct Change {
        let id: String
        let entry: Entry
        let seriesID: String
        var numberValue: Double { Double(entry.number) ?? 0 }
    }

    /// Where a change can be cut off. Tests use these points to unplug a fake Kobo.
    enum Step: Equatable {
        case readBook(Int), copying, backedUp, naming(URL), named, begun, updated(Int), committing, committed, written
        /// A temporary copy is being made, to look at the library as it is now.
        case looking
    }

    /// How far a change got, which decides what to say if it stops there.
    private enum Stage {
        case unchanged
        /// The library was opened, so anything may have been written.
        case writing(KoboBackup)
        case written(KoboBackup)
    }

    private static let folderID = "file:///mnt/onboard/\(Kobo.folderName)/"

    public let kobo: Kobo
    private let backups: BackupFolders
    private let work: WorkFolders
    private let scan: @Sendable () -> [Kobo.Finding]
    var reached: @Sendable (Step) throws -> Void = { _ in }
    /// How long macOS may take to notice that a Kobo is gone.
    var patience = 3.0
    var tested = UntestedKobo.tested

    /// `scan` is `Kobo.scan`, except in tests.
    public init(kobo: Kobo, backups: BackupFolders, work: WorkFolders, scan: @escaping @Sendable () -> [Kobo.Finding]) {
        self.kobo = kobo
        self.backups = backups
        self.work = work
        self.scan = scan
    }

    private var database: URL { kobo.volume.appending(path: ".kobo/KoboReader.sqlite") }

    /// Throws a `LibraryProblem` that says whether the library was changed. With versions that weren't tested, it throws
    /// `UntestedKobo` before it changes anything, until it gets that back as a yes. While there is a second Kobo, it doesn't
    /// start, and throws `EspalierError.severalKobosForLibrary`.
    public func addSeries(accepting accepted: UntestedKobo? = nil) throws -> Outcome {
        guard let connection = KoboConnection(to: kobo.volume) else { throw LibraryProblem.unpluggedBeforeWriting }
        var stage = Stage.unchanged
        do {
            try ConnectedKobos(scan()).checkForOthers(.severalKobosForLibrary)
            // Everything is read again now, because this can be another Kobo than the one in the question.
            let library = try lookAtLibrary(connection)
            let versions = KoboVersions(software: Kobo.firmware(of: kobo.volume), library: library.version)
            let untested = UntestedKobo(versions, tested: tested, fixesNames: !Self.renamedBooks(on: kobo).isEmpty)
            try ConnectedKobos(scan()).checkForOthers(.severalKobosForLibrary)
            try connection.check()
            if let untested, untested != accepted { throw untested }
            return try update(connection, listed: library.names, &stage)
        } catch let problem as LibraryProblem {
            throw problem
        } catch let untested as UntestedKobo {
            throw untested
        } catch EspalierError.severalKobosForLibrary {
            throw EspalierError.severalKobosForLibrary
        } catch {
            // Espalier's own errors are certain. Any other can be the first sign of an unplugged Kobo.
            let isLost = connection.isLost(within: error is EspalierError ? 0 : patience)
            switch stage {
            case .unchanged: throw isLost ? LibraryProblem.unpluggedBeforeWriting : .nothingChanged(error, search: earlierBackups)
            case .writing(let backup): throw isLost ? LibraryProblem.unpluggedWhileWriting(backup) : .unchecked(error)
            case .written(let backup): throw isLost ? LibraryProblem.unpluggedBeforeCheck(backup) : .unchecked(error)
            }
        }
    }

    private func earlierBackups() -> BackupFolders.Search { backups.search(for: [kobo]) }

    /// Files in the Espalier folder that the Kobo's disk check renamed to something like "FSCK0000.000", if they can get their name
    /// back. Files that aren't books, or that the Kobo already has again, don't count.
    ///
    /// It does that if two files have the same hidden short name, see `KoboSender.place`. Now that Espalier's names start with a
    /// code, that's only for books that came there another way, such as from Finder. The book itself is fine, but the
    /// Kobo doesn't show it.
    public static func renamedBooks(on kobo: Kobo) -> [String] {
        let sender = KoboSender(kobo: kobo, scan: { [] })
        var known: Set<BookIdentity> = []
        return renamedFiles(on: kobo).filter { name in
            guard let found = nameToRestore(name, with: sender, listed: []) else { return false }
            return known.insert(found.book).inserted
        }
    }

    static func isRenamed(_ name: String) -> Bool { name.wholeMatch(of: /FSCK\d{4}\.\d{3}/) != nil }

    private static func renamedFiles(on kobo: Kobo) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: kobo.booksFolder.path)) ?? []).filter(isRenamed).sorted()
    }

    /// The name that a renamed file gets, or `nil` if it stays as it is.
    private static func nameToRestore(_ name: String, with sender: KoboSender, listed: [String]) -> (name: String, book: BookIdentity)? {
        let folder = sender.kobo.booksFolder, file = folder.appending(path: name)
        guard KoboSender.isRegularFile(file), let book = try? EPUB(url: file), !book.metadata.title.isEmpty else { return nil }
        var metadata = book.metadata
        metadata.title = SeriesTitle.withoutKoboStart(metadata)
        let place = sender.place(for: book.identity, named: FileNaming.name(for: metadata, format: .kepub), listed: listed)
        guard place.existing == nil, !KoboSender.exists(folder.appending(path: place.name)) else { return nil }
        return (place.name, book.identity)
    }

    /// Gives renamed books their name back. Files that aren't books, or that the Kobo already has again, stay as they are.
    ///
    /// It's exactly the old name if the Kobo's library still lists it. The Kobo then still knows your place in the book. If it
    /// doesn't, or if another file now has a name that starts the same, the book gets the name it would get today.
    private func restoreNames(_ connection: KoboConnection, listed: [String]) -> Int {
        let sender = KoboSender(kobo: kobo, scan: scan)
        var count = 0
        for name in Self.renamedFiles(on: kobo) where connection.isOpen {
            guard let found = Self.nameToRestore(name, with: sender, listed: listed) else { continue }
            let file = kobo.booksFolder.appending(path: name), target = kobo.booksFolder.appending(path: found.name)
            let sidecar = KoboSender.sidecar(of: target), hadSidecar = KoboSender.exists(sidecar)
            // Fails instead of replacing if the name was taken in the meantime.
            if renamex_np(file.path, target.path, UInt32(RENAME_EXCL)) != 0 {
                guard errno == ENOTSUP, rename(file.path, target.path) == 0 else { continue }
            }
            if !hadSidecar { unlink(sidecar.path) }
            count += 1
        }
        return count
    }

    /// What the library says before anything is changed: its version, or `nil` if that can't be read, and the names of the books
    /// in the Espalier folder. Only names, never a path to another place.
    private func lookAtLibrary(_ connection: KoboConnection) throws -> (version: String?, names: [String]) {
        try withCopy(connection) { library in
            // An unknown layout is no reason to stop here. The question comes first, and `check` looks at the layout later.
            func known(_ sql: String, _ values: [Database.Value] = []) throws -> [[String?]] {
                do { return try library.rows(sql, values) } catch EspalierError.koboLibrary { return [] }
            }
            let version = try known("SELECT version FROM DbVersion").first?[0]
            let names = try known("SELECT ContentID FROM content WHERE ContentType = '6' AND substr(ContentID, 1, \(Self.folderID.count)) = ?",
                                  [.text(Self.folderID)])
                .map { String($0[0]!.dropFirst(Self.folderID.count)) }
                .filter { $0.hasSuffix(BookFormat.kepub.fileExtension) && !$0.contains("/") }
            return (version.flatMap { $0.wholeMatch(of: /\d{1,9}/) == nil ? nil : $0 }, names)
        }
    }

    private func update(_ connection: KoboConnection, listed: [String], _ stage: inout Stage) throws -> Outcome {
        var outcome = Outcome()
        outcome.restored = restoreNames(connection, listed: listed)
        let wanted = try booksWithSeries()
        // Books on a Kobo that is gone can't be read, which looks the same as having no series.
        try connection.check()
        guard !wanted.isEmpty else { return outcome }

        // Everything is worked out on the backup, so the real database is only opened if there is something to write.
        var backup = try makeBackup()
        let changes: [Change]
        do {
            changes = try prepareChanges(wanted, in: backup, &outcome)
            try reached(.backedUp)
            // Reading all the books takes a while, so this looks again.
            try ConnectedKobos(scan()).checkForOthers(.severalKobosForLibrary)
            try connection.check()
            if !changes.isEmpty {
                try backup.finish { try reached(.naming($0)) }
                try reached(.named)
                try connection.check()
            }
        } catch {
            backup.remove()
            throw error
        }
        guard !changes.isEmpty else {
            backup.remove()
            return outcome
        }

        // From here on the backup stays, whatever happens.
        stage = .writing(backup)
        var failure: Error?
        do {
            try write(changes, connection)
            stage = .written(backup)
        } catch { failure = error }
        try reached(.written)
        // What the Kobo holds now decides what to say, not the step that failed.
        switch try readBack(changes, backup, connection) {
        case .changed:
            if let failure { throw LibraryProblem.unfinished(backup, failure) }
        case .unchanged:
            throw LibraryProblem.nothingChanged(failure, search: earlierBackups)
        case .different:
            throw LibraryProblem.mismatch(backup)
        }
        outcome.updated = changes.count
        outcome.backup = backup.library
        backups.removeOlder(than: backup)
        return outcome
    }

    /// Compares the books with the library in the backup.
    private func prepareChanges(_ wanted: [String: Entry], in backup: KoboBackup, _ outcome: inout Outcome) throws -> [Change] {
        var changes: [Change] = []
        let copy = try Database(backup.library, on: .mac)
        defer { copy.close() }
        try check(copy)
        let rows = try copy.rows("""
            SELECT ContentID, Series, SeriesNumber, SeriesID FROM content
            WHERE ContentType = '6' AND substr(ContentID, 1, \(Self.folderID.count)) = ?
            """, [.text(Self.folderID)])
        let known = Dictionary(rows.map { (FileNaming.key(String($0[0]!.dropFirst(Self.folderID.count))), $0) },
                               uniquingKeysWith: { first, _ in first })
        for (name, entry) in wanted.sorted(by: { $0.key < $1.key }) {
            guard let row = known[FileNaming.key(name)] else {
                outcome.notFound.insert(name)
                continue
            }
            if row[1] == entry.series, row[2] ?? "" == entry.number, row[3] != nil {
                outcome.unchanged += 1
                continue
            }
            // Books from the Kobo store may already have an ID for this series. Sharing it keeps them together.
            let id = try copy.rows("SELECT SeriesID FROM content WHERE Series = ? AND SeriesID <> '' LIMIT 1",
                                   [.text(entry.series)]).first?[0]
            changes.append(Change(id: row[0]!, entry: entry, seriesID: id ?? entry.series))
        }
        if !changes.isEmpty {
            let version = try? copy.rows("SELECT version FROM DbVersion").first?[0]
            backup.writeNote(volume: kobo.volume, libraryVersion: version, backups: backups.path)
        }
        return changes
    }

    // MARK: Steps

    /// The series inside each book file in the Espalier folder.
    private func booksWithSeries() throws -> [String: Entry] {
        try reached(.readBook(0))
        guard Kobo.isDirectory(kobo.booksFolder) else { return [:] }
        var result: [String: Entry] = [:]
        for name in try onTheKobo({ try FileManager.default.contentsOfDirectory(atPath: kobo.booksFolder.path) })
        where name.lowercased().hasSuffix(".epub") && !name.hasPrefix(".") {
            // A file that can't be read just keeps the series it has on the Kobo.
            guard let book = try? EPUB(url: kobo.booksFolder.appending(path: name)).metadata, !book.series.isEmpty else { continue }
            result[name] = Entry(series: book.series, number: book.seriesNumber)
            try reached(.readBook(result.count))
        }
        return result
    }

    /// Copies the database, with any changes the Kobo hadn't merged into it yet.
    private func makeBackup() throws -> KoboBackup {
        let backup = try KoboBackup(of: kobo.name, serialEnding: Kobo.serialEnding(of: kobo.volume), in: backups)
        do { try copyDatabase(to: backup.library, step: .copying) } catch {
            backup.remove()
            throw error
        }
        return backup
    }

    /// Reads from the Kobo itself, not from the Mac's memory. The two extra files hold changes that a cut-off write left
    /// behind. SQLite merges them into the copy, or takes them back, when it opens it.
    private func copyDatabase(to copy: URL, step: Step) throws {
        guard FileManager.default.fileExists(atPath: database.path) || Kobo.mountID(of: kobo.volume) == nil else {
            throw EspalierError.koboLibrary("This Kobo has no library database.")
        }
        for ending in ["", "-wal", "-journal"] where ending.isEmpty || FileManager.default.fileExists(atPath: database.path + ending) {
            let input = try onTheKobo { try FileHandle.readingFromDrive(URL(filePath: database.path + ending)) }
            defer { try? input.close() }
            let output = try onThisMac {
                try Data().write(to: URL(filePath: copy.path + ending))
                return try FileHandle(forWritingTo: URL(filePath: copy.path + ending))
            }
            defer { try? output.close() }
            let size = try onTheKobo {
                let size = try input.seekToEnd()
                try input.seek(toOffset: 0)
                return size
            }
            while let chunk = try onTheKobo({ try input.read(upToCount: 1 << 20) }), !chunk.isEmpty {
                try onThisMac { try output.write(contentsOf: chunk) }
                if ending.isEmpty { try reached(step) }
            }
            guard try output.offset() == size else { throw DriveError() }
            try onThisMac { try output.synchronize() }
        }
    }

    /// Says that it was the Mac and not the Kobo that couldn't do something.
    private func onThisMac<Result>(_ work: () throws -> Result) throws -> Result {
        do { return try work() } catch {
            throw EspalierError.onThisMac(error, otherwise: "Espalier Books couldn’t make a copy of the library on this Mac.")
        }
    }

    /// Says that it was the Kobo that couldn't be read, so the message can say it too.
    private func onTheKobo<Result>(_ work: () throws -> Result) throws -> Result {
        do { return try work() } catch { throw DriveError() }
    }

    private func check(_ database: Database) throws {
        guard try database.rows("PRAGMA quick_check").first?[0] == "ok" else {
            throw EspalierError.koboLibraryDamaged
        }
        let columns = Set(try database.rows("SELECT name FROM pragma_table_info('content')").compactMap { $0[0] })
        guard columns.isSuperset(of: ["ContentID", "ContentType", "Series", "SeriesNumber", "SeriesNumberFloat", "SeriesID"]) else {
            throw EspalierError.koboLibrary("This Kobo’s library has a layout Espalier Books doesn’t know, so Espalier Books left it alone.")
        }
    }

    private func write(_ changes: [Change], _ connection: KoboConnection) throws {
        // macOS may add "._" files next to the ones SQLite makes. Only new ones are removed, and only from this connection.
        let sidecars = ["", "-wal", "-shm", "-journal"].map {
            kobo.volume.appending(path: ".kobo/._KoboReader.sqlite\($0)").path
        }.filter { !FileManager.default.fileExists(atPath: $0) }
        defer { if connection.isOpen { for path in sidecars { unlink(path) } } }

        let database = try Database(database, on: .kobo)
        defer { database.close() }
        // Exclusive use needs no shared-memory file, which FAT32 handles badly.
        for setting in ["locking_mode = EXCLUSIVE", "synchronous = FULL", "fullfsync = ON", "checkpoint_fullfsync = ON"] {
            _ = try database.rows("PRAGMA \(setting)")
        }
        _ = try database.rows("BEGIN IMMEDIATE")
        do {
            try reached(.begun)
            for (index, change) in changes.enumerated() {
                // SQLite can make its journal at this point, by its path. That must not end up anywhere else.
                try connection.check()
                let number: Database.Value = change.entry.number.isEmpty ? .null : .text(change.entry.number)
                _ = try database.rows("""
                    UPDATE content SET Series = ?, SeriesNumber = ?, SeriesNumberFloat = ?, SeriesID = ?
                    WHERE ContentID = ? AND ContentType = '6'
                    """, [.text(change.entry.series), number, .real(change.numberValue),
                          .text(change.seriesID), .text(change.id)])
                guard database.changedRows == 1 else { throw EspalierError.koboLibrary("A book was not where it was expected.") }
                try reached(.updated(index + 1))
            }
            try reached(.committing)
            _ = try database.rows("COMMIT")
        } catch {
            _ = try? database.rows("ROLLBACK")
            throw error
        }
        try reached(.committed)
        _ = try database.rows("PRAGMA wal_checkpoint(TRUNCATE)")
    }

    private enum Found { case changed, unchanged, different }

    /// Copies the database back from the Kobo and looks at what it holds: all the series, the same as the backup, or neither.
    /// Everything else in it has to be the same as before, such as other books, reading progress and highlights.
    private func readBack(_ changes: [Change], _ backup: KoboBackup, _ connection: KoboConnection) throws -> Found {
        do {
            return try withCopy(connection) { now in
                let before = try Database(backup.library, on: .mac)
                defer { before.close() }
                try check(now)
                let ids = Set(changes.map(\.id))
                guard try now.contents(withoutSeriesOf: ids) == before.contents(withoutSeriesOf: ids) else { return .different }
                let hasAll = try changes.allSatisfy { change in
                    guard let row = try now.rows("""
                        SELECT Series, SeriesNumber, SeriesNumberFloat, SeriesID FROM content WHERE ContentID = ? AND ContentType = '6'
                        """, [.text(change.id)]).first else { return false }
                    return row[0] == change.entry.series && row[1] ?? "" == change.entry.number
                        && row[2].flatMap(Double.init) == change.numberValue && row[3] == change.seriesID
                }
                if hasAll { return .changed }
                return try now.contents() == before.contents() ? .unchanged : .different
            }
        } catch EspalierError.koboLibraryDamaged {
            return .different
        }
    }

    /// Looks at a temporary copy of the database, as it is on the Kobo now.
    private func withCopy<Result>(_ connection: KoboConnection, _ look: (Database) throws -> Result) throws -> Result {
        let folder = work.newCheck
        try onThisMac { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        defer { try? FileManager.default.removeItem(at: folder) }
        let copy = folder.appending(path: "KoboReader.sqlite")
        try connection.check()
        try copyDatabase(to: copy, step: .looking)
        try connection.check()
        let database = try Database(copy, on: .mac)
        defer { database.close() }
        return try look(database)
    }
}

/// The few calls Espalier needs from the SQLite that comes with macOS.
final class Database {
    enum Value { case text(String), real(Double), null }

    /// Where the file is, which decides what a problem with it means.
    enum Side { case kobo, mac }

    private var handle: OpaquePointer?
    private let side: Side

    init(_ file: URL, on side: Side) throws {
        self.side = side
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(file.path, &handle, flags, nil) == SQLITE_OK else {
            let error = problem
            close()
            throw error
        }
        sqlite3_busy_timeout(handle, 3000)
        // Apple's SQLite otherwise leaves an empty log file next to the database.
        var keepsLog: Int32 = 0
        sqlite3_file_control(handle, "main", SQLITE_FCNTL_PERSIST_WAL, &keepsLog)
    }

    deinit { close() }

    func close() {
        sqlite3_close_v2(handle)
        handle = nil
    }

    var changedRows: Int { Int(sqlite3_changes(handle)) }

    private var problem: Error {
        switch (sqlite3_errcode(handle) & 0xFF, side) {
        case (SQLITE_NOTADB, _), (SQLITE_CORRUPT, _): EspalierError.koboLibraryDamaged
        case (SQLITE_FULL, .kobo): EspalierError.koboLibrary("The Kobo is full.")
        case (SQLITE_FULL, .mac): EspalierError.macFull
        case (SQLITE_BUSY, .kobo), (SQLITE_LOCKED, .kobo): EspalierError.koboLibrary("Another app is using the Kobo’s library.")
        case (SQLITE_READONLY, .kobo): EspalierError.koboReadOnly
        case (SQLITE_IOERR, .kobo), (SQLITE_CANTOPEN, .kobo): DriveError()
        case (SQLITE_BUSY, .mac), (SQLITE_LOCKED, .mac), (SQLITE_READONLY, .mac), (SQLITE_IOERR, .mac), (SQLITE_CANTOPEN, .mac):
            EspalierError.fileProblem("Espalier Books couldn’t use its copy of the library on this Mac.")
        // What SQLite says here is for programmers.
        case (_, .kobo): EspalierError.koboLibrary("The Kobo’s library reported an error.")
        case (_, .mac): EspalierError.koboLibrary("Espalier Books couldn’t read the Kobo’s library.")
        }
    }

    /// Runs one statement and returns its rows as text.
    func rows(_ sql: String, _ values: [Value] = []) throws -> [[String?]] {
        var result: [[String?]] = []
        try each(sql, values) { statement in
            result.append((0..<sqlite3_column_count(statement)).map { column in
                sqlite3_column_text(statement, column).map { String(cString: $0) }
            })
        }
        return result
    }

    /// One number for everything in the database, to compare two of them: how each table, index and trigger is made, and all
    /// values by kind. The series fields of the books with these IDs can be left out, and nothing else.
    func contents(withoutSeriesOf ids: Set<String> = []) throws -> SHA256.Digest {
        var hash = SHA256()
        // Each update of the hash has a cost, and a library has millions of short values.
        var waiting: [UInt8] = []
        waiting.reserveCapacity(1 << 17)
        func add(_ bytes: UnsafeRawBufferPointer) {
            waiting.append(contentsOf: bytes)
            guard waiting.count >= 1 << 16 else { return }
            waiting.withUnsafeBytes { hash.update(bufferPointer: $0) }
            waiting.removeAll(keepingCapacity: true)
        }
        // Without a page of its own, it's a view or belongs to a module that keeps its values in other tables.
        for item in try rows("SELECT name, type, tbl_name, sql, rootpage > 0 FROM sqlite_master ORDER BY type, name, tbl_name") {
            Array(item.dropLast().map { $0 ?? "" }.joined(separator: "\n").utf8).withUnsafeBytes(add)
            guard item[1] == "table", item[4] == "1" else { continue }
            var id: Int32?, series: Set<Int32> = []
            try each("SELECT * FROM \"\(item[0]!.replacing("\"", with: "\"\""))\"") { row in
                let columns = sqlite3_column_count(row)
                if id == nil, item[0] == "content", !ids.isEmpty {
                    for column in 0..<columns {
                        switch String(cString: sqlite3_column_name(row, column)) {
                        case "ContentID": id = column
                        case "Series", "SeriesNumber", "SeriesNumberFloat", "SeriesID": series.insert(column)
                        default: break
                        }
                    }
                }
                let isLeftOut = id.flatMap { sqlite3_column_text(row, $0) }.map { ids.contains(String(cString: $0)) } ?? false
                for column in 0..<columns where !(isLeftOut && series.contains(column)) {
                    let kind = sqlite3_column_type(row, column)
                    withUnsafeBytes(of: kind, add)
                    if kind == SQLITE_FLOAT {
                        withUnsafeBytes(of: sqlite3_column_double(row, column), add)
                    } else if let bytes = sqlite3_column_blob(row, column) {
                        // The length keeps the end of one value apart from the start of the next.
                        let count = sqlite3_column_bytes(row, column)
                        withUnsafeBytes(of: count, add)
                        add(UnsafeRawBufferPointer(start: bytes, count: Int(count)))
                    }
                }
            }
        }
        waiting.withUnsafeBytes { hash.update(bufferPointer: $0) }
        return hash.finalize()
    }

    private func each(_ sql: String, _ values: [Value] = [], _ row: (OpaquePointer?) throws -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else { throw problem }
        defer { sqlite3_finalize(statement) }
        let copied = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            let status = switch value {
            case .text(let text): sqlite3_bind_text(statement, position, text, -1, copied)
            case .real(let number): sqlite3_bind_double(statement, position, number)
            case .null: sqlite3_bind_null(statement, position)
            }
            guard status == SQLITE_OK else { throw problem }
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: try row(statement)
            case SQLITE_DONE: return
            default: throw problem
            }
        }
    }
}
