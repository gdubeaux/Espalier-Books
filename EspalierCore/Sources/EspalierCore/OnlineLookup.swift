import Foundation

/// A series a book may belong to, and its place in it.
public struct SeriesOption: Hashable, Sendable {
    public var name: String
    public var number: String

    var key: String { OnlineLookup.fold(name) }

    /// As people see it: "Oz · 2".
    public var label: String { number.isEmpty ? "\(name), no number" : "\(name) · \(number)" }
}

/// What Wikidata says about one book.
public struct BookMatch: Equatable, Sendable {
    public enum Field: CaseIterable, Sendable { case title, series }

    /// Why it may be another book.
    enum Doubt: Sendable { case onlyPartOfTheTitle, noAuthorToCompare, notFoundOnline }

    var title = ""
    /// Best first.
    public internal(set) var series: [SeriesOption] = []
    var doubt: Doubt?

    var isEmpty: Bool { title.isEmpty && series.isEmpty }

    /// What to ask or say if it isn't sure that this is the book.
    public var question: String? {
        switch doubt {
        case nil: nil
        case .onlyPartOfTheTitle: "Is it “\(title)”? If so, select the checkbox."
        case .noAuthorToCompare: "This book has no author to compare. Is it “\(title)”? If so, select the checkbox."
        case .notFoundOnline: "Not found online. The series comes from the book’s title."
        }
    }

    /// The edit that brings the chosen fields into a book. Details the book already has stay, unless `replacing`.
    public func edit(for book: BookMetadata, series option: SeriesOption?, fields: Set<Field>, replacing: Bool) -> MetadataEdit {
        var edit = MetadataEdit()
        if fields.contains(.title), !title.isEmpty, title != book.title { edit.title = title }
        if fields.contains(.series), let option {
            if replacing || book.series.isEmpty {
                if option.name != book.series { edit.series = option.name }
                if option.number != book.seriesNumber { edit.seriesNumber = option.number }
            } else if book.seriesNumber.isEmpty, !option.number.isEmpty, option.key == OnlineLookup.fold(book.series) {
                edit.seriesNumber = option.number
            }
        }
        return edit
    }

    /// Picks a series for each book. Books looked up together often share one, so the name most of them have wins.
    public static func preferredSeries(in matches: [BookMatch?]) -> [SeriesOption?] {
        var votes: [String: Int] = [:]
        for match in matches {
            for key in Set((match?.series ?? []).filter { !$0.number.isEmpty }.map(\.key)) { votes[key, default: 0] += 1 }
        }
        return matches.map { match in
            let options = match?.series ?? []
            let numbered = options.filter { !$0.number.isEmpty }
            let most = numbered.compactMap { votes[$0.key] }.max()
            return numbered.first { votes[$0.key] == most } ?? options.first
        }
    }
}

/// Why a book couldn't be looked up.
public enum LookupProblem: Error, Equatable, Sendable {
    /// This Mac has no connection.
    case offline
    /// Wikidata can't be reached, whichever book is asked about.
    case unreachable
    /// No answer about this book. It can be only this one, for example if the search takes too long.
    case noAnswer
}

/// Finds the series of a book in Wikidata, which is free and needs no account. It gets the title, the language and, if the
/// title isn't enough, the last name of the first author.
public struct OnlineLookup: Sendable {
    public typealias Load = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let app: AppInfo
    private let load: Load
    /// Waits before the second try. Tests don't.
    private let wait: @Sendable (Duration) async throws -> Void

    public init(app: AppInfo) { self.init(app: app, load: Self.download) { try await Task.sleep(for: $0) } }

    init(app: AppInfo, load: @escaping Load, wait: @escaping @Sendable (Duration) async throws -> Void = { _ in }) {
        self.app = app
        self.load = load
        self.wait = wait
    }

