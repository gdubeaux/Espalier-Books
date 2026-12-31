import Foundation
import Testing
import ZIPFoundation
@testable import EspalierCore

struct ArchiveTests {
    let scratch = try! Scratch()

    func reason(_ book: FakeBook) -> EspalierError? {
        do { _ = try scratch.open(book); return nil } catch { return error as? EspalierError }
    }

    @Test func writesMimetypeFirstAndStored() throws {
        var book = FakeBook.epub2()
        book.mimetypeFirst = false
        let source = scratch.file("a.epub"), result = scratch.file("b.epub")
        try book.write(to: source)
        let before = try Data(contentsOf: source)
        try EPUB(url: source).write(to: result)
        let bytes = try Data(contentsOf: result)
        #expect(bytes.prefix(4) == Data([0x50, 0x4B, 3, 4]))
        #expect(bytes[8..<10] == Data([0, 0]), "stored, not compressed")
        #expect(bytes[28..<30] == Data([0, 0]), "no extra field")
        #expect(bytes[30..<58] == Data("mimetypeapplication/epub+zip".utf8))
        #expect(try Data(contentsOf: source) == before, "the source is never touched")
        #expect(try SafeArchive(url: result).items.dropFirst().map(\.path) == book.files.map(\.path))
    }

    @Test func keepsFileDates() throws {
        let archive = try scratch.edit(.epub2()) { $0.title = "X" }.archive
        let date = try #require(archive.item("OEBPS/toc.ncx")?.entry.fileAttributes[.modificationDate] as? Date)
        #expect(abs(date.timeIntervalSince1970 - 1_600_000_000) < 3)
    }

    @Test func keepsUTF8NamesWithoutTheFlag() throws {
        var book = FakeBook.epub2()
        book["OEBPS/text/été.xhtml"] = "x"
        let source = scratch.file("flag.epub"), result = scratch.file("flag2.epub")
        try book.write(to: source)
        // Clear the "name is UTF-8" flag everywhere, as many tools do.
        var data = try Data(contentsOf: source)
        for (signature, offset) in [([0x50, 0x4B, 1, 2], 9), ([0x50, 0x4B, 3, 4], 7)] as [([UInt8], Int)] {
            var start = data.startIndex
            while let range = data.range(of: Data(signature), in: start..<data.endIndex) {
                data[range.lowerBound + offset] &= ~0x08
                start = range.upperBound
            }
        }
        try data.write(to: source)
        try EPUB(url: source).write(to: result)
        #expect(try SafeArchive(url: result).contains("OEBPS/text/été.xhtml"))
    }

    @Test func refusesThingsThatAreNotEPUBs() throws {
        let file = scratch.file("x.epub")
        for content in ["", "hello", String(repeating: "PK", count: 40)] {
            try Data(content.utf8).write(to: file)
            #expect(throws: EspalierError.self) { try EPUB(url: file) }
        }
        #expect(throws: EspalierError.self) { try EPUB(url: scratch.file("missing.epub")) }
        #expect(reason(FakeBook(files: [("a.txt", Data("a".utf8))])) == .notAnEPUB)
    }

    @Test func refusesATruncatedFile() throws {
        let file = scratch.file("t.epub")
        try FakeBook.epub2().write(to: file)
        let data = try Data(contentsOf: file)
        try data.prefix(data.count / 2).write(to: file)
        #expect(throws: EspalierError.self) { try EPUB(url: file) }
    }

    @Test func refusesCorruptContents() throws {
        let file = scratch.file("c.epub")
        try FakeBook.epub2().write(to: file)
        var data = try Data(contentsOf: file)
        let name = try #require(data.range(of: Data("OEBPS/content.opf".utf8)))
        for index in (name.upperBound + 40)..<(name.upperBound + 60) { data[index] ^= 0xFF }
        try data.write(to: file)
        #expect(throws: EspalierError.self) { try EPUB(url: file) }
    }

    @Test func refusesBrokenPackages() {
        var book = FakeBook.epub2()
        book["META-INF/container.xml"] = FakeBook.container("missing.opf")
        #expect(reason(book) != nil)
        for opf in ["", "<package>", "<package><metadata></package>", "<package/>", "<a><b></a></b>", "not xml"] {
            book = .epub2()
            book["OEBPS/content.opf"] = opf
            guard case .damaged = reason(book) else { Issue.record("“\(opf)” gave \(String(describing: reason(book)))"); continue }
        }
    }

