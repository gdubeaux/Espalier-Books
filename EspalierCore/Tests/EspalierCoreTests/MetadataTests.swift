import Foundation
import Testing
@testable import EspalierCore

struct MetadataTests {
    let scratch = try! Scratch()

    /// Edits a book and checks that its OPF is the old one with exactly these replacements, that it is
    /// still well formed, and that every other file is identical and in the same order.
    @discardableResult
    func expect(_ book: FakeBook, opf: String, becomes replacements: [(String, String)],
                _ change: (inout MetadataEdit) -> Void) throws -> BookMetadata {
        var expected = book[opf]
        for (old, new) in replacements {
            #expect(expected.components(separatedBy: old).count == 2, "“\(old)” should occur once")
            expected = expected.replacingOccurrences(of: old, with: new)
        }
        let (epub, archive) = try scratch.edit(book, change)
        #expect(try archive.text(opf) == expected)
        _ = try XMLDocument(data: archive.read(opf))
        #expect(archive.items.map(\.path) == ["mimetype"] + book.files.map(\.path))
        for file in book.files where file.path != opf { #expect(try archive.read(file.path) == file.data) }
        return epub.metadata
    }

    func expect2(_ replacements: [(String, String)], _ change: (inout MetadataEdit) -> Void) throws -> BookMetadata {
        try expect(.epub2(), opf: "OEBPS/content.opf", becomes: replacements, change)
    }

    func expect3(_ replacements: [(String, String)], _ change: (inout MetadataEdit) -> Void) throws -> BookMetadata {
        try expect(.epub3(), opf: "package.opf", becomes: replacements, change)
    }

    @Test func readsEPUB2() throws {
        let book = try scratch.open(.epub2())
        let metadata = book.metadata
        #expect(metadata.title == "L’Étranger & Cie")
        #expect(metadata.authors == "Albert Camus")
        #expect(metadata.authorSort == "Camus, Albert")
        #expect(metadata.series == "Le cycle de l’absurde")
        #expect(metadata.seriesNumber == "1")
        #expect(metadata.language == "fr")
        #expect(metadata.publisher == "Gallimard")
        #expect(metadata.description == "L’été s’achève,\n\nla forêt rougit déjà.")
        #expect(book.cover != nil)
    }

    @Test func readsEPUB3() throws {
        let book = try scratch.open(.epub3())
        #expect(book.metadata.title == "Good Omens")
        #expect(book.metadata.authors == "Terry Pratchett & Neil Gaiman")
        #expect(book.metadata.authorSort == "Pratchett, Terry & Gaiman, Neil")
        #expect(book.metadata.publisher == "")
        #expect(book.cover == nil)
    }

    @Test func noEditChangesNothing() throws {
        _ = try expect2([]) { _ in }
        _ = try expect3([]) { _ in }
        // Writing the value that is already there isn't a change either.
        _ = try expect2([]) { $0.title = "L’Étranger & Cie"; $0.seriesNumber = "1"; $0.authors = "Albert Camus" }
    }

    @Test func changesOnlyTheEditedFieldInEPUB2() throws {
        #expect(try expect2([("L’Étranger &amp; Cie", "Été &lt;à&gt; Alger &amp; 🌞")]) { $0.title = " Été <à> Alger & 🌞 " }.title
            == "Été <à> Alger & 🌞")
        _ = try expect2([("<dc:language>fr<", "<dc:language>fr-CA<")]) { $0.language = "fr-CA" }
        _ = try expect2([("Gallimard", "Folio")]) { $0.publisher = "Folio" }
        _ = try expect2([("\n    <dc:publisher>Gallimard</dc:publisher>", "")]) { $0.publisher = "" }
        _ = try expect2([("Camus, Albert", "CAMUS &quot;A&quot;")]) { $0.authorSort = "CAMUS \"A\"" }
        _ = try expect2([(" opf:file-as=\"Camus, Albert\"", "")]) { $0.authorSort = "" }
        _ = try expect2([("&lt;p&gt;L’été s’achève,&lt;/p&gt;&lt;p&gt;la forêt rougit déjà.&lt;/p&gt;", "Un\ndeux")]) {
            $0.description = "Un\r\ndeux"
        }
    }

    @Test func changingAnAuthorRenewsTheSortName() throws {
        let metadata = try expect2([
            ("opf:file-as=\"Camus, Albert\">Albert Camus", "opf:file-as=\"Le Guin, Ursula K.\">Ursula K. Le Guin"),
        ]) { $0.authors = "Ursula K. Le Guin" }
        #expect(metadata.authorSort == "Le Guin, Ursula K.")
    }

