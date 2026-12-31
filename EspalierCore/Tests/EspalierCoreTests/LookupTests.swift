@testable import EspalierCore
import Foundation
import Testing

private func book(_ title: String, _ authors: String = "", language: String = "en", series: String = "", number: String = "") -> BookMetadata {
    var book = BookMetadata()
    (book.title, book.authors, book.language, book.series, book.seriesNumber) = (title, authors, language, series, number)
    return book
}

private func rows(_ rows: [[String: String]]) -> Data {
    try! JSONSerialization.data(withJSONObject: ["results": ["bindings": rows.map { $0.mapValues { ["value": $0] } }]])
}

private let test = AppInfo(name: "Test", version: "1.2")

private func reply(_ status: Int, _ data: Data = Data(), to request: URLRequest, _ headers: [String: String] = [:]) -> (Data, URLResponse) {
    (data, HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!)
}

/// Wikidata with one answer for everything.
private func lookup(_ data: Data) -> OnlineLookup { OnlineLookup(app: test, load: { reply(200, data, to: $0) }) }

@Suite struct SeriesTitleTests {
    @Test(arguments: [
        ("The Way of Kings (The Stormlight Archive, Book 1)", "The Way of Kings", "The Stormlight Archive", "1"),
        ("Still Life (Chief Inspector Gamache #1)", "Still Life", "Chief Inspector Gamache", "1"),
        ("L'Assassin royal (Tome 1) - L'Apprenti assassin", "L'Apprenti assassin", "L'Assassin royal", "1"),
        ("Les Lames du Cardinal, T1 : Les Lames du Cardinal", "Les Lames du Cardinal", "Les Lames du Cardinal", "1"),
        ("L'Assassin royal, tome 3", "L'Assassin royal, tome 3", "L'Assassin royal", "3"),
        ("The Expanse 01 - Leviathan Wakes", "Leviathan Wakes", "The Expanse", "1"),
        ("Edgedancer (The Stormlight Archive, Book 2.5)", "Edgedancer", "The Stormlight Archive", "2.5"),
        ("01 - Leviathan Wakes", "Leviathan Wakes", "", ""),
        ("1984", "1984", "", ""), ("Catch-22", "Catch-22", "", ""), ("Fahrenheit 451", "Fahrenheit 451", "", ""),
        ("Mistborn: The Final Empire", "Mistborn: The Final Empire", "", ""), ("", "", "", ""),
    ]) func reads(_ text: String, title: String, series: String, number: String) {
        let result = SeriesTitle(text)
        #expect(result.title == title)
        #expect(result.series == series)
        #expect(result.number == number)
    }

    @Test func titlesForKobo() {
        #expect(SeriesTitle.forKobo(book("Leviathan Wakes", series: "The Expanse", number: "1")) == "The Expanse 01 – Leviathan Wakes")
        // The example in the inspector.
        #expect(SeriesTitle.forKobo(book("The Wonderful Wizard of Oz", series: "Oz", number: "1")) == "Oz 01 – The Wonderful Wizard of Oz")
        #expect(SeriesTitle.forKobo(book("X", series: "S", number: "2.5")) == "S 02.5 – X")
        #expect(SeriesTitle.forKobo(book("X", series: "S", number: "12")) == "S 12 – X")
        #expect(SeriesTitle.forKobo(book("X", series: "S")) == nil)
        #expect(SeriesTitle.forKobo(book("S 01 – X", series: "S", number: "1")) == nil)
    }

    @Test func takesTheKoboStartOffAgain() {
        for number in ["1", "2.5", "12"] {
            var sent = book("Leviathan Wakes", series: "The Expanse", number: number)
            sent.title = SeriesTitle.forKobo(sent)!
            #expect(SeriesTitle.withoutKoboStart(sent) == "Leviathan Wakes")
        }
        #expect(SeriesTitle.withoutKoboStart(book("Dune Messiah", series: "Dune")) == "Dune Messiah")
    }

    @Test func seriesOrder() {
        let books = [book("None"), book("Ten", series: "S", number: "10"), book("Two", series: "S", number: "2"),
                     book("Half", series: "S", number: "2.5"), book("Loose", series: "S"), book("Z", series: "A", number: "9")]
        let sorted = books.sorted { BookOrder.series.compare($0, $1) == .orderedAscending }
        #expect(sorted.map(\.title) == ["Z", "Two", "Half", "Ten", "Loose", "None"])
    }
}

