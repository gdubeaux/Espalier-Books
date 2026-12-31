import Foundation

/// What to do with books that are already on the Kobo, while several are copied one after the other.
public struct ReplaceAnswers: Sendable {
    public enum Step: Equatable, Sendable { case copy, replace, skip, ask }

    private var forOthers: Bool?
    private var copied: Set<String> = []

    public init() {}

    public func step(for place: BookPlace) -> Step {
        guard place.existing != nil else { return .copy }
        // The same book twice in the list is always a question, or one would silently replace the other.
        guard let forOthers, !copied.contains(place.name) else { return .ask }
        return forOthers ? .replace : .skip
    }

    /// Returns what to do with the book that the question was about.
    public mutating func answer(replace: Bool, sameForOthers: Bool) -> Step {
        if sameForOthers { forOthers = replace }
        return replace ? .replace : .skip
    }

    public mutating func didCopy(to place: BookPlace) { copied.insert(place.name) }
}

/// The offer to add the series of the books you copied.
public enum SeriesOffer {
    /// Whether it's still there after an attempt that ended like this. It is if nothing was tried yet: after Cancel, or while
    /// there is a second Kobo.
    public static func stays(after error: (any Error)?) -> Bool {
        error is UntestedKobo || error as? EspalierError == .severalKobosForLibrary
    }
}

/// The Kobos that got books with a series and don't have it in their library yet. Each has its own reminder, so that adding series
/// on one doesn't end the reminder for another.
public struct SeriesReminders: Equatable, Sendable {
    /// How the settings keep them.
    public private(set) var kobos: [String]
    /// The volumes that got their first books since they were connected. The Kobo adds books only after it's ejected.
    private var waiting: Set<String> = []

    public init(_ kobos: [String] = []) { self.kobos = kobos }

    /// The end of its serial number. Without one, its name has to do.
    private static func key(_ kobo: Kobo) -> String { kobo.serialEnding.map { "Kobo \($0)" } ?? kobo.name }

    public func has(_ kobo: Kobo) -> Bool { kobos.contains(Self.key(kobo)) }

    /// Whether the Kobo hasn't been away since it got the books, so there is nothing to add yet.
    public func isWaiting(_ kobo: Kobo) -> Bool { waiting.contains(Self.path(kobo.volume)) }

    public mutating func set(_ isPending: Bool, for kobo: Kobo) {
        guard isPending else {
            kobos.removeAll { $0 == Self.key(kobo) }
            waiting.remove(Self.path(kobo.volume))
            return
        }
        // Books from before are ready, whatever comes after them.
        guard !has(kobo) else { return }
        kobos.append(Self.key(kobo))
        waiting.insert(Self.path(kobo.volume))
    }

    /// The volume with this path is gone: ejected or unplugged.
    public mutating func left(_ volume: URL) { waiting.remove(Self.path(volume)) }

    private static func path(_ volume: URL) -> String { volume.standardizedFileURL.path }
}

func books(_ count: Int) -> String { count == 1 ? "1 book" : "\(count) books" }

extension Notice {
    /// How work on a list of books ended. `summary` is about the ones that are done. `nil` if there is nothing to say.
    public static func ended(done: Int, failed: Int, stopped: Bool, summary: (Int) -> String) -> Notice? {
        let summary = done > 0 ? summary(done) : nil
        if failed > 0 {
            let problem = failed == 1 ? "1 book failed. The reason is in the list." : "\(failed) books failed. The reasons are in the list."
            return .problem([summary, problem].compactMap(\.self).joined(separator: " "))
        }
        let parts = [stopped ? "Stopped." : nil, summary].compactMap(\.self)
        return parts.isEmpty ? nil : .info(parts.joined(separator: " "))
    }