    @Test(arguments: ["../evil.txt", "/etc/evil", "OEBPS/../../evil", "a\\..\\evil", "C:evil", "a\u{1}b"])
    func refusesPathTraversal(path: String) {
        var book = FakeBook.epub2()
        book[path] = "x"
        guard case .unsafe = reason(book) else { Issue.record("accepted \(path)"); return }
    }

    @Test func refusesDuplicateNames() {
        var book = FakeBook.epub2()
        book.files.append(("OEBPS/content.opf", Data("other".utf8)))
        guard case .unsafe = reason(book) else { Issue.record("accepted a duplicate"); return }
    }

    @Test func refusesEntities() {
        for doctype in ["<!DOCTYPE package [<!ENTITY x SYSTEM \"file:///etc/passwd\">]>",
                        "<!DOCTYPE package [<!ENTITY a \"aaaa\"><!ENTITY b \"&a;&a;&a;\">]>"] {
            var book = FakeBook.epub2()
            book["OEBPS/content.opf"] = FakeBook.opf2.replacing("<package", with: doctype + "<package")
            guard case .unsafe = reason(book) else { Issue.record("accepted entities"); return }
        }
        // A plain DOCTYPE is harmless and is never fetched.
        var book = FakeBook.epub2()
        book["OEBPS/content.opf"] = FakeBook.opf2.replacing("<package", with: "<!DOCTYPE package SYSTEM \"http://example.invalid/x.dtd\"><package")
        #expect(reason(book) == nil)
    }

    @Test func refusesDeepNesting() {
        var book = FakeBook.epub2()
        book["OEBPS/content.opf"] = String(repeating: "<a>", count: 100_000)
        #expect(reason(book) != nil)
    }

    @Test func refusesHugeExpansion() {
        var book = FakeBook.epub2()
        book.set("OEBPS/zeros.bin", Data(count: 60 << 20))
        guard case .unsafe = reason(book) else { Issue.record("accepted a zip bomb"); return }
    }

    @Test func refusesAnEntryThatLiesAboutItsSize() throws {
        let file = scratch.file("lie.epub")
        var book = FakeBook.epub2()
        book.set("OEBPS/big.bin", Data(count: 1 << 20))
        try book.write(to: file)
        var data = try Data(contentsOf: file)
        // Set the uncompressed size in the central directory to 10 bytes.
        let name = try #require(data.range(of: Data("OEBPS/big.bin".utf8), options: .backwards))
        data.replaceSubrange((name.lowerBound - 46 + 24)..<(name.lowerBound - 46 + 28), with: [10, 0, 0, 0])
        try data.write(to: file)
        #expect(throws: EspalierError.self) { try SafeArchive(url: file).read("OEBPS/big.bin") }
    }

    // MARK: DRM

    func encryption(_ algorithm: String) -> String {
        """
        <encryption xmlns="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:enc="http://www.w3.org/2001/04/xmlenc#">
        <enc:EncryptedData><enc:EncryptionMethod Algorithm="\(algorithm)"/><enc:CipherData><enc:CipherReference URI="x"/>
        </enc:CipherData></enc:EncryptedData></encryption>
        """
    }

    @Test func stopsAtDRM() {
        var book = FakeBook.epub2()
        book["META-INF/encryption.xml"] = encryption("http://www.w3.org/2001/04/xmlenc#aes128-cbc")
        guard case .drm = reason(book) else { Issue.record("missed encryption"); return }
        book["META-INF/rights.xml"] = "<rights xmlns=\"http://ns.adobe.com/adept\"/>"
        #expect(reason(book) == .drm("Adobe"))

        book = .epub2(); book["META-INF/sinf.xml"] = "<sinf/>"
        #expect(reason(book) == .drm("Apple FairPlay"))
        book = .epub2(); book["META-INF/license.lcpl"] = "{}"
        #expect(reason(book) == .drm("Readium LCP"))
    }

    @Test(arguments: ["http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC"])
    func allowsFontObfuscation(algorithm: String) {
        var book = FakeBook.epub2()
        book["META-INF/encryption.xml"] = encryption(algorithm)
        #expect(reason(book) == nil)
    }
}