@Suite struct LookupTests {
    @Test func comparesTitles() {
        #expect(OnlineLookup.compare("Caliban’s War", "Caliban's war") == true)
        #expect(OnlineLookup.compare("L'Œil du monde", "L'oeil du monde") == true)
        #expect(OnlineLookup.compare("Mistborn: The Final Empire", "The Final Empire") == true)
        #expect(OnlineLookup.compare("Dune", "Dune: House Atreides") == false)
        #expect(OnlineLookup.compare("L'Assassin royal, tome 3", "L'Assassin royal, tome 1") == nil)
        #expect(OnlineLookup.compare("Killing Floor", "Killing Floor & Die Trying") == nil)
    }

    @Test func comparesAuthors() {
        #expect(OnlineLookup.sharesAuthor(["Sanderson, Brandon"], ["Brandon Sanderson"]))
        #expect(OnlineLookup.sharesAuthor(["James S.A. Corey"], ["Ty Franck", "James S. A. Corey"]))
        #expect(OnlineLookup.sharesAuthor(["J. K. Rowling"], ["J.K. Rowling"]))
        #expect(!OnlineLookup.sharesAuthor(["Robert Jordan"], ["Robert Smith"]))
        #expect(!OnlineLookup.sharesAuthor(["Brandon Sanderson"], ["Trivia-On-Books"]))
    }

    @Test func findsTheSeries() async throws {
        let wikidata = rows([
            ["b": "1", "bLabel": "Mistborn", "aLabel": "Brandon Sanderson", "sLabel": "Cosmere", "exact": "true"],
            ["b": "1", "bLabel": "Mistborn", "aLabel": "Brandon Sanderson", "sLabel": "Mistborn", "n": "1", "exact": "true"],
            ["b": "2", "bLabel": "The Final Empire", "aLabel": "Someone Else", "sLabel": "Wrong", "n": "4", "exact": "true"],
            ["b": "3", "bLabel": "Q123", "aLabel": "Q9", "exact": "false"],
        ])
        let match = try #require(try await lookup(wikidata).match(for: book("The Final Empire", "Brandon Sanderson")))
        #expect(match.question == nil && match.title == "Mistborn")
        #expect(match.series.map(\.label) == ["Mistborn · 1", "Cosmere, no number"])
        #expect(try await lookup(rows([])).match(for: book("X", "A Name")) == nil)
    }

    @Test func searchesByAuthorIfTheTitleIsCommon() async throws {
        let lookup = OnlineLookup(app: test, load: { request in
            guard request.url!.absoluteString.removingPercentEncoding!.contains(#"mwapi:srsearch "Serpent Cussler""#) else {
                return reply(200, rows([]), to: request)
            }
            return reply(200, rows([["b": "1", "bLabel": "Serpent", "aLabel": "Clive Cussler", "sLabel": "The NUMA Files", "n": "1", "exact": "true"]]),
                         to: request)
        })
        let match = try await lookup.match(for: book("Serpent", "Clive Cussler and Paul Kemprecos"))
        #expect(match?.series == [SeriesOption(name: "The NUMA Files", number: "1")])
    }

