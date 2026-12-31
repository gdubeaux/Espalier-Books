import Foundation
import Testing
@testable import EspalierCore

extension Kepubify {
    static let bundled = URL(filePath: #filePath).appending(path: "../../../../Vendor/kepubify/kepubify").standardizedFileURL
}

struct ConversionTests {
    let scratch = try! Scratch()

    func convert(_ book: FakeBook, _ change: (inout MetadataEdit) -> Void) throws -> (EPUB, EPUB, SafeArchive) {
        let edited = try scratch.edit(book, change).epub
        let result = scratch.file("out.kepub.epub")
        try Kepubify(executable: Kepubify.bundled).convert(edited, to: result)
        return (edited, try EPUB(url: result), try SafeArchive(url: result))
    }

    @Test func convertsEPUB2() throws {
        let (edited, kepub, archive) = try convert(.epub2()) { $0.title = "Été"; $0.series = "S"; $0.seriesNumber = "4" }
        #expect(kepub.metadata == edited.metadata)
        #expect(kepub.metadata.title == "Été")
        #expect(kepub.cover == edited.cover)
        #expect(archive.items.first?.path == "mimetype")
        #expect(try archive.text("OEBPS/text/chapitre 1.xhtml").contains("koboSpan"))
    }

    @Test func convertsEPUB3() throws {
        let cover = FakeBook.image(.jpeg, width: 60, height: 90)
        let (edited, kepub, archive) = try convert(.epub3()) { $0.series = "Omens"; $0.cover = cover }
        #expect(kepub.metadata == edited.metadata)
        #expect(kepub.cover == cover)
        #expect(try archive.text("c1.xhtml").contains("koboSpan"))
    }

    /// The README says so.
    @Test func removesWhatOtherToolsLeft() throws {
        var book = FakeBook.epub2()
        book["OEBPS/content.opf"] = FakeBook.opf2.replacing("</metadata>", with: """
            <meta name="calibre:timestamp" content="2020-01-01T00:00:00+00:00"/>
            <dc:contributor opf:role="bkp" opf:file-as="some tool">Some Tool</dc:contributor></metadata>
            """)
        let result = scratch.file("out.kepub.epub")
        try Kepubify(executable: Kepubify.bundled).convert(scratch.open(book), to: result)
        let text = try SafeArchive(url: result).text("OEBPS/content.opf")
        #expect(!text.contains("calibre:timestamp") && !text.contains("bkp") && !text.contains("Some Tool"))
        #expect(text.contains("José Muñoz") && text.contains("calibre:series"))
    }

    @Test func refusesAHelperThatIsNotThePinnedOne() {
        let changed = #expect(throws: EspalierError.self) {
            try Kepubify(executable: URL(filePath: "/bin/echo")).convert(scratch.open(.epub2()), to: scratch.file("x.kepub.epub"))
        }
        #expect(changed?.plainReason == "This book couldn’t be converted to KEPUB: a part of Espalier Books is missing or was changed. Reinstall Espalier Books.")
    }

    /// Stands in for kepubify with a small script.
    func fake(_ script: String, timeout: TimeInterval = 300) throws -> Kepubify {
        let file = scratch.file("fake")
        let data = Data("#!/bin/sh\n\(script)\n".utf8)
        try data.write(to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
        return Kepubify(executable: file, check: HelperCheck(sha256: SHA256Hex.of(data), requirement: nil), timeout: timeout)
    }

    @Test func reportsFailures() throws {
        let book = try scratch.open(.epub2())
        let result = scratch.file("f.kepub.epub")
        #expect(throws: EspalierError.conversionFailed(nil)) {
            try fake("echo 'Error: bad book' >&2; exit 1").convert(book, to: result)
        }
        #expect(throws: EspalierError.conversionFailed("it took too long.")) {
            try fake("exec sleep 20", timeout: 0.2).convert(book, to: result)
        }
        let blocked = try fake("exit 0")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: scratch.file("fake").path)
        #expect(throws: EspalierError.conversionFailed("a part of Espalier Books couldn’t start. Try again, or reinstall Espalier Books.")) {
            try blocked.convert(book, to: result)
        }
        #expect(throws: EspalierError.self) { try fake("echo junk > \"$2\"").convert(book, to: result) }
        #expect(!FileManager.default.fileExists(atPath: result.path))
    }
}