    /// `nil` if nothing is known about the book. Throws only a `LookupProblem`, or `CancellationError`.
    public func match(for book: BookMetadata) async throws -> BookMatch? {
        let wanted = Wanted(book)
        var found = try await searchWikidata(wanted)
        try Task.checkCancellation()

        let isSure = found.contains(where: \.isSure)
        found = found.filter { $0.isSure == isSure }
        var match = BookMatch()
        match.title = found.first?.title ?? ""
        match.doubt = found.isEmpty ? .notFoundOnline : isSure ? nil : wanted.authors.isEmpty ? .noAuthorToCompare : .onlyPartOfTheTitle

        var options = found.flatMap(\.series)
        if !wanted.parsed.series.isEmpty { options.append(SeriesOption(name: wanted.parsed.series, number: wanted.parsed.number)) }
        var seen: Set<String> = []
        options = options.filter { seen.insert("\($0.key)|\($0.number)").inserted }
        // An unnumbered series is only useful if nothing better was found.
        match.series = options.filter { !$0.number.isEmpty } + options.filter(\.number.isEmpty)
        return match.isEmpty ? nil : match
    }

    // MARK: Comparing

    struct Wanted: Sendable {
        let parsed: SeriesTitle
        let title: String
        let authors: [String]
        let language: String

        init(_ book: BookMetadata) {
            title = XMLText.line(book.title)
            parsed = SeriesTitle(book.title)
            authors = OnlineLookup.isUnknown(book.authors) ? [] : AuthorCleanup.names(in: book.authors)
            let code = book.language.lowercased().prefix { $0 != "-" && $0 != "_" }
            // Some books say "eng" or "fre" instead of "en" or "fr".
            let old = ["fre": "fr", "ger": "de", "dut": "nl", "gre": "el", "rum": "ro", "cze": "cs", "chi": "zh"]
            language = code.wholeMatch(of: /[a-z]{2,3}/) == nil || code == "und" ? "en"
                : old[String(code)] ?? Locale.LanguageCode(String(code)).identifier(.alpha2) ?? String(code)
        }

        var surname: String? {
            authors.first.map { AuthorSort.sortName(for: $0).prefix { $0 != "," } }.map(String.init)
        }

        /// The title to search for, then its parts in case the whole isn't known.
        var queries: [String] {
            let main = OnlineLookup.withoutBrackets(parsed.title)
            let parts = OnlineLookup.parts(of: main)
            var seen: Set<String> = []
            return ([main] + (parts.count > 1 ? [parts.last!, parts[0]] : []))
                .map { String($0.replacing("’", with: "'").prefix(150)) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
        }
    }

    struct Candidate: Sendable {
        var title: String
        var series: [SeriesOption] = []
        var isSure: Bool
    }

    static func fold(_ text: String) -> String {
        let text = text.lowercased().replacing("œ", with: "oe").replacing("æ", with: "ae").replacing("ß", with: "ss")
            .replacing("&", with: " and ").replacing("'", with: "").replacing("’", with: "")
            .folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: nil)
        return text.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
    }

    public static func isUnknown(_ authors: String) -> Bool {
        ["", "unknown", "unknown author", "inconnu", "auteur inconnu", "anonymous"].contains(fold(authors))
    }

    static func withoutBrackets(_ title: String) -> String {
        let short = XMLText.line(title.replacing(/\s*[(\[][^()\[\]]*[)\]]/, with: ""))
        return short.isEmpty ? title : short
    }

    static func parts(of title: String) -> [String] {
        title.split(separator: /\s*:\s+|\s+[\-–—]\s+/).map { XMLText.line(String($0)) }.filter { !$0.isEmpty }
    }

    /// Whether two titles are the same book: surely, perhaps (`false`), or not (`nil`).
    static func compare(_ a: String, _ b: String) -> Bool? {
        let (x, y) = (SeriesTitle(a), SeriesTitle(b))
        if !x.number.isEmpty, !y.number.isEmpty, x.number != y.number { return nil }
        func whole(_ raw: String, _ parsed: SeriesTitle) -> Set<String> {
            Set([raw, withoutBrackets(raw), parsed.title, withoutBrackets(parsed.title)].map(fold)).subtracting([""])
        }
        let (all, others) = (whole(a, x), whole(b, y))
        if !all.isDisjoint(with: others) { return true }
        let (p, q) = (parts(of: withoutBrackets(x.title)).map(fold), parts(of: withoutBrackets(y.title)).map(fold))
        // "Mistborn: The Final Empire" is "The Final Empire", but "Dune: House Atreides" isn't "Dune".
        if p.count > 1, others.contains(p.last!) { return true }
        if q.count > 1, all.contains(q.last!) { return true }
        if p.count > 1, others.contains(p[0]) { return false }
        if q.count > 1, all.contains(q[0]) { return false }
        return nil
    }