    @Test func addsAnAuthor() throws {
        let metadata = try expect2([
            ("Albert Camus</dc:creator>",
             "Albert Camus</dc:creator>\n    <dc:creator opf:file-as=\"Grenier, Jean\">Jean Grenier</dc:creator>"),
        ]) { $0.authors = "Albert Camus & Jean Grenier" }
        #expect(metadata.authors == "Albert Camus & Jean Grenier")
    }

    @Test func removesAnAuthorWithItsRefinementsOnly() throws {
        let metadata = try expect3([
            ("""
                <dc:creator id="a1">Terry Pratchett</dc:creator>
                <meta refines="#a1" property="role" scheme="marc:relators">aut</meta>
                <meta refines="#a1" property="file-as">Pratchett, Terry</meta>

            """, """
                <dc:creator id="a2">Neil Gaiman</dc:creator>

            """),
            ("""
                <dc:creator id="a2">Neil Gaiman</dc:creator>
                <meta refines="#a2" property="role"
            """, """
                <meta refines="#a2" property="role"
            """),
        ].map { ($0.0, $0.1) }.reversed()) { $0.authors = "Neil Gaiman" }
        #expect(metadata.authors == "Neil Gaiman")
        #expect(metadata.authorSort == "Gaiman, Neil")
    }

    @Test func editsEPUB3Authors() throws {
        _ = try expect3([(">Neil Gaiman<", ">Zoë Müller<"), ("Gaiman, Neil", "Müller, Zoë")]) {
            $0.authors = "Terry Pratchett & Zoë Müller"
        }
        _ = try expect3([("Pratchett, Terry", "P"), ("Gaiman, Neil", "G")]) { $0.authorSort = "P & G" }
        #expect(try scratch.edit(.epub3()) { $0.authors = "" }.epub.metadata.authors == "Paul Kidby")
    }

    @Test func editsTheMainTitleInEPUB3() throws {
        _ = try expect3([(">Good Omens<", ">Bons présages<")]) { $0.title = "Bons présages" }
    }

    @Test func seriesInEPUB2UsesCalibreTagsOnly() throws {
        _ = try expect2([("Le cycle de l’absurde", "Absurde")]) { $0.series = "Absurde" }
        _ = try expect2([("content='1.0'", "content='2.5'")]) { $0.seriesNumber = "2,5" }
        _ = try expect2([
            ("\n    <meta name=\"calibre:series\" content=\"Le cycle de l’absurde\"/>", ""),
            ("\n    <meta content='1.0' name='calibre:series_index'/>", ""),
        ]) { $0.series = "" }
    }

    @Test func seriesInEPUB3UsesBothForms() throws {
        let last = "<meta property=\"dcterms:modified\">2020-01-01T00:00:00Z</meta>"
        let added = """
            \(last)
                <meta name="calibre:series" content="Omens"/>
                <meta name="calibre:series_index" content="2"/>
                <meta property="belongs-to-collection" id="series">Omens</meta>
                <meta refines="#series" property="collection-type">series</meta>
                <meta refines="#series" property="group-position">2</meta>
            """
        let metadata = try expect3([(last, added)]) { $0.series = "Omens"; $0.seriesNumber = "2" }
        #expect(metadata.series == "Omens")
        #expect(metadata.seriesNumber == "2")

        // Changing and removing it again brings the original back.
        var book = FakeBook.epub3()
        book["package.opf"] = FakeBook.opf3.replacing(last, with: added)
        try expect(book, opf: "package.opf", becomes: [(added, added.replacing("Omens", with: "O & P").replacing("O & P", with: "O &amp; P"))]) {
            $0.series = "O & P"
        }
        try expect(book, opf: "package.opf", becomes: [(added, last)]) { $0.series = "" }
    }

    @Test func leavesOtherCollectionsAlone() throws {
        var book = FakeBook.epub3()
        let set = "<meta property=\"belongs-to-collection\" id=\"s\">Box Set</meta><meta refines=\"#s\" property=\"collection-type\">set</meta>"
        book["package.opf"] = FakeBook.opf3.replacing("</metadata>", with: set + "</metadata>")
        #expect(try scratch.open(book).metadata.series == "")
        let (epub, archive) = try scratch.edit(book) { $0.series = "Omens" }
        #expect(try archive.text("package.opf").contains(set))
        #expect(epub.metadata.series == "Omens")
    }

