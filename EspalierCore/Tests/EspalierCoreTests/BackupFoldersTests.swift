@testable import EspalierCore
import Foundation
import Testing

/// Every place here is made up, in a temporary folder. No test looks at the real Application Support folder.
struct BackupFoldersTests {
    let scratch: Scratch
    var support: URL { scratch.file("Library/Application Support") }
    var folders: BackupFolders { BackupFolders(support: support, home: scratch.url) }
    var current: URL { support.appending(path: "io.demandinggeek.kobo-backups") }
    var earlier: URL { support.appending(path: "Espalier/Kobo Backups") }

    init() throws { scratch = try Scratch() }

    static let shown = "~/Library/Application Support/io.demandinggeek.kobo-backups"
    static let shownEarlier = "~/Library/Application Support/Espalier/Kobo Backups"
    static let none = Notice.info("No backups. Espalier Books makes one before each change to the Kobo’s library.")

    private func withoutPermission(_ folders: URL..., look: () throws -> Void) throws {
        for folder in folders { #expect(chmod(folder.path, 0) == 0) }
        defer { for folder in folders { chmod(folder.path, 0o755) } }
        try look()
    }

    @Test func findsTheNewestInEitherPlace() throws {
        #expect(folders.search(for: []) == .init(newest: nil, unreadable: []))
        #expect(folders.search(for: []).notice == Self.none)
        #expect(!FileManager.default.fileExists(atPath: support.path), "looking for one makes no folder")

        try makeBackup("2026-10-01 09.00.00 Kobo 6789 AB12", in: earlier)
        #expect(folders.search(for: []).newest?.path == earlier.path + "/2026-10-01 09.00.00 Kobo 6789 AB12")
        #expect(folders.search(for: []).notice == nil)
        try makeBackup("2026-10-02 09.00.00 AB12", in: current)
        #expect(folders.search(for: []).newest?.path == current.path + "/2026-10-02 09.00.00 AB12")
        try makeBackup("2026-10-03 09.00.00 Kobo 0000 AB12", in: earlier)
        #expect(folders.search(for: []).newest?.path == earlier.path + "/2026-10-03 09.00.00 Kobo 0000 AB12")
        try FileManager.default.removeItem(at: earlier)
        #expect(folders.search(for: []).newest?.path == current.path + "/2026-10-02 09.00.00 AB12")
        #expect(folders.search(for: []).notice == nil)
    }

    /// A Kobo with this serial number, or with a file that can't be read as one. `known` is what was read when it was connected.
    private func kobo(_ serial: String?, known: String? = nil) throws -> Kobo {
        let volume = scratch.file("KOBOeReader-\(serial ?? "none")")
        try FileManager.default.createDirectory(at: volume.appending(path: ".kobo"), withIntermediateDirectories: true)
        try Data((serial.map { "\($0),4.9.77,4.38.23171" } ?? "").utf8).write(to: volume.appending(path: ".kobo/version"))
        return Kobo(volume: volume, name: "KOBOeReader", freeSpace: 0, firmware: nil, serialEnding: known)
    }

    private static let unnamed = "Finder shows a backup that doesn’t say which Kobo it’s from. Use it only if it’s from this Kobo."

    /// Going back with another Kobo's backup would replace this Kobo's library with the other one's.
    @Test func neverTakesAnotherKobosBackup() throws {
        let kobo = try kobo("N000000006789")
        #expect(folders.search(for: [kobo]) == .init(newest: nil, unreadable: []) && folders.search(for: [kobo]).notice == Self.none)
        try makeBackup("2026-10-05 09.00.00 Kobo 1234 AB12", in: current)
        #expect(folders.search(for: [kobo]) == .init(newest: nil, unreadable: [], origin: .onlyOthers))
        #expect(folders.search(for: [kobo]).notice == .info("Espalier Books couldn’t find a backup of this Kobo’s library on this Mac. If you added series to this Kobo on another Mac, look for a backup there."))
        try makeBackup("2026-10-01 09.00.00 AB12", in: current)
        try makeBackup("2026-10-02 09.00.00 AB12", in: earlier)
        #expect(folders.search(for: [kobo]).newest?.path == earlier.path + "/2026-10-02 09.00.00 AB12", "it may be from this Kobo")
        #expect(folders.search(for: [kobo]).notice == .info(Self.unnamed))
        try makeBackup("2026-09-01 09.00.00 Kobo 6789 AB12", in: earlier)
        #expect(folders.search(for: [kobo]).newest?.path == earlier.path + "/2026-09-01 09.00.00 Kobo 6789 AB12", "older, but surely from this Kobo")
        #expect(folders.search(for: [kobo]).notice == nil)
        #expect(folders.search(for: []).newest?.path == current.path + "/2026-10-05 09.00.00 Kobo 1234 AB12", "without a Kobo, any will do")
        #expect(folders.search(for: []).notice == nil)
    }

    /// Another Kobo can have come since the last look, so its number is read again. If that fails, the old one has to do.
    @Test func asksTheConnectedKoboWhichOneItIs() throws {
        for ending in ["6789", "1234"] { try makeBackup("2026-10-0\(ending.prefix(1)) 09.00.00 Kobo \(ending) AB12", in: current) }
        func newest(_ kobos: Kobo...) -> String? { folders.search(for: kobos).newest?.lastPathComponent }
        #expect(newest(try kobo("N000000001234", known: "6789")) == "2026-10-01 09.00.00 Kobo 1234 AB12")
        #expect(newest(try kobo(nil, known: "1234")) == "2026-10-01 09.00.00 Kobo 1234 AB12")
        #expect(newest(try kobo("N000000005555", known: "1234")) == nil)
    }

    /// If it isn't certain which Kobo the backup is from, the message always says so.
    @Test func saysWhenItMayBeFromAnotherKobo() throws {
        let uncertain = Notice.info("Finder shows the newest backup on this Mac, which may be from another Kobo. Use it only on the Kobo it came from.")
        let nameless = try kobo(nil), one = try kobo("N000000001234"), other = try kobo("N000000006789")
        try makeBackup("2026-10-03 09.00.00 Kobo 6789 AB12", in: current)
        for kobos in [[nameless], [one, other], [one, nameless]] {
            #expect(folders.search(for: kobos).newest?.lastPathComponent == "2026-10-03 09.00.00 Kobo 6789 AB12")
            #expect(folders.search(for: kobos).notice == uncertain)
        }
        // A backup of a Kobo without a number has none in its name either.
        try makeBackup("2026-10-01 09.00.00 AB12", in: current)
        #expect(folders.search(for: [nameless]).newest?.lastPathComponent == "2026-10-01 09.00.00 AB12")
        #expect(folders.search(for: [nameless]).notice == .info(Self.unnamed))
        #expect(folders.search(for: [one, other]).notice == uncertain)
    }

    @Test func saysItNextToAFolderItCantOpen() throws {
        let one = try kobo("N000000001234"), other = try kobo("N000000006789")
        try makeBackup("2026-10-01 09.00.00 AB12", in: current)
        try makeBackup("2026-10-02 09.00.00 Kobo 6789 AB12", in: current)
        try makeBackup("2026-10-03 09.00.00 AB12", in: earlier)
        try withoutPermission(earlier) {
            func says(_ kobos: Kobo...) -> Notice? { folders.search(for: kobos).notice }
            let rest = "Espalier Books couldn’t open \(Self.shownEarlier), so there may be others there. Check that folder’s permissions in Finder, then try again."
            #expect(says() == .problem("Finder shows the newest backup Espalier Books could read. " + rest))
            #expect(says(other) == .problem("Finder shows a backup of this Kobo’s library. " + rest))
            #expect(says(one) == .problem(Self.unnamed + " " + rest))
            #expect(says(one, other) == .problem("Finder shows a backup that may be from another Kobo. Use it only on the Kobo it came from. " + rest))
        }
    }

    @Test func countsOnlyWholeBackups() throws {
        for place in [current, earlier] {
            try makeBackup("my own copy", in: place)
            try makeBackup("2099-10-01 09.00.00 Kobo 6789 AB12 to keep", in: place)
            try makeBackup(".unfinished-4242-\(UUID().uuidString)", in: place)
            try Data("{}".utf8).write(to: place.appending(path: "notes.json"))
            try Data("a file".utf8).write(to: place.appending(path: "2099-10-02 09.00.00 AB12"))
            try FileManager.default.createDirectory(at: place.appending(path: "2099-10-03 09.00.00 AB12"), withIntermediateDirectories: false)
            try FileManager.default.createDirectory(at: place.appending(path: "2099-10-04 09.00.00 AB12/KoboReader.sqlite"), withIntermediateDirectories: true)
            let elsewhere = try makeBackup("2099-10-05 09.00.00 AB12", in: scratch.file("elsewhere"))
            try FileManager.default.createSymbolicLink(at: place.appending(path: "2099-10-05 09.00.00 AB12"), withDestinationURL: elsewhere)
            let linked = place.appending(path: "2099-10-06 09.00.00 AB12")
            try FileManager.default.createDirectory(at: linked, withIntermediateDirectories: false)
            try FileManager.default.createSymbolicLink(at: linked.appending(path: "KoboReader.sqlite"),
                                                       withDestinationURL: elsewhere.appending(path: "KoboReader.sqlite"))
        }
        #expect(folders.search(for: []) == .init(newest: nil, unreadable: []))
        try makeBackup("2026-10-01 09.00.00 AB12", in: earlier)
        #expect(folders.search(for: []).newest?.lastPathComponent == "2026-10-01 09.00.00 AB12")
        #expect(folders.search(for: []).notice == nil)
    }

    @Test func saysWhichFolderItCouldNotOpen() throws {
        let name = "2026-10-01 09.00.00 Kobo 6789 AB12"
        for (blocked, other, shown) in [(current, earlier, Self.shown), (earlier, current, Self.shownEarlier)] {
            try makeBackup(name, in: other)
            try makeBackup("2026-10-02 09.00.00 Kobo 6789 AB12", in: blocked)
            try withoutPermission(blocked) {
                let search = folders.search(for: [])
                #expect(search.newest?.path == other.path + "/" + name)
                #expect(search.notice == .problem("Finder shows the newest backup Espalier Books could read. Espalier Books couldn’t open \(shown), so there may be others there. Check that folder’s permissions in Finder, then try again."))

                let onlyBlocked = Notice.problem("Espalier Books couldn’t open \(shown), so it can’t tell if you have backups. Check that folder’s permissions in Finder, then try again.")
                try FileManager.default.removeItem(at: other.appending(path: name))
                #expect(folders.search(for: []).newest == nil && folders.search(for: []).notice == onlyBlocked, "the other one is empty")
                try FileManager.default.removeItem(at: other)
                #expect(folders.search(for: []).newest == nil && folders.search(for: []).notice == onlyBlocked, "the other one doesn't exist")
            }
            try FileManager.default.removeItem(at: support)
        }

        for place in [current, earlier] { try makeBackup(name, in: place) }
        try withoutPermission(current, earlier) {
            #expect(folders.search(for: []).newest == nil)
            #expect(folders.search(for: []).notice == .problem("Espalier Books couldn’t open \(Self.shown) or \(Self.shownEarlier), so it can’t tell if you have backups. Check both folders’ permissions in Finder, then try again."))
        }
    }

    /// Its name says it's a backup, but nobody can tell.
    @Test func saysSoIfADatedFolderCannotBeOpened() throws {
        let name = "2026-10-02 09.00.00 Kobo 6789 AB12"
        let blocked = try makeBackup(name, in: current)
        try withoutPermission(blocked) {
            #expect(folders.search(for: []).notice == .problem("Espalier Books couldn’t open \(Self.shown)/\(name), so it can’t tell if you have backups. Check that folder’s permissions in Finder, then try again."))
            try makeBackup("2026-10-01 09.00.00 AB12", in: current)
            #expect(folders.search(for: []).newest?.lastPathComponent == "2026-10-01 09.00.00 AB12")
            #expect(folders.search(for: []).unreadable == ["\(Self.shown)/\(name)"])
        }
        // A folder that can be listed, but not looked into.
        #expect(chmod(current.path, 0o400) == 0)
        defer { chmod(current.path, 0o755) }
        #expect(folders.search(for: []) == .init(newest: nil, unreadable: [Self.shown]))
    }

    @Test func showsPathsTheWayPeopleSeeThem() {
        let home = URL(filePath: "/Homes/someone", directoryHint: .isDirectory)
        let support = home.appending(path: "Library/Application Support")
        #expect(BackupFolders(support: support, home: home).path == Self.shown)
        #expect(BackupFolders(support: support.appending(path: "io.demandinggeek.kobo-debug"), home: home).path
            == "~/Library/Application Support/io.demandinggeek.kobo-debug/io.demandinggeek.kobo-backups")
        #expect(BackupFolders(support: URL(filePath: "/Homes/someone else"), home: home).path == "/Homes/someone else/io.demandinggeek.kobo-backups")
    }