    @Test func saysWhyItIsNotSure() async throws {
        let still = rows([["b": "1", "bLabel": "Still Life", "aLabel": "Louise Penny", "exact": "true"]])
        #expect(try await lookup(still).match(for: book("Still Life", "Unknown"))?.question
            == "This book has no author to compare. Is it “Still Life”? If so, select the checkbox.")
        let dune = rows([["b": "1", "bLabel": "Dune", "aLabel": "Brian Herbert", "exact": "false"]])
        #expect(try await lookup(dune).match(for: book("Dune: House Atreides", "Brian Herbert"))?.question
            == "Is it “Dune”? If so, select the checkbox.")
        let own = try await lookup(rows([])).match(for: book("Still Life (Chief Inspector Gamache #1)", "Louise Penny"))
        #expect(own?.question == "Not found online. The series comes from the book’s title.")
        #expect(own?.series == [SeriesOption(name: "Chief Inspector Gamache", number: "1")])
        // It has the wanted title in another language, but none to show.
        let nameless = rows([["b": "1", "bLabel": "Q123", "aLabel": "A Name", "exact": "true"]])
        #expect(try await lookup(nameless).match(for: book("X")) == nil)
    }

    /// Everything that leaves this Mac.
    @Test func sendsOnlyWhatItSays() async throws {
        let seen = Seen()
        for (name, agent) in [("Test", "Test/1.2 (\(AppInfo.page))"), ("Espalier Books", "Espalier-Books/1.2 (\(AppInfo.page))")] {
            seen.requests = []
            let lookup = OnlineLookup(app: AppInfo(name: name, version: "1.2"), load: { request in
                seen.requests.append(request)
                return reply(200, rows([]), to: request)
            })
            var wanted = book("A Title: Its Part", "Jane Q. Doe & Someone Else", language: "fr", series: "Secret", number: "7")
            (wanted.publisher, wanted.description) = ("Secret", "Secret")
            _ = try await lookup.match(for: wanted)
            #expect(seen.requests.count == 4, "the title, with the author, and each part")
            for request in seen.requests {
                let parts = try #require(URLComponents(url: request.url!, resolvingAgainstBaseURL: false))
                #expect(parts.scheme == "https" && parts.host == "query.wikidata.org" && parts.path == "/sparql" && parts.user == nil)
                #expect(parts.queryItems?.map(\.name) == ["format", "query"])
                #expect(request.httpMethod == "GET" && request.httpBody == nil)
                #expect(request.allHTTPHeaderFields == ["User-Agent": agent, "Accept-Language": "en"])
                let text = request.url!.absoluteString.removingPercentEncoding!
                #expect(!text.contains("Secret") && !text.contains("Jane") && !text.contains("Someone"))
            }
            #expect(seen.requests.count { $0.url!.absoluteString.contains("Doe") } == 1)
        }
    }

    private final class Seen: @unchecked Sendable { var requests: [URLRequest] = [], waits: [Duration] = [] }

    @Test func tellsProblemsApart() async throws {
        func problem(_ load: @escaping OnlineLookup.Load) async -> LookupProblem? {
            do { _ = try await OnlineLookup(app: test, load: load).match(for: book("X", "A Name")) } catch { return error as? LookupProblem }
            return nil
        }
        for (code, expected) in [(URLError.notConnectedToInternet, .offline), (.cannotFindHost, .unreachable), (.cannotConnectToHost, .unreachable),
                                 (.secureConnectionFailed, .unreachable), (.timedOut, .noAnswer)] as [(URLError.Code, LookupProblem)] {
            #expect(await problem { _ in throw URLError(code) } == expected)
        }
        for (status, expected) in [(429, .unreachable), (503, .unreachable), (302, .unreachable), (500, .noAnswer), (504, .noAnswer), (400, .noAnswer)] as [(Int, LookupProblem)] {
            #expect(await problem { reply(status, to: $0) } == expected, "\(status)")
        }
        #expect(await problem { reply(200, Data("<html>".utf8), to: $0) } == .noAnswer)
        #expect(await problem { reply(200, rows([]), to: $0) } == nil)
    }

    @Test func triesOnceMoreIfTheServerIsBusy() async throws {
        let seen = Seen()
        let lookup = OnlineLookup(app: test, load: { request in
            seen.requests.append(request)
            return seen.requests.count == 1 ? reply(429, to: request, ["Retry-After": "7"]) : reply(200, rows([]), to: request)
        }, wait: { seen.waits.append($0) })
        #expect(try await lookup.match(for: book("X")) == nil)
        #expect(seen.requests.count == 2 && seen.waits == [.seconds(7)])
    }

    @Test func titlesCannotBreakOutOfTheQuery() {
        let url = OnlineLookup.wikidataURL("a\" } \\ + ?x", language: "en").absoluteString.removingPercentEncoding!
        #expect(url.contains(#"mwapi:search "a\" } \\ + ?x""#))
        #expect(OnlineLookup.Wanted(book("X", language: "en\" }")).language == "en")
        let codes = ["eng", "fre", "fra", "en-US", "FR", "", "und", "ger"]
        #expect(codes.map { OnlineLookup.Wanted(book("X", language: $0)).language } == ["en", "fr", "fr", "en", "fr", "en", "en", "de"])
    }

    @Test func onlyFillsWhatIsMissing() {
        var match = BookMatch()
        match.title = "New"
        let option = SeriesOption(name: "The Expanse", number: "2")
        var has = book("Old", "A", series: "the expanse")
        let kept = match.edit(for: has, series: option, fields: [.series], replacing: false)
        #expect(kept.series == nil && kept.seriesNumber == "2" && kept.title == nil)
        let replaced = match.edit(for: has, series: option, fields: Set(BookMatch.Field.allCases), replacing: true)
        #expect(replaced.series == "The Expanse" && replaced.title == "New")
        has.series = "Other"
        #expect(match.edit(for: has, series: option, fields: [.series], replacing: false).isEmpty)
    }

    @Test func booksInABatchShareASeriesName() {
        func match(_ options: (String, String)...) -> BookMatch {
            var match = BookMatch()
            match.series = options.map { SeriesOption(name: $0.0, number: $0.1) }
            return match
        }
        let picks = BookMatch.preferredSeries(in: [match(("Trilogy", "1"), ("Cycle", "3")), match(("Cycle", "4")), nil, match(("Loose", ""))])
        #expect(picks.map { $0?.name } == ["Cycle", "Cycle", nil, "Loose"])
        #expect(picks[0]?.number == "3")
    }

    /// Asks the real database about well-known books: ESPALIER_ONLINE=1 swift test --filter realDatabases
    @Test(.enabled(if: ProcessInfo.processInfo.environment["ESPALIER_ONLINE"] != nil)) func realDatabases() async throws {
        let books: [(BookMetadata, String, String)] = [
            (book("Leviathan Wakes", "James S.A. Corey"), "The Expanse", "1"),
            (book("The Way of Kings (The Stormlight Archive, Book 1)", "Sanderson, Brandon"), "The Stormlight Archive", "1"),
            (book("Mistborn: The Final Empire", "Brandon Sanderson"), "Mistborn", "1"),
            (book("The Great Hunt", "Robert Jordan"), "The Wheel of Time", "2"),
            (book("Harry Potter à l’école des sorciers", "J. K. Rowling", language: "fr"), "Harry Potter", "1"),
            (book("L'Apprenti assassin", "Robin Hobb", language: "fr"), "Cycle de l'Assassin royal", "1"),
            (book("Die Trying", "Lee Child", language: "en-US"), "Jack Reacher", "2"),
            // Common words, where the title alone finds too many other things.
            (book("Serpent", "Clive Cussler and Paul Kemprecos"), "The NUMA Files", "1"),
            (book("Fire Ice", "Clive Cussler"), "The NUMA Files", "3"),
            (book("Medusa", "Clive Cussler & Paul Kemprecos"), "The NUMA Files", "8"),
            (book("Dragon", "Cussler, Clive"), "Dirk Pitt", "10"),
            (book("Pirate", "Clive Cussler"), "Sam & Remi Fargo", "8"),
            (book("The Storm", "Clive Cussler"), "The NUMA Files", "10"),
        ]
        for (wanted, series, number) in books {
            let match = try await OnlineLookup(app: test).match(for: wanted)
            let pick = BookMatch.preferredSeries(in: [match])[0]
            print("LIVE", wanted.title, "→", match?.title ?? "-", match?.series.map { $0.label } ?? [], match?.question ?? "sure")
            #expect(pick?.name == series && pick?.number == number)
            try await Task.sleep(for: .seconds(1))
        }
        #expect(try await OnlineLookup(app: test).match(for: book("Zzyzx Qwertyuiop Nothing", "Nobody Atall")) == nil)
    }
}

