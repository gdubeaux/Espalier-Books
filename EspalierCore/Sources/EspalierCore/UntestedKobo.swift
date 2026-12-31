import Foundation

/// The two versions that decide whether Espalier knows a Kobo's library. `nil` is one that can't be read.
public struct KoboVersions: Hashable, Sendable {
    /// Of the Kobo's software.
    let software: String?
    /// Of the library itself, from the table `DbVersion`.
    let library: String?
}

/// Espalier wasn't tested with this Kobo's software and library, so nothing was changed.
///
/// Going on takes a yes to this question, and then the same value for `KoboLibrary.addSeries(accepting:)`. So a yes is only
/// good for the versions it was about.
public struct UntestedKobo: Error, Equatable, Sendable {
    let versions: KoboVersions
    let isSoftwareTested: Bool
    /// Whether going on also gives books their names back, see `KoboLibrary.renamedBooks`.
    let fixesNames: Bool

    /// The Kobos whose library Espalier can change without asking.
    ///
    /// A pair belongs here only after both tests passed with it: adding series to a copy of a library from that version
    /// (`realLibrary`), and doing it by hand on a real Kobo and looking at the books there. Newer and older ones don't count.
    static let tested: Set<KoboVersions> = [KoboVersions(software: "4.38.23697", library: "174")]

    /// `nil` if these versions were tested.
    init?(_ versions: KoboVersions, tested: Set<KoboVersions>, fixesNames: Bool) {
        guard !tested.contains(versions) else { return nil }
        self.versions = versions
        self.fixesNames = fixesNames
        isSoftwareTested = versions.software != nil && tested.contains { $0.software == versions.software }
    }

    /// If neither version is known, only the software matters.
    private var title: String {
        guard isSoftwareTested else {
            return versions.software.map { "Espalier Books hasn’t been tested with Kobo software \($0)." } ?? "Espalier Books can’t read this Kobo’s software version."
        }
        return versions.library.map { "Espalier Books hasn’t been tested with Kobo library version \($0)." } ?? "Espalier Books can’t read this Kobo’s library version."
    }

    public var question: Question {
        fixesNames
            ? Question(title: title, detail: """
                Fix gives books their names back and adds series to the Kobo’s library. The change may not work or may damage \
                the library. Espalier Books makes a backup on this Mac first.
                """, confirm: "Fix Anyway")
            : Question(title: title, detail: """
                Adding series changes the Kobo’s library, and the change may not work or may damage it. Espalier Books makes a backup \
                on this Mac first. You can still copy books without adding series.
                """, confirm: "Add Series Anyway")
    }
}
