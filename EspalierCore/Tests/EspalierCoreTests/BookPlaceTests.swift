@testable import EspalierCore
import Foundation
import Testing

/// The names of books on the Kobo. Someone may be reading them, so the same book must keep its name.
extension KoboLibraryTests {
    private func makeBook(_ title: String, by author: String = "Albert Camus", id: String = "", pages: [String] = []) -> FakeBook {
        var book = FakeBook.epub2()
        book["OEBPS/content.opf"] = FakeBook.opf2.replacing("L’Étranger &amp; Cie", with: title).replacing("9782070360024", with: id)
            .replacing(">Albert Camus<", with: ">\(author)<")
            .replacing("</manifest>", with: pages.map { "<item id=\"\($0)\" href=\"\($0).xhtml\" media-type=\"application/xhtml+xml\"/>" }.joined() + "</manifest>")
        for page in pages { book["OEBPS/\(page).xhtml"] = FakeBook.page(page, "<p>\(page)</p>") }
        return book
    }

    /// Does what the app does to send a book, without the conversion, and returns where it went.
    @discardableResult private func send(_ book: FakeBook, replacing: Bool = false,
                                         _ change: (inout MetadataEdit) -> Void = { _ in }) throws -> BookPlace {
        let epub = try fake.scratch.open(book), file = fake.scratch.file("\(UUID().uuidString).epub")
        var edit = MetadataEdit()
        change(&edit)
        try epub.write(applying: edit, to: file)
        let sender = try fake.sender
        let place = sender.place(for: epub.identity, named: FileNaming.name(for: edit.applied(to: epub.metadata), format: .kepub))
        try sender.send(file, to: place, replacing: replacing)
        return place
    }

    private func names() throws -> [String] { try fake.files(in: Kobo.folderName).keys.sorted() }

    /// The hidden short names, from the drive itself. This disconnects the fake Kobo and connects it again.
    private func shortNames() throws -> [String] {
        try fake.unplug()
        let items = try FATImage(fake.image).items(in: Kobo.folderName)
        try fake.attach()
        #expect(items.map(\.long).sorted() == (try names()))
        return items.map(\.short)
    }

    @Test func aCodeBelongsToTheBook() throws {
        // These must never change, or the Kobo sees new books.
        #expect(BookIdentity(identifier: "9782070360024", pages: ["a.xhtml"]).code(0) == "XPTMP6")
        #expect(BookIdentity(identifier: "", pages: ["a.xhtml", "b.xhtml"]).code(0) == "6NW8PQ")
        #expect(BookIdentity(identifier: "9782070360024", pages: ["a.xhtml"]).code(1) == "4FCVNN")

        // The converter writes the book information again in its own way. That must not matter, however a book has it.
        var odd = FakeBook.epub2(), odd3 = FakeBook.epub3()
        odd["OEBPS/content.opf"] = FakeBook.opf2
            .replacing("<dc:identifier", with: "<dc:identifier>not this one</dc:identifier><dc:identifier")
            .replacing("9782070360024", with: "\n  urn:978&#x2011;2 &amp;\t&lt;3>  \n")
            .replacing("</manifest>", with: """
                <item id='a' href='text/a%20b&amp;c.xhtml' media-type='application/xhtml+xml' ></item>
                <item media-type="application/xhtml+xml" href="./text/%c3%a9t%C3%A9.xhtml" id="b"/><item id="c" href="text/é.html" media-type="text/html"/>
                </manifest>
                """)
        for name in ["a b&c.xhtml", "été.xhtml", "é.html"] { odd["OEBPS/text/\(name)"] = FakeBook.page("Odd", "<p>\(name)</p>") }
        odd3["package.opf"] = FakeBook.opf3.replacing("<metadata ", with: "<metadata xmlns:opf=\"http://www.idpf.org/2007/opf\" ")
            .replacing("<dc:identifier id=\"pub-id\">urn:uuid:12345678", with: "<dc:identifier id=\"isbn\">978</dc:identifier><dc:identifier id=\"pub-id\"> URN:12345678")

        for (index, book) in [FakeBook.epub2(), .epub3(), makeBook("No Identifier"), odd, odd3].enumerated() {
            let original = try fake.scratch.open(book).identity
            let edited = try fake.scratch.edit(book) {
                $0.title = "Other"
                $0.authors = "Someone Else"
                $0.series = "New"
                $0.seriesNumber = "3"
                $0.cover = FakeBook.image(.png, width: 40, height: 60)
            }.epub
            let converted = fake.scratch.file("\(UUID().uuidString).kepub.epub")
            try Kepubify(executable: Kepubify.bundled).convert(edited, to: converted)
            #expect(!original.pages.isEmpty)
            #expect(edited.identity == original)
            try fake.sender.send(converted, as: "\(index).kepub.epub")
            let sent = try EPUB(url: fake.folder.appending(path: "\(index).kepub.epub"))
            #expect(sent.identity == original, "\(sent.identity) is not \(original)")
            // The same if someone opens that file from the Kobo and sends it back.
            let again = fake.scratch.file("\(UUID().uuidString).kepub.epub")
            try Kepubify(executable: Kepubify.bundled).convert(sent, to: again)
            #expect(try EPUB(url: again).identity == original)
        }
        #expect(try fake.scratch.open(.epub3()).identity.identifier == "urn:uuid:12345678-1234-1234-1234-123456789abc")
    }