    // MARK: Unfinished ones

    @Test func removesOnlyUnfinishedBackupsOfRunsThatAreGone() throws {
        let gone = ".unfinished-4242-\(UUID().uuidString)", running = ".unfinished-4243-\(UUID().uuidString)"
        let others = [running, "2026-10-01 09.00.00 AB12", ".unfinished-4242", ".unfinished-0-\(UUID().uuidString)",
                      ".unfinished-04242-\(UUID().uuidString)", ".unfinished-99999999999-\(UUID().uuidString)", "\(gone) copy", "unfinished-4242-\(UUID().uuidString)"]
        for place in [current, earlier] { for name in [gone] + others { try makeBackup(name, in: place) } }
        let elsewhere = try makeBackup("elsewhere", in: scratch.url), link = ".unfinished-4242-\(UUID().uuidString)", file = ".unfinished-4242-\(UUID().uuidString)"
        try FileManager.default.createSymbolicLink(at: current.appending(path: link), withDestinationURL: elsewhere)
        try Data("a file".utf8).write(to: current.appending(path: file))

        folders.removeUnfinished { $0 != 4242 }
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: current.path)) == Set(others + [link, file]))
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: earlier.path)) == Set(others + [gone]), "never the earlier folder")
        #expect(KoboSender.exists(elsewhere.appending(path: "KoboReader.sqlite")))
    }

    @Test func neverCleansUpThroughALink() throws {
        let elsewhere = scratch.file("elsewhere"), gone = ".unfinished-4242-\(UUID().uuidString)"
        try makeBackup(gone, in: elsewhere)
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: current, withDestinationURL: elsewhere)
        folders.removeUnfinished { _ in false }
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path) == [gone])
    }

    @Test func onlyAMissingProcessIsGone() throws {
        #expect(RunningProcess.exists(getpid()))
        // The first process belongs to the system, so the answer is "not permitted".
        #expect(kill(1, 0) == -1 && errno == EPERM)
        #expect(RunningProcess.exists(1))
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/true")
        try process.run()
        process.waitUntilExit()
        #expect(!RunningProcess.exists(process.processIdentifier))
    }
}