struct NamingTests {
    func name(_ title: String, _ authors: String = "", _ format: BookFormat = .epub) -> String {
        var metadata = BookMetadata()
        metadata.title = title
        metadata.authors = authors
        return FileNaming.name(for: metadata, format: format)
    }

    @Test func followsThePattern() {
        #expect(name("L’Étranger", "Albert Camus") == "Albert Camus - L’Étranger.epub")
        #expect(name("Good Omens", "Terry Pratchett & Neil Gaiman", .kepub) == "Terry Pratchett & Neil Gaiman - Good Omens.kepub.epub")
        #expect(name("X", "A & B & C") == "A et al - X.epub")
        #expect(name("Beowulf") == "Beowulf.epub")
        #expect(name("") == "Untitled.epub")
        #expect(name("???", "…") == "… - Untitled.epub")
    }

    @Test func avoidsWhatFAT32Forbids() {
        #expect(name("Dune: Part 1/2 <\"What?\">|\\*") == "Dune - Part 1-2 'What'--.epub")
        #expect(name("Wait...") == "Wait.epub")
        #expect(name(".hidden\u{0}\ttitle\n") == "hidden title.epub")
        #expect(name("CON") == "_CON.epub")
        #expect(name("a\u{202E}b") == "ab.epub")
    }

    @Test func usesPrecomposedAccents() {
        #expect(Array(name("E\u{301}te\u{301}").utf8) == Array("Été.epub".utf8))
    }

    @Test func shortensLongNamesBetweenCharacters() {
        for text in [String(repeating: "é", count: 400), String(repeating: "👩‍👩‍👧", count: 100), String(repeating: "word ", count: 90)] {
            let result = name(text, text, .kepub)
            #expect(result.utf8.count <= FileNaming.maxBytes)
            #expect(result.hasSuffix(".kepub.epub") && result.contains(" - "))
            #expect(!result.contains("\u{FFFD}"))
        }
    }

    @Test func numbersClashes() {
        var taken: Set = ["a.kepub.epub"]
        func next() -> String {
            let name = FileNaming.unique("A.kepub.epub") { taken.contains(FileNaming.key($0)) }
            taken.insert(FileNaming.key(name))
            return name
        }
        #expect(next() == "A (2).kepub.epub")
        #expect(next() == "A (3).kepub.epub")
    }

    @Test func showsTheFileNameWithoutItsExtension() {
        for (name, title) in [("A - B.epub", "A - B"), ("A.B.KEPUB.EPUB", "A.B"), ("Vol. 1.epub", "Vol. 1"), (".epub", ".epub"), ("A", "A")] {
            #expect(FileNaming.title(from: name) == title)
        }
        #expect(name("") == "Untitled.epub", "a copy's name doesn't change")
    }

    @Test func neverSavesOverAnOriginal() throws {
        let scratch = try Scratch()
        let original = scratch.file("Original.epub"), new = scratch.file("new"), other = scratch.file("Other.epub")
        try Data("old".utf8).write(to: original)
        try Data("new".utf8).write(to: new)
        // The same file under another spelling is still the same file.
        for url in [original, scratch.file("original.EPUB")] {
            #expect(throws: EspalierError.originalFile) { try CopySaver.save(new, to: url, protecting: [original]) }
        }
        #expect(EspalierError.originalFile.plainReason == "That’s the original file. Save a Copy never replaces an original, so choose another name or folder.")
        #expect(try Data(contentsOf: original) == Data("old".utf8))
        try CopySaver.save(new, to: other, protecting: [original])
        try CopySaver.save(new, to: other, protecting: [original])
        #expect(try Data(contentsOf: other) == Data("new".utf8))
    }
}
