/// The books being looked up: what was found for each, which ones are ticked, and what goes in.
public struct LookupList: Sendable {
    public enum State: Equatable, Sendable {
        case waiting, searching, found(BookMatch), notFound, noAnswer
        /// The search ended before this book.
        case leftOut
    }

    public struct Entry: Sendable {
        public let book: BookMetadata
        public fileprivate(set) var state = State.waiting
        fileprivate var preferred: SeriesOption?
        /// The series and the tick that you chose yourself.
        fileprivate var picked: SeriesOption?
        fileprivate var choice: Bool?

        public var match: BookMatch? { if case .found(let match) = state { match } else { nil } }

        public var series: SeriesOption? { picked ?? preferred }

        /// The line under the title, unless there is a series to show.
        public var note: String? {
            switch state {
            case .waiting: "Waiting"
            case .searching: "Looking…"
            case .found(let match): match.series.isEmpty ? "No series found" : nil
            case .notFound: "Not found. Check the title and author in the inspector, then look it up again."
            case .noAnswer: "Wikidata didn’t answer for this book. Look it up again later."
            case .leftOut: nil
            }
        }
    }

    public private(set) var entries: [Entry]
    public var fields: Set<BookMatch.Field> = [.series]
    public var replaces = false
    public private(set) var isSearching = true
    private var problem: LookupProblem?

    public init(_ books: [BookMetadata]) { entries = books.map { Entry(book: $0) } }

    /// How high the window opens, in points: enough for these books, and never more than it takes to see a few. It only depends on
    /// their number, so nothing jumps during the search. Longer lists scroll.
    public static func height(for count: Int) -> Double { min(230 + 78 * Double(max(count, 1)), 540) }

    // MARK: Searching

    public var doneCount: Int { entries.count { $0.state != .waiting && $0.state != .searching } }

    public mutating func start(_ index: Int) { entries[index].state = .searching }

    /// Takes in what came back for a book. Returns whether to go on with the next one: without a connection, the others would
    /// only fail in the same way. No answer about one book can be about that book. About two in a row, it isn't.
    public mutating func finish(_ index: Int, _ result: Result<BookMatch?, any Error>) -> Bool {
        switch result {
        case .success(let match):
            entries[index].state = match.map(State.found) ?? .notFound
            for (index, option) in BookMatch.preferredSeries(in: entries.map(\.match)).enumerated() { entries[index].preferred = option }
        case .failure(let error):
            let problem = error as? LookupProblem ?? .noAnswer
            if problem == .noAnswer, index == 0 || entries[index - 1].state != .noAnswer {
                entries[index].state = .noAnswer
            } else {
                entries[index].state = .leftOut
                self.problem = problem == .offline ? .offline : .unreachable
            }
        }
        return problem == nil
    }

    public mutating func end() {
        isSearching = false
        for index in entries.indices where entries[index].state == .waiting { entries[index].state = .leftOut }
    }

    /// Under the list, once, if the search ended early.
    public var notice: String? {
        switch problem {
        case nil: nil
        case .offline: "This Mac isn’t online. Connect to the internet, then look up the books again."
        case _ where entries.contains { $0.match != nil }:
            "Wikidata didn’t answer for every book. You can add what was found, and look up the others again later."
        default: "Wikidata didn’t answer. Look up the books again later."
        }
    }

    /// What VoiceOver says when the search ends.
    public var spokenResult: String {
        let found = ticked.count
        // Without a tick, some can still wait for a yes.
        return notice ?? (found == 0 ? "Finished. No details are selected. The list says what was found for each book."
            : "Finished. There are details to add to \(books(found)).")
    }

    // MARK: Choosing

    public mutating func pick(_ option: SeriesOption?, for index: Int) { entries[index].picked = option }

    public func edit(for index: Int) -> MetadataEdit {
        let entry = entries[index]
        return entry.match?.edit(for: entry.book, series: entry.series, fields: fields, replacing: replaces) ?? MetadataEdit()
    }

    /// Whether there is anything to tick.
    public func canAdd(_ index: Int) -> Bool { !edit(for: index).isEmpty }

    /// Only what really goes in is ticked. Your own choice is kept for when there is something to add again. Without one, the
    /// sure ones are ticked.
    public func isTicked(_ index: Int) -> Bool {
        canAdd(index) && (entries[index].choice ?? (entries[index].match?.doubt == nil))
    }

    public mutating func tick(_ isTicked: Bool, _ index: Int) { entries[index].choice = isTicked }

    public var ticked: [Int] { entries.indices.filter(isTicked) }

    /// What goes in, at the right of each book.
    public func summary(for index: Int) -> String? {
        guard let match = entries[index].match else { return nil }
        let edit = edit(for: index)
        let hasSeries = edit.series != nil || edit.seriesNumber != nil
        if let title = edit.title { return "Changes the title to “\(title)”\(hasSeries ? " and adds series" : "")" }
        return hasSeries ? "Adds series" : match.series.isEmpty ? nil : "Nothing to add"
    }

    public var button: String {
        switch ticked.count {
        case 0: "Add Details"
        case 1: "Add to 1 Book"
        case let count: "Add to \(count) Books"
        }
    }
}

extension Notice {
    /// Back in the main window.
    public static func addedDetails(to count: Int) -> Notice {
        .info(count == 1 ? "Added details to 1 book. Check them, then copy or save it."
                         : "Added details to \(count) books. Check them, then copy or save them.")
    }
}