/// The books in the look-up window.
@Suite struct LookupListTests {
    private func match(_ series: String = "S", _ number: String = "1", title: String = "New", doubt: BookMatch.Doubt? = nil) -> BookMatch {
        var match = BookMatch()
        (match.title, match.doubt) = (title, doubt)
        match.series = series.isEmpty ? [] : [SeriesOption(name: series, number: number)]
        return match
    }

    /// Looks up these books, one after the other.
    private func search(_ books: [BookMetadata], _ results: [Result<BookMatch?, any Error>]) -> LookupList {
        var list = LookupList(books)
        for (index, result) in results.enumerated() {
            list.start(index)
            guard list.finish(index, result) else { break }
        }
        list.end()
        return list
    }

    private let nothingSelected = "Finished. No details are selected. The list says what was found for each book."

    /// VoiceOver doesn't say that there's nothing to add while books wait for a yes.
    @Test func saysThatNothingIsSelected() {
        var list = search([book("A"), book("B")], [.success(match(doubt: .onlyPartOfTheTitle)), .success(match(doubt: .noAuthorToCompare))])
        #expect(list.ticked.isEmpty && (0..<2).allSatisfy(list.canAdd))
        #expect(list.spokenResult == nothingSelected)
        list.tick(true, 1)
        #expect(list.spokenResult == "Finished. There are details to add to 1 book.")
        #expect(search([book("A")], [.success(nil)]).spokenResult == nothingSelected)
    }