    /// Correcting a title after you started reading must not make a second book.
    @Test func anEditedBookKeepsItsFile() throws {
        let first = try send(.epub2())
        #expect(first.existing == nil)
        #expect(first.name.wholeMatch(of: /[2-9A-Z]{6} Albert Camus - L’Étranger & Cie\.kepub\.epub/) != nil)
        #expect(throws: EspalierError.alreadyExists(first.name)) { try send(.epub2()) }

        try fake.unplug()
        try fake.attach()
        let again = try send(.epub2(), replacing: true) {
            $0.title = "Other"
            $0.authors = "Someone Else"
            $0.series = "New"
        }
        #expect(again == BookPlace(name: first.name, existing: first.name))
        #expect(try names() == [first.name])
        let onKobo = try EPUB(url: fake.folder.appending(path: "\(first.name)"))
        #expect(onKobo.metadata.title == "Other")
        #expect(try onKobo.identity == fake.scratch.open(.epub2()).identity)
    }

    /// A book can also be opened from the Kobo's own folder. The new copy then takes its place, whatever changed.
    @Test func aBookFromTheKoboGoesBackToItsPlace() throws {
        let kepubify = Kepubify(executable: Kepubify.bundled)
        func convert(_ epub: EPUB, title: String) throws -> (file: URL, name: String) {
            let edited = fake.scratch.file("\(UUID().uuidString).epub"), file = fake.scratch.file("\(UUID().uuidString).kepub.epub")
            var edit = MetadataEdit()
            edit.title = title
            try epub.write(applying: edit, to: edited)
            try kepubify.convert(EPUB(url: edited), to: file)
            return (file, FileNaming.name(for: edit.applied(to: epub.metadata), format: .kepub))
        }
        let original = try fake.scratch.open(.epub2()), first = try convert(original, title: "First"), sender = try fake.sender
        let place = sender.place(for: original.identity, named: first.name)
        try sender.send(first.file, to: place)

        let onKobo = try EPUB(url: fake.folder.appending(path: place.name)), second = try convert(onKobo, title: "Second")
        let again = sender.place(for: onKobo.identity, named: second.name)
        #expect(again == BookPlace(name: place.name, existing: place.name))
        #expect(throws: EspalierError.alreadyExists(place.name)) { try sender.send(second.file, to: again) }
        #expect(try EPUB(url: fake.folder.appending(path: place.name)).metadata.title == "First")
        try sender.send(second.file, to: again, replacing: true)
        #expect(try names() == [place.name])
        #expect(try EPUB(url: fake.folder.appending(path: place.name)).metadata.title == "Second")
        // The text isn't converted twice.
        func spans(_ file: URL) throws -> Int { try SafeArchive(url: file).text("OEBPS/text/chapitre 1.xhtml").matches(of: /koboSpan/).count }
        #expect(try spans(second.file) == spans(first.file) && spans(first.file) > 0)
    }