    /// Whether one of the names is the same person, whichever way it's written: "Corey, James S.A.", "J. K. Rowling".
    static func sharesAuthor(_ names: [String], _ others: [String]) -> Bool {
        func words(_ name: String) -> Set<String> {
            let all = fold(name).split(separator: " ").map(String.init)
            let long = all.filter { $0.count > 2 }
            return Set(long.isEmpty ? all : long)
        }
        return names.contains { name in
            let a = words(name)
            return others.contains { other in
                let b = words(other)
                return !a.isEmpty && !b.isEmpty && (a.isSubset(of: b) || b.isSubset(of: a))
            }
        }
    }

    /// Whether a candidate is the wanted book. Without an author to compare, it's never sure.
    private static func isMatch(_ wanted: Wanted, title: String, alias: Bool = false, authors: [String]) -> Bool? {
        guard wanted.authors.isEmpty || sharesAuthor(wanted.authors, authors) else { return nil }
        let same = alias ? true : compare(wanted.title, title)
        return wanted.authors.isEmpty ? same.map { _ in false } : same
    }

    // MARK: Wikidata

    private struct Rows: Decodable {
        struct Results: Decodable { var bindings: [[String: Value]] }
        struct Value: Decodable { var value: String }
        var results: Results
    }

    private func searchWikidata(_ wanted: Wanted) async throws -> [Candidate] {
        var found: [Candidate] = []
        // Series only: a sure match without one may be a single edition, while the book itself has it.
        func isDone() -> Bool { found.contains { $0.isSure && $0.series.contains { !$0.number.isEmpty } } }
        for (index, query) in wanted.queries.enumerated() {
            // The database's own idea of an equal title only counts for the full title, not for a part of it.
            let data = try await answer(from: Self.wikidataURL(query, language: wanted.language))
            found += try Self.readWikidata(data, wanted, trustsAliases: index == 0)
            if isDone() { break }
            // Many things are called "Serpent", so the book may not be among the first ones. The author narrows it down.
            if index == 0, let surname = wanted.surname {
                let data = try await answer(from: Self.wikidataURL(query, surname: surname, language: wanted.language))
                found += try Self.readWikidata(data, wanted, trustsAliases: true)
                if isDone() { break }
            }
            if found.contains(where: \.isSure) { break }
        }
        return found
    }

    /// Finds things by the start of their name or, with a surname, by all the words in their entry.
    static func wikidataURL(_ title: String, surname: String? = nil, language: String) -> URL {
        // Only words, since punctuation has a meaning in this kind of search.
        let words = "\(title) \(surname ?? "")".split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
        let search = surname == nil
            ? "wikibase:api \"EntitySearch\"; mwapi:search \"@TITLE@\"; mwapi:language \"\(language)\"; mwapi:limit \"20\". ?b wikibase:apiOutputItem mwapi:item."
            : "wikibase:api \"Search\"; mwapi:srsearch \"\(words)\"; mwapi:srlimit \"30\". ?b wikibase:apiOutputItem mwapi:title."
        let text = title.unicodeScalars.map { scalar in
            switch scalar {
            case "\"": "\\\""
            case "\\": "\\\\"
            default: scalar.value < 0x20 ? " " : String(scalar)
            }
        }.joined()
        let query = """
        SELECT ?b ?bLabel ?aLabel ?sLabel ?n ?exact WHERE {
         SERVICE wikibase:mwapi { bd:serviceParam wikibase:endpoint "www.wikidata.org"; 
          \(search.replacing("@TITLE@", with: text)) }
         ?b wdt:P50 ?a.
         OPTIONAL { ?b p:P179 ?st. ?st ps:P179 ?s. OPTIONAL { ?st pq:P1545 ?n } }
         BIND(EXISTS { ?b rdfs:label|skos:altLabel ?any. FILTER(LCASE(STR(?any)) = LCASE("\(text)")) } AS ?exact)
         SERVICE wikibase:label { bd:serviceParam wikibase:language "\(language),mul,en". }
        } LIMIT 200
        """
        return url("https://query.wikidata.org/sparql", ["query": query, "format": "json"])
    }

