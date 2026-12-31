import Foundation

/// Espalier's own folders among the temporary ones, which it shares with other apps.
///
/// Their names say which run made them, so that the next start can remove what a crash left behind.
public struct WorkFolders: Sendable {
    /// What the names start with. A debug build has another one, so it never removes what the installed app is using.
    public static let name = "io.demandinggeek.kobo"

    private let temporary: URL
    private let name: String

    /// `temporary` is the temporary folder and `name` is `WorkFolders.name`, except in tests and debug builds.
    public init(in temporary: URL, name: String) {
        self.temporary = temporary
        self.name = name
    }

    private var process: pid_t { ProcessInfo.processInfo.processIdentifier }

    /// For the working copies of books in this run.
    public var books: URL { temporary.appending(path: "\(name)-work-\(process)", directoryHint: .isDirectory) }

    /// For one look at a copy of a Kobo's library.
    var newCheck: URL { temporary.appending(path: "\(name)-check-\(process)-\(UUID().uuidString)", directoryHint: .isDirectory) }

    /// Removes the folders of runs that are gone, and nothing else.
    public func removeLeftovers(isRunning: (pid_t) -> Bool) {
        Leftovers.remove(in: temporary, process: process(in:), isRunning: isRunning)
    }

    private func process(in folder: String) -> pid_t? {
        guard folder.hasPrefix(name + "-") else { return nil }
        let rest = folder.dropFirst(name.count + 1)
        if let match = rest.wholeMatch(of: /work-(\d+)/) { return Leftovers.number(match.1) }
        return rest.wholeMatch(of: /check-(\d+)-[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}/).flatMap { Leftovers.number($0.1) }
    }
}
