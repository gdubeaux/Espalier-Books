import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import ZIPFoundation
@testable import EspalierCore

/// A folder that is removed when the test ends.
final class Scratch: Sendable {
    let url = FileManager.default.temporaryDirectory.appending(path: "EspalierTests-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ name: String) -> URL { url.appending(path: name) }
}

struct FakeBook {
    var files: [(path: String, data: Data)] = []
    var mimetypeFirst = true

    subscript(path: String) -> String {
        get { String(decoding: files.first { $0.path == path }!.data, as: UTF8.self) }
        set { set(path, Data(newValue.utf8)) }
    }

    mutating func set(_ path: String, _ data: Data) {
        if let index = files.firstIndex(where: { $0.path == path }) { files[index].data = data }
        else { files.append((path, data)) }
    }

    func write(to url: URL) throws {
        let archive = try Archive(url: url, accessMode: .create)
        let mimetype = (path: "mimetype", data: Data("application/epub+zip".utf8))
        for (path, data) in mimetypeFirst ? [mimetype] + files : files + [mimetype] {
            try archive.addEntry(with: path, type: .file, uncompressedSize: Int64(data.count),
                                 modificationDate: Date(timeIntervalSince1970: 1_600_000_000),
                                 compressionMethod: path == "mimetype" ? .none : .deflate) { position, size in
                data.subdata(in: Int(position)..<min(Int(position) + size, data.count))
            }
        }
    }

    static func container(_ path: String) -> String {
        """
        <?xml version="1.0"?>
        <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
          <rootfiles><rootfile full-path="\(path)" media-type="application/oebps-package+xml"/></rootfiles>
        </container>
        """
    }

    static func page(_ title: String, _ body: String) -> String {
        """
        <?xml version="1.0" encoding="utf-8"?>
        <html xmlns="http://www.w3.org/1999/xhtml"><head><title>\(title)</title></head><body>\(body)</body></html>
        """
    }

    static let opf2 = """
        <?xml version='1.0' encoding='utf-8'?>
        <package xmlns="http://www.idpf.org/2007/opf" unique-identifier="uid" version="2.0">
          <!-- a comment that must survive -->
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
            <dc:title>L’Étranger &amp; Cie</dc:title>
            <dc:creator opf:role="aut" opf:file-as="Camus, Albert">Albert Camus</dc:creator>
            <dc:contributor opf:role="ill">José Muñoz</dc:contributor>
            <dc:identifier id="uid" opf:scheme="ISBN">9782070360024</dc:identifier>
            <dc:language>fr</dc:language>
            <dc:publisher>Gallimard</dc:publisher>
            <dc:description>&lt;p&gt;L’été s’achève,&lt;/p&gt;&lt;p&gt;la forêt rougit déjà.&lt;/p&gt;</dc:description>
            <dc:date>1942</dc:date>   <dc:subject>Roman</dc:subject>
            <meta name="calibre:series" content="Le cycle de l’absurde"/>
            <meta content='1.0' name='calibre:series_index'/>
            <meta name="cover" content="cover-img"/>
            <meta name="custom" content="keep &quot;me&quot;"/>
          </metadata>
          <manifest>
            <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
            <item id="cover-img" href="images/cover.jpg" media-type="image/jpeg"/>
            <item id="c1" href="text/chapitre%201.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine toc="ncx"><itemref idref="c1"/></spine>
        </package>
        """

    static let opf3 = """
        <?xml version="1.0" encoding="UTF-8"?>
        <package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="pub-id" xml:lang="en">
          <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
            <dc:identifier id="pub-id">urn:uuid:12345678-1234-1234-1234-123456789abc</dc:identifier>
            <dc:title id="sub">A Subtitle</dc:title>
            <meta refines="#sub" property="title-type">subtitle</meta>
            <dc:title id="main">Good Omens</dc:title>
            <meta refines="#main" property="title-type">main</meta>
            <dc:creator id="a1">Terry Pratchett</dc:creator>
            <meta refines="#a1" property="role" scheme="marc:relators">aut</meta>
            <meta refines="#a1" property="file-as">Pratchett, Terry</meta>
            <dc:creator id="a2">Neil Gaiman</dc:creator>
            <meta refines="#a2" property="role" scheme="marc:relators">aut</meta>
            <meta refines="#a2" property="file-as">Gaiman, Neil</meta>
            <dc:creator id="i1">Paul Kidby</dc:creator>
            <meta refines="#i1" property="role" scheme="marc:relators">ill</meta>
            <dc:language>en</dc:language>
            <meta property="dcterms:modified">2020-01-01T00:00:00Z</meta>
          </metadata>
          <manifest>
            <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
            <item id="c1" href="c1.xhtml" media-type="application/xhtml+xml"/>
          </manifest>
          <spine><itemref idref="c1"/></spine>
        </package>
        """

    static func epub2() -> FakeBook {
        var book = FakeBook()
        book["META-INF/container.xml"] = container("OEBPS/content.opf")
        book["OEBPS/content.opf"] = opf2
        book["OEBPS/toc.ncx"] = """
            <?xml version="1.0"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><head/>\
            <docTitle><text>L’Étranger</text></docTitle><navMap><navPoint id="n1" playOrder="1"><navLabel><text>1</text>\
            </navLabel><content src="text/chapitre%201.xhtml"/></navPoint></navMap></ncx>
            """
        book.set("OEBPS/images/cover.jpg", image(.jpeg, width: 60, height: 90))
        book["OEBPS/text/chapitre 1.xhtml"] = page("Un", "<p>L’été s’achève, la forêt rougit déjà. Demain, peut-être la pluie.</p>")
        return book
    }

    static func epub3() -> FakeBook {
        var book = FakeBook()
        book["META-INF/container.xml"] = container("package.opf")
        book["package.opf"] = opf3
        book["nav.xhtml"] = page("Contents", """
            <nav xmlns:epub="http://www.idpf.org/2007/ops" epub:type="toc"><ol><li><a href="c1.xhtml">One</a></li></ol></nav>
            """)
        book["c1.xhtml"] = page("One", "<p>The kettle whistled twice. Nobody came down.</p>")
        return book
    }

    static func image(_ type: UTType, width: Int, height: Int, gray: CGFloat = 0.4) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(red: gray, green: 0.3, blue: 0.7, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }
}

extension Scratch {
    /// Writes the book, opens it, applies an edit and returns the new file's archive.
    func edit(_ book: FakeBook, _ change: (inout MetadataEdit) -> Void) throws -> (epub: EPUB, archive: SafeArchive) {
        let source = file("\(UUID().uuidString).epub"), result = file("\(UUID().uuidString).epub")
        try book.write(to: source)
        var edit = MetadataEdit()
        change(&edit)
        try EPUB(url: source).write(applying: edit, to: result)
        return (try EPUB(url: result), try SafeArchive(url: result))
    }

    func open(_ book: FakeBook) throws -> EPUB {
        let source = file("\(UUID().uuidString).epub")
        try book.write(to: source)
        return try EPUB(url: source)
    }
}

extension SafeArchive {
    func text(_ path: String) throws -> String { String(decoding: try read(path), as: UTF8.self) }
}