    /// After books were copied. `hasSeries` if the Kobo's library still needs the series of any of them.
    public static func copied(_ count: Int, hasSeries: Bool) -> String {
        "Copied \(books(count)). " + (!hasSeries ? "Eject the Kobo before you unplug it."
            : count == 1 ? "Eject the Kobo so it adds the book, then reconnect it to add the series."
                         : "Eject the Kobo so it adds them, then reconnect it to add the series.")
    }
}

/// Remembers which books a Kobo didn't have in its library, for as long as the app runs. If they still aren't there after the
/// Kobo was away, it had its chance to add them, and ejecting it once more won't help.
public struct MissingBooks: Sendable {
    private struct Miss {
        let kobo: Kobo
        let books: Set<String>
        var wasAway = false
    }

    private var misses: [Miss] = []
    /// Whether the last notice asks to eject the Kobo and connect it again.
    public private(set) var asksToReconnect = false

    public init() {}

    /// The volume with this path is gone: ejected or unplugged.
    public mutating func left(_ volume: URL) {
        for index in misses.indices where misses[index].kobo.volume.standardizedFileURL.path == volume.standardizedFileURL.path {
            misses[index].wasAway = true
        }
    }

    /// What to say after adding series.
    public mutating func notice(for outcome: KoboLibrary.Outcome, on kobo: Kobo) -> Notice {
        // It can come back at another path, but not with another name and number.
        let old = misses.firstIndex { $0.kobo.name == kobo.name && $0.kobo.serialEnding == kobo.serialEnding }.map { misses.remove(at: $0) }
        let isStillMissing = old.map { $0.wasAway && outcome.notFound.isSubset(of: $0.books) } ?? false
        if !outcome.notFound.isEmpty { misses.append(Miss(kobo: kobo, books: outcome.notFound, wasAway: isStillMissing)) }
        asksToReconnect = !outcome.notFound.isEmpty && !isStillMissing
        return outcome.notice(isStillMissing: isStillMissing)
    }
}

extension KoboLibrary.Outcome {
    func notice(isStillMissing: Bool) -> Notice {
        var parts: [String] = []
        if restored > 0 { parts.append("Gave \(books(restored)) the right file name again.") }
        if updated > 0 { parts.append("Added the series of \(books(updated)).") }
        guard notFound.isEmpty else {
            parts.append(Self.missing(notFound.count, isStillMissing: isStillMissing, hasOthers: updated > 0))
            return .problem(parts.joined(separator: " "))
        }
        if updated > 0 { parts.append("Eject the Kobo to see it.") }
        if parts.isEmpty {
            parts.append(unchanged > 0 ? "The series on the Kobo are already up to date."
                                       : "None of the books in the Kobo’s \(Kobo.folderName) folder has a series.")
        }
        return .info(parts.joined(separator: " "))
    }

    private static func missing(_ count: Int, isStillMissing: Bool, hasOthers: Bool) -> String {
        switch (isStillMissing, hasOthers, count == 1) {
        case (false, _, true): """
            The Kobo hasn’t added 1 book to its library yet. Eject the Kobo, wait until it has added the book, then connect it \
            and try again.
            """
        case (false, _, false): """
            The Kobo hasn’t added \(count) books to its library yet. Eject it, wait until it has added them, then connect it \
            and try again.
            """
        case (true, false, true): """
            Espalier Books can’t find this book in the Kobo’s library. This Kobo’s software may list it in a way Espalier Books \
            doesn’t know. Nothing in the library was changed.
            """
        case (true, false, false): """
            Espalier Books can’t find these books in the Kobo’s library. This Kobo’s software may list them in a way Espalier Books doesn’t \
            know. Nothing in the library was changed.
            """
        case (true, true, true): """
            Espalier Books can’t find 1 other book in the Kobo’s library. This Kobo’s software may list it in a way Espalier Books doesn’t \
            know. Nothing was changed for that book.
            """
        case (true, true, false): """
            Espalier Books can’t find the others in the Kobo’s library. This Kobo’s software may list them in a way Espalier Books doesn’t \
            know. Nothing was changed for those.
            """
        }
    }
}
