import Foundation
import Testing
@testable import EspalierCore

/// Writes books to try the app with: ESPALIER_SAMPLES=/some/folder swift test --filter SampleBooks
struct SampleBooks {
    static let folder = ProcessInfo.processInfo.environment["ESPALIER_SAMPLES"]

    @Test(.enabled(if: folder != nil)) func write() throws {
        let folder = URL(filePath: Self.folder!)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let titles = [
            ("L’Étranger", "Albert Camus"), ("Good Omens", "Terry Pratchett & Neil Gaiman"), ("Emma", "Jane Austen"),
            ("Le Comte de Monte-Cristo", "Alexandre Dumas"), ("Middlemarch", "George Eliot"), ("Dracula", "Bram Stoker"),
            ("Moby-Dick; or, The Whale", "Herman Melville"), ("Les Misérables", "Victor Hugo"), ("Pan Tadeusz", "Adam Mickiewicz"),
            ("Fru Inger til Østråt", "Henrik Ibsen"), ("Frankenstein; or, The Modern Prometheus, in Three Volumes", "Mary Shelley"),
            ("Germinal", "Émile Zola"), ("こころ", "夏目漱石"), ("Война и мир", "Лев Толстой"), ("The Time Machine", "H. G. Wells"),
            ("Candide", "Voltaire"), ("Walden", "Henry David Thoreau"), ("Dubliners", "James Joyce"), ("Nana", "Émile Zola"),
            ("The Trial", "Franz Kafka"),
        ]
        for (index, (title, authors)) in titles.enumerated() {
            let source = folder.appending(path: "source"), result = folder.appending(path: String(format: "book-%02d.epub", index + 1))
            var book = index.isMultiple(of: 2) ? FakeBook.epub2() : FakeBook.epub3()
            let opf = index.isMultiple(of: 2) ? "OEBPS/content.opf" : "package.opf"
            book[opf] = book[opf].replacing(/9782070360024|12345678-/, with: "\(10_000_000 + index)-")
            let page = index.isMultiple(of: 2) ? "OEBPS/text/chapitre 1.xhtml" : "c1.xhtml"
            let text = (1...400).map { "<p>Paragraph \($0). The kettle whistled twice, and nobody came down until the rain had stopped.</p>" }.joined()
            book[page] = FakeBook.page("One", "<h1>\(title)</h1>\(text)")
            try book.write(to: source)
            var edit = MetadataEdit()
            edit.title = title
            edit.authors = authors
            if index > 1 { edit.series = "" }
            if index % 5 != 3 {
                edit.cover = FakeBook.image(.jpeg, width: 600, height: 900, gray: CGFloat(index) / 20)
            }
            try EPUB(url: source).write(applying: edit, to: result)
            try FileManager.default.removeItem(at: source)
        }
        var protected = FakeBook.epub2()
        protected["META-INF/rights.xml"] = "<rights xmlns=\"http://ns.adobe.com/adept\"/>"
        try protected.write(to: folder.appending(path: "protected.epub"))
        try Data("not a book".utf8).write(to: folder.appending(path: "broken.epub"))
    }
}

/// Tries your own books: ESPALIER_BOOKS=/folder/of/epubs swift test --filter RealBooks
/// Works on copies in a temporary folder and only reads the originals.
struct RealBooks {
    static let folder = ProcessInfo.processInfo.environment["ESPALIER_BOOKS"]

    @Test(.enabled(if: folder != nil)) func editAndConvert() throws {
        let scratch = try Scratch()
        let kepubify = Kepubify(executable: Kepubify.bundled)
        let files = try FileManager.default.contentsOfDirectory(at: URL(filePath: Self.folder!), includingPropertiesForKeys: nil)
        for file in files where file.pathExtension == "epub" {
            let id = UUID().uuidString
            let copy = scratch.file("\(id).epub"), edited = scratch.file("\(id)-2.epub"), kepub = scratch.file("\(id).kepub.epub")
            try FileManager.default.copyItem(at: file, to: copy)
            let book = try EPUB(url: copy)
            var edit = MetadataEdit()
            edit.title = "Été & <Espalier>"
            edit.series = "Séries"
            edit.seriesNumber = "3"
            edit.cover = FakeBook.image(.png, width: 60, height: 90)
            try book.write(applying: edit, to: edited)
            try kepubify.convert(EPUB(url: edited), to: kepub)

            // Apart from the package file and the cover, every file is the same as before.
            let before = try SafeArchive(url: copy), after = try SafeArchive(url: edited)
            let changed = try before.items.filter { try before.read($0) != after.read($0.path) }.map(\.path)
            print("BOOK \(file.lastPathComponent): \(book.metadata.title) / \(book.metadata.authors) /",
                  "\(before.items.count) files, cover: \(book.cover != nil), changed: \(changed)")
            #expect(changed.count <= 2)
            _ = try XMLDocument(data: after.read(changed.first { $0.hasSuffix(".opf") }!))
        }
    }
}