    static func readWikidata(_ data: Data, _ wanted: Wanted, trustsAliases: Bool) throws -> [Candidate] {
        guard let rows = try? JSONDecoder().decode(Rows.self, from: data).results.bindings else { throw LookupProblem.noAnswer }
        var order: [String] = []
        var books: [String: [[String: String]]] = [:]
        for row in rows.map({ $0.mapValues(\.value) }) {
            guard let id = row["b"] else { continue }
            if books[id] == nil { order.append(id) }
            books[id, default: []].append(row)
        }
        func label(_ text: String?) -> String {
            guard let text, text.wholeMatch(of: /Q\d+/) == nil else { return "" }
            return XMLText.line(text)
        }
        return order.compactMap { id in
            let rows = books[id]!
            let title = label(rows[0]["bLabel"])
            guard let isSure = isMatch(wanted, title: title, alias: trustsAliases && rows[0]["exact"] == "true",
                                       authors: rows.map { label($0["aLabel"]) }),
                  // Without a title, there is nothing to ask about.
                  isSure || !title.isEmpty else { return nil }
            var series: [SeriesOption] = []
            for row in rows {
                let name = label(row["sLabel"])
                let number = row["n"].flatMap { $0.wholeMatch(of: /\d{1,3}([.,]\d{1,2})?/) }.map { SeriesTitle.plain($0.0) } ?? ""
                let option = SeriesOption(name: name, number: number)
                if !name.isEmpty, !series.contains(option) { series.append(option) }
            }
            // Pen names and their owners are all listed as authors, so the author isn't taken from here.
            return Candidate(title: title, series: series, isSure: isSure)
        }
    }

    // MARK: Network

    private static func url(_ base: String, _ query: [String: String]) -> URL {
        var parts = URLComponents(string: base)!
        parts.queryItems = query.sorted { $0.key < $1.key }.map(URLQueryItem.init)
        // A plus sign would be read as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacing("+", with: "%2B")
        return parts.url!
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 40
        return URLSession(configuration: configuration)
    }()

    private static let download: Load = { try await session.data(for: $0, delegate: NoRedirects()) }

    /// A book's title goes to Wikidata and nowhere else.
    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest) async -> URLRequest? { nil }
    }

    /// Gets a page, waiting and trying once more if the server is busy.
    private func answer(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.setValue(app.userAgent, forHTTPHeaderField: "User-Agent")
        // Otherwise macOS would send your list of languages.
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        var isRetry = false
        while true {
            let data: Data, response: URLResponse
            do { (data, response) = try await load(request) } catch {
                try Task.checkCancellation()
                throw Self.problem(error)
            }
            let http = response as? HTTPURLResponse
            switch http?.statusCode ?? 0 {
            case 200:
                guard data.count <= 20_000_000 else { throw LookupProblem.noAnswer }
                return data
            case let status where !isRetry && [403, 429, 502, 503, 504].contains(status):
                let seconds = http?.value(forHTTPHeaderField: "Retry-After").flatMap(Double.init) ?? 5
                try await wait(.seconds(min(max(seconds, 1), 20)))
                isRetry = true
            case 300..<400, 401, 403, 407, 429, 502, 503: throw LookupProblem.unreachable
            // The search for this book can have failed or taken too long.
            default: throw LookupProblem.noAnswer
            }
        }
    }

    private static func problem(_ error: Error) -> LookupProblem {
        switch (error as? URLError)?.code {
        case .notConnectedToInternet, .dataNotAllowed, .internationalRoamingOff, .callIsActive: .offline
        case .timedOut, .networkConnectionLost, .cannotParseResponse, .badServerResponse: .noAnswer
        default: .unreachable
        }
    }
}