/// Makes a folder that looks like a backup, with an invented library.
@discardableResult func makeBackup(_ name: String, in place: URL) throws -> URL {
    let folder = place.appending(path: name, directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try Data("invented: \(name)".utf8).write(to: folder.appending(path: "KoboReader.sqlite"))
    return folder
}

extension KoboLibraryTests {
    /// Every item below a folder: its name, bytes, and when it or anything about it last changed.
    private func snapshot(_ folder: URL) throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        for path in [""] + (try FileManager.default.subpathsOfDirectory(atPath: folder.path)) {
            let url = folder.appending(path: path)
            var info = stat()
            #expect(lstat(url.path, &info) == 0)
            result[path] = ["\(info.st_mode) \(info.st_ino) \(info.st_mtimespec) \(info.st_ctimespec)",
                            (try? Data(contentsOf: url))?.base64EncodedString() ?? ""]
        }
        return result
    }

    @Test func neverTouchesTheEarlierBackups() throws {
        let earlier = support.appending(path: "Espalier/Kobo Backups")
        for day in 10...20 { try makeBackup("2026-10-\(day) 09.00.00 Kobo 0000 AB12", in: earlier) }
        try Data("{}".utf8).write(to: support.appending(path: "Espalier/notes.json"))
        let before = try snapshot(support.appending(path: "Espalier"))
        #expect(before.count == 1 + 1 + 1 + 22)
        for _ in 1...11 {
            try makeLibrary()
            // Names only have seconds, so two in the same one have no order.
            usleep(UInt32((1 - Date.now.timeIntervalSince1970.truncatingRemainder(dividingBy: 1)) * 1_000_000))
            #expect(try library().addSeries().updated == 2)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).count == 10)
        let isSame = try snapshot(support.appending(path: "Espalier")) == before
        #expect(isSame)
    }

    @Test func cleansUpNothingThroughALink() throws {
        let elsewhere = fake.scratch.file("elsewhere")
        for day in 10...21 { try makeBackup("2026-10-\(day) 09.00.00 Kobo 0000 AB12", in: elsewhere) }
        try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: backups, withDestinationURL: elsewhere)
        try makeLibrary()
        #expect(try library().addSeries().updated == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: elsewhere.path).count == 13)
    }

    @Test func cleansUpNothingIfItCannotSeeEverything() throws {
        for day in 10...21 { try makeBackup("2026-10-\(day) 09.00.00 Kobo 0000 AB12", in: backups) }
        let blocked = backups.appending(path: "2026-10-15 09.00.00 Kobo 0000 AB12")
        #expect(chmod(blocked.path, 0) == 0)
        defer { chmod(blocked.path, 0o755) }
        try makeLibrary()
        #expect(try library().addSeries().updated == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).count == 13)
    }

    // MARK: A dated name only for a whole backup

    @Test func aBackupGetsItsDateOnceItIsWhole() throws {
        let old = "2026-10-01 09.00.00 Kobo 0000 AB12"
        try makeBackup(old, in: backups)
        try makeLibrary()
        let original = try Data(contentsOf: database)
        let library = try library { [backups, folders, support] step in
            let others = try FileManager.default.contentsOfDirectory(atPath: backups.path).filter { $0 != old }
            switch step {
            case .copying, .backedUp, .naming:
                #expect(others.count == 1 && others[0].hasPrefix(".unfinished-\(getpid())-"), "\(step)")
                #expect(folders.search(for: []).newest?.lastPathComponent == old, "\(step)")
            case .named, .begun:
                let name = try #require(others.first)
                #expect(others.count == 1 && KoboBackup.isName(name), "\(step)")
                #expect(folders.search(for: []).newest?.lastPathComponent == name, "\(step)")
                let backup = support.appending(path: "io.demandinggeek.kobo-backups/\(name)")
                #expect(Set(try FileManager.default.contentsOfDirectory(atPath: backup.path)) == ["KoboReader.sqlite", KoboBackup.noteName])
                let isWhole = try Data(contentsOf: backup.appending(path: "KoboReader.sqlite")) == original
                #expect(isWhole, "\(step)")
            default: break
            }
        }
        #expect(try library.addSeries().updated == 2)
        let names = try FileManager.default.contentsOfDirectory(atPath: backups.path)
        #expect(names.count == 2 && names.allSatisfy(KoboBackup.isName))
    }

    /// Something else already has the name.
    /// macOS otherwise lets an empty folder be replaced.
    @Test func neverReplacesAnEmptyFolder() throws {
        try makeLibrary()
        let library = try library { step in
            if case .naming(let folder) = step { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            #expect(![.named, .begun].contains(step))
        }
        #expect(throws: (any Error).self) { try library.addSeries() }
    }

    @Test func neverReplacesABackup() throws {
        try makeLibrary()
        let original = try Data(contentsOf: database), taken = Taken()
        let library = try library { step in
            if case .naming(let folder) = step {
                try makeBackup(folder.lastPathComponent, in: folder.deletingLastPathComponent())
                taken.name = folder.lastPathComponent
            }
            #expect(![.named, .begun].contains(step))
        }
        let error = #expect(throws: (any Error).self) { try library.addSeries() }
        #expect(try #require(error).plainReason == "The series couldn’t be added. The Kobo’s library wasn’t changed. Espalier Books couldn’t make a backup on this Mac.")
        let isSame = try Data(contentsOf: database) == original
        #expect(isSame)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path) == [taken.name])
        #expect(try fake.scratch.everything(in: backups.appending(path: taken.name)) == ["KoboReader.sqlite": Data("invented: \(taken.name)".utf8)])
    }

    private final class Taken: @unchecked Sendable { var name = "" }

    /// The backup has its name, but nobody knows whether that reached the disk.
    @Test func changesNothingIfTheBackupIsNotSafelyOnTheMac() throws {
        try makeLibrary()
        let original = try Data(contentsOf: database)
        defer { chmod(backups.path, 0o755) }
        let library = try library { [backups] step in
            // Names can still change in this folder, but nobody can open it.
            if case .naming = step { #expect(chmod(backups.path, 0o300) == 0) }
            #expect(![.named, .begun].contains(step))
        }
        #expect(throws: (any Error).self) { try library.addSeries() }
        chmod(backups.path, 0o755)
        let isSame = try Data(contentsOf: database) == original
        #expect(isSame)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).isEmpty)
    }

    // MARK: The folder on the Kobo

    /// A Kobo knows a book by its path. With another folder, every book that is already on someone's Kobo would be new to the
    /// app: a second copy when it's copied again, and the reading place lost. So if you rename the app, this folder and the names
    /// below stay as they are. That's also why the name is in bytes here, where search and replace doesn't find it.
    @Test func theFolderOnTheKoboNeverChanges() throws {
        let name = String(decoding: [69, 115, 112, 97, 108, 105, 101, 114] as [UInt8], as: UTF8.self)
        #expect(Kobo.folderName == name)

        try put("A.kepub.epub", series: "S", number: "1")
        let folder = fake.volume.appending(path: name)
        #expect(KoboSender.exists(folder.appending(path: "A.kepub.epub")))
        try makeDatabase(["\(name)/A", "\(name) Books/A"].map { "('file:///mnt/onboard/\($0).kepub.epub', '6', 'A', 0, NULL, NULL, 0.0, NULL)" })
        #expect(try library().addSeries().updated == 1)
        let rows = try dump()
        #expect(rows.first { $0[0] == "file:///mnt/onboard/\(name)/A.kepub.epub" }?[4] == "S")
        #expect(rows.first { $0[0] == "file:///mnt/onboard/\(name) Books/A.kepub.epub" }?[4] == .some(nil))

        // What a copy that was cut off left behind.
        try Data("x".utf8).write(to: folder.appending(path: ".\(name.lowercased())-\(UUID().uuidString).part"))
        try put("B.kepub.epub", series: "S", number: "2")
        #expect(Set(try FileManager.default.contentsOfDirectory(atPath: folder.path)) == ["A.kepub.epub", "B.kepub.epub"])

        let newest = "2099-10-01 09.00.00 Kobo 0000 AB12"
        try makeBackup(newest, in: support.appending(path: "\(name)/Kobo Backups"))
        #expect(folders.search(for: []).newest?.lastPathComponent == newest)
    }
}

extension Scratch {
    /// Every file in a folder, with its contents.
    func everything(in folder: URL) throws -> [String: Data] {
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        return try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: folder.appending(path: $0))) })
    }
}
