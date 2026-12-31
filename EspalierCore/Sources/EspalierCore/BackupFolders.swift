import Foundation

/// Where the backups of Kobo libraries are on this Mac. Nothing else knows these paths.
public struct BackupFolders: Equatable, Sendable {
    /// Backups stand directly in this folder. Its name isn't the app's, so that it stays the same whatever the app is called,
    /// and no other app uses it.
    let current: URL
    /// An older place for backups. Nothing in it is ever written, moved or deleted. It's only for finding the newest backup.
    private let earlier: URL
    private let home: URL

    /// `support` is the Application Support folder and `home` the home folder, except in tests.
    public init(support: URL, home: URL) {
        current = support.appending(path: "io.demandinggeek.kobo-backups", directoryHint: .isDirectory)
        earlier = support.appending(path: "Espalier/Kobo Backups", directoryHint: .isDirectory)
        self.home = home
    }

    /// The path of the folder for backups as people see it, such as "~/Library/…".
    public var path: String { path(of: current) }

    private func path(of folder: URL) -> String {
        func plain(_ url: URL) -> String {
            let path = url.path(percentEncoded: false)
            return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        }
        let path = plain(folder), start = plain(home) + "/"
        return path.hasPrefix(start) ? "~/" + path.dropFirst(start.count) : path
    }

    // MARK: Finding

    public struct Search: Equatable, Sendable {
        /// What is known about the Kobo that the backup is from.
        enum Origin: Sendable {
            /// No Kobo is connected, so there is nothing to compare it with. Also if there is no backup.
            case any
            case thisKobo
            /// Its name says nothing about the Kobo, and there is none that is surely from this one.
            case unnamed
            /// It isn't certain which Kobo is the right one, so it may be from another.
            case uncertain
            /// There are backups, but each one says that it's from another Kobo.
            case onlyOthers
        }

        /// The folder of the newest backup that fits.
        public let newest: URL?
        /// Folders that couldn't be looked at, at most one for each place, as people see them.
        let unreadable: [String]
        var origin = Origin.any

        /// Also part of the message about a damaged library.
        static let noneFromThisKobo = """
            Espalier Books couldn’t find a backup of this Kobo’s library on this Mac. If you added series to this Kobo on another \
            Mac, look for a backup there.
            """

        /// What to say about it, or `nil` if there is nothing to say.
        public var notice: Notice? { newest == nil ? missing : found }

        private var found: Notice? {
            let unnamed = "Finder shows a backup that doesn’t say which Kobo it’s from. Use it only if it’s from this Kobo."
            guard let folder = unreadable.first else {
                return switch origin {
                case .any, .thisKobo, .onlyOthers: nil
                case .unnamed: .info(unnamed)
                case .uncertain:
                    .info("Finder shows the newest backup on this Mac, which may be from another Kobo. Use it only on the Kobo it came from.")
                }
            }
            // A newer one can be in that folder, or be from another Kobo.
            let shown = switch origin {
            case .any, .onlyOthers: "Finder shows the newest backup Espalier Books could read."
            case .thisKobo: "Finder shows a backup of this Kobo’s library."
            case .unnamed: unnamed
            case .uncertain: "Finder shows a backup that may be from another Kobo. Use it only on the Kobo it came from."
            }
            return .problem("""
                \(shown) Espalier Books couldn’t open \(folder), so there may be others there. Check that folder’s permissions in \
                Finder, then try again.
                """)
        }

        private var missing: Notice {
            switch unreadable.count {
            case 0 where origin == .onlyOthers: .info(Self.noneFromThisKobo)
            case 0: .info("No backups. Espalier Books makes one before each change to the Kobo’s library.")
            case 1:
                .problem("""
                    Espalier Books couldn’t open \(unreadable[0]), so it can’t tell if you have backups. Check that folder’s \
                    permissions in Finder, then try again.
                    """)
            default:
                .problem("""
                    Espalier Books couldn’t open \(unreadable[0]) or \(unreadable[1]), so it can’t tell if you have backups. Check both \
                    folders’ permissions in Finder, then try again.
                    """)
            }
        }
    }