    @Test func addsMissingFields() throws {
        let (epub, archive) = try scratch.edit(.epub3()) { $0.publisher = "Gollancz"; $0.description = "A & B <c" }
        #expect(epub.metadata.publisher == "Gollancz")
        #expect(epub.metadata.description == "A & B <c")
        #expect(try archive.text("package.opf").contains("\n    <dc:publisher>Gollancz</dc:publisher>"))
    }

    @Test func refusesInvalidEdits() throws {
        let metadata = try scratch.open(.epub3()).metadata
        func problem(_ change: (inout MetadataEdit) -> Void) -> String? {
            var edit = MetadataEdit(); change(&edit); return edit.problem(for: metadata)
        }
        #expect(problem { $0.title = "  " } != nil)
        #expect(problem { $0.language = "French" } != nil)
        #expect(problem { $0.language = "" } != nil)
        #expect(problem { $0.seriesNumber = "3" } != nil)
        #expect(problem { $0.series = "S"; $0.seriesNumber = "three" } != nil)
        #expect(problem { $0.series = "S"; $0.seriesNumber = "3" } == nil)
        #expect(throws: EspalierError.self) { try scratch.edit(.epub3()) { $0.title = "" } }
    }

    @Test func descriptionWithHTMLIsStoredAsText() throws {
        #expect(try scratch.edit(.epub2()) { $0.description = "<p>One</p><p>&lt;b&gt;Two&lt;/b&gt;</p>" }.epub.metadata.description == "One\n\nTwo")
    }

    @Test(arguments: [
        ("Albert Camus", "Camus, Albert"), ("Ludwig van Beethoven", "van Beethoven, Ludwig"), ("Molière", "Molière"),
        ("Simone de Beauvoir", "Beauvoir, Simone de"), ("Martin Luther King Jr.", "King, Martin Luther, Jr."),
        ("Camus, Albert", "Camus, Albert"),
    ])
    func sortNames(name: String, sort: String) { #expect(AuthorSort.sortName(for: name) == sort) }

    // MARK: Unusual but legal books

    @Test func keepsUTF16() throws {
        var book = FakeBook.epub2()
        let text = "\u{FEFF}" + FakeBook.opf2.replacing("utf-8", with: "utf-16")
        book.set("OEBPS/content.opf", text.data(using: .utf16LittleEndian)!)
        let (epub, archive) = try scratch.edit(book) { $0.title = "Été" }
        #expect(epub.metadata.title == "Été")
        #expect(try archive.read("OEBPS/content.opf")
            == text.replacing("L’Étranger &amp; Cie", with: "Été").data(using: .utf16LittleEndian)!)
    }