    @Test func ticksOnlyWhatGoesIn() {
        var list = search([book("A"), book("B", series: "Mine", number: "4"), book("C"), book("New")],
                          [.success(match()), .success(match()), .success(match(doubt: .onlyPartOfTheTitle)), .success(match(""))])
        #expect(list.ticked == [0] && list.button == "Add to 1 Book")
        #expect(list.spokenResult == "Finished. There are details to add to 1 book.")
        #expect((0..<4).map(list.canAdd) == [true, false, true, false])
        #expect((0..<4).map(list.summary) == ["Adds series", "Nothing to add", "Adds series", nil])
        #expect(list.entries[3].note == "No series found" && list.entries[0].note == nil)

        // The tick comes back with something to add.
        list.replaces = true
        #expect(list.ticked == [0, 1] && list.button == "Add to 2 Books")
        list.replaces = false
        list.fields = [.title]
        #expect(list.ticked == [0, 1] && list.summary(for: 0) == "Changes the title to “New”")
        list.fields = [.title, .series]
        #expect(list.summary(for: 0) == "Changes the title to “New” and adds series")
        list.fields = []
        #expect(list.ticked.isEmpty && list.button == "Add Details" && list.spokenResult == nothingSelected)
        list.fields = [.series]
        #expect(list.ticked == [0])
    }

    @Test func keepsYourOwnChoice() {
        var list = search([book("A"), book("B")], [.success(match()), .success(match(doubt: .noAuthorToCompare))])
        list.tick(false, 0)
        list.tick(true, 1)
        #expect(list.ticked == [1])
        list.fields = []
        #expect(list.ticked.isEmpty)
        list.fields = [.series]
        #expect(list.ticked == [1], "one that you unticked stays that way, and one that you ticked comes back")
    }

    @Test func keepsThePickedSeries() {
        var both = match()
        both.series.append(SeriesOption(name: "Other", number: "9"))
        var list = LookupList([book("A"), book("B")])
        _ = list.finish(0, .success(both))
        #expect(list.edit(for: 0).series == "S")
        list.pick(both.series[1], for: 0)
        _ = list.finish(1, .success(match()))
        #expect(list.edit(for: 0).series == "Other" && list.edit(for: 0).seriesNumber == "9")
    }

    @Test func stopsIfNobodyAnswers() {
        let books = [book("A"), book("B"), book("C")]
        let offline = search(books, [.success(match()), .failure(LookupProblem.offline), .success(match())])
        #expect(offline.notice == "This Mac isn’t online. Connect to the internet, then look up the books again.")
        #expect(offline.spokenResult == offline.notice)
        #expect(offline.ticked == [0] && offline.entries[2].state == .leftOut && offline.entries[1].note == nil && !offline.isSearching)

        let gone = search(books, [.failure(LookupProblem.unreachable), .success(match())])
        #expect(gone.notice == "Wikidata didn’t answer. Look up the books again later." && gone.ticked.isEmpty)

        let later = search(books, [.success(match()), .failure(LookupProblem.unreachable)])
        #expect(later.notice == "Wikidata didn’t answer for every book. You can add what was found, and look up the others again later.")
        #expect(later.ticked == [0])
    }

    @Test func goesOnAfterAnErrorAboutOneBook() {
        let books = [book("A"), book("B"), book("C")]
        let one = search(books, [.failure(LookupProblem.noAnswer), .success(match()), .failure(LookupProblem.noAnswer)])
        #expect(one.notice == nil && one.ticked == [1] && one.doneCount == 3)
        #expect(one.entries[0].note == "Wikidata didn’t answer for this book. Look it up again later.")
        // Two in a row are no longer about one book.
        let two = search(books, [.failure(LookupProblem.noAnswer), .failure(LookupProblem.noAnswer), .success(match())])
        #expect(two.notice == "Wikidata didn’t answer. Look up the books again later." && two.entries[2].state == .leftOut)
    }

    @Test func saysWhatHappenedAfterwards() {
        #expect(Notice.addedDetails(to: 1) == .info("Added details to 1 book. Check them, then copy or save it."))
        #expect(Notice.addedDetails(to: 3) == .info("Added details to 3 books. Check them, then copy or save them."))
    }
}

@Test func theLookUpWindowFitsItsBooks() {
    #expect([1, 3, 100].map(LookupList.height) == [308, 464, 540])
    #expect(LookupList.height(for: 0) == 308)
}