    /// Looks for the newest backup in both places, for the Kobos that are connected. With only one, it prefers a backup of that
    /// Kobo, then one that doesn't say which Kobo it's from, and never takes one of another. The Kobo's serial number is read again
    /// now, as for a new backup. If that fails, the one from when it was connected has to do.
    public func search(for kobos: [Kobo]) -> Search {
        let newest = search { _ in true }
        guard let kobo = kobos.first, newest.newest != nil else { return newest }
        func known(_ search: Search, _ origin: Search.Origin) -> Search {
            var search = search
            search.origin = origin
            return search
        }
        guard kobos.count == 1 else { return known(newest, .uncertain) }
        // This is also how a backup of a Kobo is named whose number couldn't be read.
        let unnamed = search { !KoboBackup.saysWhichKobo($0) }
        guard let serialEnding = Kobo.serialEnding(of: kobo.volume) ?? kobo.serialEnding else {
            return unnamed.newest == nil ? known(newest, .uncertain) : known(unnamed, .unnamed)
        }
        let own = search { $0.contains(KoboBackup.mark(serialEnding)) }
        if own.newest != nil { return known(own, .thisKobo) }
        return known(unnamed, unnamed.newest == nil ? .onlyOthers : .unnamed)
    }

    private func search(_ isWanted: (String) -> Bool) -> Search {
        var newest: (place: URL, name: String)?
        var unreadable: [String] = []
        for place in [current, earlier] {
            let found = Self.look(in: place)
            if let name = found.names.last(where: isWanted), newest.map({ $0.name < name }) ?? true { newest = (place, name) }
            if let folder = found.unreadable { unreadable.append(path(of: folder)) }
        }
        return Search(newest: newest.map { $0.place.appending(path: $0.name, directoryHint: .isDirectory) }, unreadable: unreadable)
    }

    /// The names of the whole backups in a folder, the oldest first. `unreadable` is that folder, or one with a backup's name in
    /// it, if macOS doesn't let Espalier look inside. A folder that doesn't exist is only empty.
    private static func look(in place: URL) -> (names: [String], unreadable: URL?) {
        guard ItemKind(at: place) != .missing else { return ([], nil) }
        guard let all = try? FileManager.default.contentsOfDirectory(atPath: place.path) else { return ([], place) }
        var names: [String] = []
        var unreadable: URL?
        for name in all.filter(KoboBackup.isName).sorted() {
            let folder = place.appending(path: name, directoryHint: .isDirectory)
            switch ItemKind(at: place.appending(path: name, directoryHint: .notDirectory)) {
            case .folder: break
            case .unknown: return (names, place)
            default: continue
            }
            switch ItemKind(at: folder.appending(path: KoboBackup.libraryName)) {
            case .file: names.append(name)
            case .unknown: unreadable = folder
            default: continue
            }
        }
        return (names, unreadable)
    }

    // MARK: Cleaning up

    /// Keeps the last ten backups of the same Kobo, and always this one. The ones of other Kobos stay, and so do those that don't
    /// say which Kobo they are from. Does nothing if the folder is a link, or if anything in it can't be looked at.
    func removeOlder(than backup: KoboBackup) {
        guard let mark = backup.mark, ItemKind(at: current) == .folder else { return }
        let found = Self.look(in: current)
        guard found.unreadable == nil else { return }
        let own = found.names.filter { $0.contains(mark) }
        for name in own.dropLast(KoboBackup.numberToKeep) where name != backup.folder.lastPathComponent {
            try? FileManager.default.removeItem(at: current.appending(path: name, directoryHint: .notDirectory))
        }
    }

    /// Removes backups that a crash left unfinished. They are always from before any change to the Kobo.
    public func removeUnfinished(isRunning: (pid_t) -> Bool) {
        Leftovers.remove(in: current, process: KoboBackup.processOfUnfinished, isRunning: isRunning)
    }
}