    @Test func keepsLatin1() throws {
        var book = FakeBook.epub2()
        let text = FakeBook.opf2.replacing("utf-8", with: "iso-8859-1").replacing("’", with: "'")
        book.set("OEBPS/content.opf", text.data(using: .isoLatin1)!)
        let (epub, archive) = try scratch.edit(book) { $0.title = "Été à Łódź" }
        #expect(epub.metadata.title == "Été à Łódź")
        #expect(try archive.read("OEBPS/content.opf")
            == text.replacing("L'Étranger &amp; Cie", with: "Été à &#321;ód&#378;").data(using: .isoLatin1)!)
    }

    @Test func followsThePrefixesTheBookUses() throws {
        var book = FakeBook.epub2()
        book["OEBPS/content.opf"] = """
            <opf:package xmlns:opf="http://www.idpf.org/2007/opf" xmlns:d="http://purl.org/dc/elements/1.1/" version="2.0">\
            <opf:metadata><d:title>T</d:title><d:language>en</d:language></opf:metadata>\
            <opf:manifest><opf:item id="x" href="toc.ncx" media-type="application/x-dtbncx+xml"/></opf:manifest></opf:package>
            """
        let (epub, archive) = try scratch.edit(book) { $0.authors = "A B"; $0.authorSort = "B, A"; $0.series = "S" }
        let text = try archive.text("OEBPS/content.opf")
        #expect(epub.metadata.authors == "A B" && epub.metadata.authorSort == "B, A" && epub.metadata.series == "S")
        #expect(text.contains("<d:creator opf:file-as=\"B, A\">A B</d:creator>"))
        #expect(text.contains("<opf:meta name=\"calibre:series\" content=\"S\"/>"))
    }

    @Test func readsOldNestedMetadata() throws {
        var book = FakeBook.epub2()
        book["OEBPS/content.opf"] = """
            <package version="2.0"><metadata><dc-metadata xmlns:dc="http://purl.org/dc/elements/1.0/"><dc:Title>Old
              Book</dc:Title><dc:Creator>A</dc:Creator><dc:Language>en</dc:Language></dc-metadata></metadata>
            <manifest><item id="x" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest></package>
            """
        #expect(try scratch.open(book).metadata.title == "Old Book")
        #expect(try scratch.edit(book) { $0.title = "New" }.epub.metadata.title == "New")
    }

    // MARK: Covers

    @Test func replacesACoverInPlace() throws {
        let png = FakeBook.image(.png, width: 80, height: 120, gray: 0.9)
        let (epub, archive) = try scratch.edit(.epub2()) { $0.cover = png }
        #expect(try archive.text("OEBPS/content.opf") == FakeBook.opf2)
        #expect(archive.items.count == FakeBook.epub2().files.count + 1)
        let cover = try #require(epub.cover)
        #expect(cover.starts(with: [0xFF, 0xD8]))
        #expect(CoverImage.thumbnail(from: cover, maxSide: 500)?.height == 120)
        // An image that is already right goes in untouched.
        let jpeg = FakeBook.image(.jpeg, width: 80, height: 120)
        #expect(try scratch.edit(.epub2()) { $0.cover = jpeg }.epub.cover == jpeg)
    }

    @Test func addsAMissingCover() throws {
        let jpeg = FakeBook.image(.jpeg, width: 80, height: 120)
        let (epub, archive) = try scratch.edit(.epub3()) { $0.cover = jpeg }
        #expect(epub.cover == jpeg)
        let expected = FakeBook.opf3
            .replacing("<item id=\"c1\" href=\"c1.xhtml\" media-type=\"application/xhtml+xml\"/>", with: """
                <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
                    <item properties="cover-image" id="cover-image" href="espalier-cover.jpg" media-type="image/jpeg"/>
                """)
            .replacing("00:00:00Z</meta>", with: "00:00:00Z</meta>\n    <meta name=\"cover\" content=\"cover-image\"/>")
        #expect(try archive.text("package.opf") == expected)
    }

    @Test func refusesACoverThatIsNotAnImage() {
        #expect(throws: EspalierError.self) { try scratch.edit(.epub2()) { $0.cover = Data("nope".utf8) } }
    }
}

/// A file made to keep the Mac busy.
struct HostileMetadataTests {
    private func open(_ metadata: String) throws -> EPUB {
        let scratch = try Scratch()
        var book = FakeBook.epub3()
        book["package.opf"] = FakeBook.opf3.replacing("</metadata>", with: metadata + "</metadata>")
        return try scratch.open(book)
    }

    private static let refusal = EspalierError.damaged("its book information can’t be read (it has too many entries).")

    @Test func refusesTooManyEntriesAtOnce() throws {
        let clock = ContinuousClock()
        let many = (0..<3000).map { "<dc:creator id=\"x\($0)\">A</dc:creator>" }.joined()
        #expect(many.utf8.count > 100_000)
        let nested = String(repeating: "<x>", count: 100) + String(repeating: "<y/>", count: 1000) + String(repeating: "</x>", count: 100)
        let attributes = "<meta " + (0..<20_000).map { "a\($0)=\"1\"" }.joined(separator: " ") + "/>"
        for text in [many, nested, attributes, String(repeating: "<y/>", count: 200_000)] {
            let time = clock.measure { #expect(throws: Self.refusal) { try open(text) } }
            #expect(time < .seconds(1), "\(text.prefix(20)): \(time)")
        }
    }

    /// An anthology: a hundred authors, each with a role, a sort name and an order, and many subjects.
    @Test func opensARealBookWithManyEntries() throws {
        let authors = (0..<100).map { """
            <dc:creator id="w\($0)">Writer Number\($0)</dc:creator><meta refines="#w\($0)" property="role" scheme="marc:relators">aut</meta>
            <meta refines="#w\($0)" property="file-as">Number\($0), Writer</meta><meta refines="#w\($0)" property="display-seq">\($0)</meta>
            """ }.joined()
        let subjects = (0..<200).map { "<dc:subject>Subject \($0)</dc:subject>" }.joined()
        let book = try open(authors + subjects)
        #expect(BookMetadata.names(in: book.metadata.authors).count == 102)
        #expect(BookMetadata.names(in: book.metadata.authorSort).count == 102)
    }
}