    /// Some books have no identifier, or one that isn't unique.
    @Test func differentBooksNeverReplaceEachOther() throws {
        let books = [makeBook("Same", id: "template", pages: ["one"]), makeBook("Same", id: "template", pages: ["one", "two"]),
                     makeBook("Same", pages: ["one"]), makeBook("Same", pages: ["one", "two"])]
        let places = try books.map { try send($0) }
        #expect(places.allSatisfy { $0.existing == nil })
        #expect(try names() == places.map(\.name).sorted() && Set(places.map(\.name)).count == 4)
        // Each one is still found as itself.
        for (book, place) in zip(books, places) { #expect(try send(book, replacing: true).name == place.name) }
        #expect(try names().count == 4)
    }

    @Test func aCodeNeverStartsLikeAnotherName() throws {
        let book = makeBook("New", id: "new"), identity = try fake.scratch.open(book).identity
        let folder = fake.folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let start = identity.code(0).lowercased()
        let other = folder.appending(path: "\(start.prefix(1)) .\(start.dropFirst().prefix(2)) from Finder.epub")
        try Data("x".utf8).write(to: other)
        let place = try send(book)
        #expect(place.name.hasPrefix(identity.code(1) + " "))

        // It keeps this name when the other file is gone.
        try FileManager.default.removeItem(at: other)
        #expect(try send(book, replacing: true).name == place.name)
    }

    /// The Kobo's disk check renamed a book whose title changed after it was first sent, so its name can't come from the title.
    @Test func aRenamedBookGetsExactlyItsNameBack() throws {
        // Two different books that share an identifier.
        let books = [makeBook("One", id: "template", pages: ["one"]), makeBook("Two", id: "template", pages: ["one", "two"])]
        let old = try books.map { try send($0).name }
        for book in books { try send(book, replacing: true) { $0.title = "Other" } }
        #expect(try names() == old.sorted())
        let before = try fake.files(in: Kobo.folderName).values.sorted { $0.count < $1.count }
        func renameAll(_ names: [String]) {
            for (index, name) in names.enumerated() {
                #expect(rename(fake.folder.appending(path: name).path, fake.folder.appending(path: "FSCK000\(index).000").path) == 0)
            }
        }
        func row(_ path: String, _ type: String = "6") -> String { "('file:///mnt/onboard/\(path)', '\(type)', 'T', 1, NULL, NULL, 0.0, NULL)" }
        let code = old[0].prefix(6)
        try makeDatabase(old.flatMap { [row("\(Kobo.folderName)/\($0)"), row("\(Kobo.folderName)/\($0)!!page", "9")] }
            + ["Elsewhere/\(code) A.kepub.epub", "\(Kobo.folderName)/\(code) ../A.kepub.epub", "\(Kobo.folderName)/\(code) A.pdf"].map { row($0) })
        // The second book comes first now. It must not get the code that the identifier gives.
        renameAll(old.reversed())
        #expect(try library().addSeries().restored == 2)
        #expect(try names() == old.sorted())
        #expect(try fake.files(in: Kobo.folderName).values.sorted { $0.count < $1.count } == before)
        for (book, name) in zip(books, old) { #expect(try send(book, replacing: true) { $0.title = "Other" }.name == name) }

        // Not if that name would clash with another one now.
        renameAll(old)
        try Data("x".utf8).write(to: fake.folder.appending(path: "\(code.prefix(3)) from Finder.epub"))
        #expect(try library().addSeries().restored == 2)
        #expect(try !names().contains(old[0]) && names().contains(old[1]))

        // Without its old name, today's title has to do.
        try makeDatabase([])
        unlink(fake.folder.appending(path: "\(code.prefix(3)) from Finder.epub").path)
        renameAll(try names())
        #expect(try library().addSeries().restored == 2)
        #expect(try names().allSatisfy { $0.hasSuffix(" Albert Camus - Other.kepub.epub") })
    }

    @Test func replacesAFileWithoutACode() throws {
        let plain = "Albert Camus - L’Étranger & Cie.kepub.epub"
        try put(plain, series: "Old")
        let old = try fake.files(in: Kobo.folderName)
        #expect(throws: EspalierError.alreadyExists(plain)) { try send(.epub2()) }
        #expect(try fake.files(in: Kobo.folderName) == old)
        let place = try send(.epub2(), replacing: true)
        #expect(place.existing.map(FileNaming.key) == FileNaming.key(plain))
        #expect(try names() == [place.name] && place.name.hasSuffix(" " + plain))
    }

    @Test func refusesAFileWhereItsFolderGoes() throws {
        try Data("x".utf8).write(to: fake.folder)
        #expect(throws: EspalierError.fileProblem("The Kobo has a file called “\(Kobo.folderName)” where the folder should go.")) { try send(.epub2()) }
        #expect(try Data(contentsOf: fake.folder) == Data("x".utf8))
    }

    /// Two files with the same hidden short name are what makes the Kobo hide a book.
    @Test func neverRepeatsAHiddenShortName() throws {
        let books = (1...30).map { makeBook("Book \($0)", id: "book-\($0)") }
        try makeDatabase([])
        for connection in 0..<3 {
            for book in books[(connection * 10)..<(connection * 10 + 10)] { try send(book) }
            // A deleted book leaves room that macOS uses again.
            for name in try names().filter({ $0.contains("Book \(connection * 10 + 3).") || $0.contains("Book \(connection * 10 + 7).") }) {
                unlink(fake.folder.appending(path: name).path)
            }
            let short = try shortNames()
            #expect(short.count == 8 * (connection + 1) && Set(short).count == short.count, "\(short)")
        }

        // The same for a book that gets its name back.
        let name = try #require(names().first { $0.contains("Book 12.") })
        func path(_ name: String) -> String { fake.folder.appending(path: name).path }
        #expect(rename(path(name), path("FSCK0000.000")) == 0)
        #expect(try library().addSeries().restored == 1)
        #expect(try names().contains(name))
        let short = try shortNames()
        #expect(short.count == 24 && Set(short).count == 24, "\(short)")
        for (index, book) in books.enumerated() where ![3, 7].contains(index % 10 + 1) {
            #expect(throws: EspalierError.self, "it's already there") { try send(book) }
        }
    }

    /// A whole library, built up over five connections, with the names and identifiers that clash most easily.
    @Test func aHundredBooksStayApart() throws {
        let authors = ["Albert Camus", "Alexandre Dumas", "Alexandra David-Néel", "Al"]
        let books = (0..<100).map { index in
            // Of each ten, three different books share an identifier, and two have none.
            let id = switch index % 10 {
            case 0...2: "shared-\(index / 10)"
            case 3, 4: ""
            default: "book-\(index)"
            }
            return makeBook("The Long Way Home, Part \(index + 1)", by: authors[index % 4], id: id, pages: ["page-\(index)"])
        }
        let identities = try books.map { try fake.scratch.open($0).identity }
        var onKobo: [Int: String] = [:]
        for connection in 0..<5 {
            let known = connection * 20
            // Twenty new books, and the ones that were deleted last time.
            for index in 0..<(known + 20) where onKobo[index] == nil {
                let place = try send(books[index])
                #expect(place.existing == nil)
                onKobo[index] = place.name
            }
            for index in stride(from: connection, to: known, by: 9) {
                let place = try send(books[index], replacing: true) { $0.title = "The Long Way Home, Edition \(connection)" }
                #expect(place.existing == onKobo[index] && place.name == onKobo[index])
            }
            for index in stride(from: connection, to: known + 20, by: 7) {
                #expect(unlink(fake.folder.appending(path: onKobo.removeValue(forKey: index)!).path) == 0)
            }

            let short = try shortNames(), sender = try fake.sender
            #expect(short.count == onKobo.count && Set(short).count == short.count, "\(short)")
            #expect(try names() == onKobo.values.sorted())
            for (index, name) in onKobo {
                #expect(try EPUB(url: fake.folder.appending(path: name)).identity == identities[index], "\(name)")
                #expect(sender.place(for: identities[index], named: "Another Name.kepub.epub").existing == name)
            }
        }
        #expect(onKobo.count > 80)
    }
}
