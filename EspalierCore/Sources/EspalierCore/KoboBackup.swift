import Foundation

/// A copy of a Kobo's library on the Mac, from just before a change. Each one has its own folder, with a name such as
/// "2026-12-24 09.30.00 Kobo 1234 5E6F": the time, the end of the Kobo's serial number, and four random characters.
///
/// The end of the number is enough to tell your Kobos apart. If two ever had the same, they would only share their ten backups.
/// A code made from the whole number wouldn't be more private: there are so few of them that anyone could try them all.
///
/// While it's being made, its folder has another name. So one with a date is always whole.
public struct KoboBackup: Equatable, Sendable {
    /// For each Kobo.
    static let numberToKeep = 10
    static let libraryName = "KoboReader.sqlite"

    /// Where it is now.
    private(set) var folder: URL
    /// Where it goes once it's whole.
    private let datedFolder: URL
    let date: Date
    /// The name of the Kobo it came from. Many have the same one.
    let kobo: String
    let serialEnding: String?

    var library: URL { folder.appending(path: Self.libraryName) }

    /// Makes an empty folder for a new backup.
    init(of kobo: String, serialEnding: String?, in folders: BackupFolders) throws {
        date = .now
        self.kobo = kobo
        self.serialEnding = serialEnding
        let time = date.formatted(.verbatim(
            "\(year: .defaultDigits)-\(month: .twoDigits)-\(day: .twoDigits) \(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits).\(second: .twoDigits)",
            timeZone: .current, calendar: Calendar(identifier: .gregorian)))
        let mark = serialEnding.map { Self.mark($0) } ?? " "
        datedFolder = folders.current.appending(path: "\(time)\(mark)\(UUID().uuidString.prefix(4))", directoryHint: .isDirectory)
        folder = folders.current.appending(path: ".unfinished-\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)",
                                           directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folders.current, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        } catch { throw EspalierError.onThisMac(error, otherwise: Self.failureText) }
    }

    private static let failureText = "Espalier Books couldn’t make a backup on this Mac."
    private static let failure = EspalierError.fileProblem(failureText)

    /// Gives it its dated name, in one step and never in place of something else. Before and after that, everything is written
    /// out to the Mac's disk. Otherwise, a power cut could leave a changed Kobo with a backup that isn't there or isn't whole.
    mutating func finish(_ reached: (URL) throws -> Void = { _ in }) throws {
        // Going back copies only the library itself, so it has to be complete without the files that SQLite puts next to it.
        var log = stat()
        guard stat(library.path + "-wal", &log) != 0 || log.st_size == 0 else { throw Self.failure }
        for ending in ["-wal", "-shm", "-journal"] { unlink(library.path + ending) }
        try Self.writeOut(library)
        try reached(datedFolder)
        guard renamex_np(folder.path, datedFolder.path, UInt32(RENAME_EXCL)) == 0 else { throw Self.failure }
        folder = datedFolder
        try Self.writeOut(folder.deletingLastPathComponent())
    }

    private static func writeOut(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else { throw failure }
        defer { close(descriptor) }
        guard fcntl(descriptor, F_FULLFSYNC) == 0 else { throw failure }
    }

    /// Only for a backup that turned out not to be needed, because nothing was written. If it never got its dated name, whatever
    /// else has that name stays.
    func remove() { try? FileManager.default.removeItem(at: folder) }

    // MARK: Names

    /// What the name of its folder says about the Kobo.
    var mark: String? { serialEnding.map(Self.mark) }

    static func mark(_ serialEnding: String) -> String { " Kobo \(serialEnding) " }

    /// Whether the name of a backup's folder says which Kobo it's from.
    static func saysWhichKobo(_ name: String) -> Bool { name.contains(" Kobo ") }

    static func isName(_ name: String) -> Bool {
        name.wholeMatch(of: /\d{4}-\d\d-\d\d \d\d\.\d\d\.\d\d (Kobo [A-Za-z0-9]{4} )?[0-9A-F]{4}/) != nil
    }

    /// The process that was making this one, or `nil` if it isn't an unfinished backup.
    static func processOfUnfinished(_ name: String) -> pid_t? {
        name.wholeMatch(of: /\.unfinished-(\d+)-[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}/).flatMap { Leftovers.number($0.1) }
    }

    // MARK: The note

    /// Writes which Kobo this is from and how to go back to it, with the same steps as Help. The backup is just as good without this note, so it may fail.
    func writeNote(volume: URL, libraryVersion: String?, backups: String) {
        let steps = Guide.goingBack(backups: backups).enumerated().map { "\($0 + 1). \(Guide.plain($1))" }.joined(separator: "\n")
        let text = """
            This is a copy of a Kobo’s library. Espalier Books made it on \(time), just before adding series.

            Kobo: \(kobo)
            Serial number: \(serialEnding.map { "ends in \($0)" } ?? "unknown")
            Kobo software: \(Kobo.firmware(of: volume) ?? "unknown")
            Library version: \(libraryVersion ?? "unknown")

            Use it only on this Kobo, and only with this Kobo software. Going back also undoes everything the Kobo has \
            saved since then, such as reading progress, highlights and collections.

            How to go back to it:
            \(steps)

            Don’t share this folder. A Kobo’s library can hold your reading history and details of your account.

            """
        try? Data(text.utf8).write(to: folder.appending(path: Self.noteName))
    }

    static let noteName = "About This Backup.txt"

    var time: String { date.formatted(date: .abbreviated, time: .shortened) }
}
