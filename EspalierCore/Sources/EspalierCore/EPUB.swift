import Foundation

/// An EPUB that has passed Espalier's checks. `url` is always a temporary copy, never the original.
public struct EPUB: Sendable {
    public let url: URL
    public let metadata: BookMetadata
    public let identity: BookIdentity
    /// The current cover image, if the book has one.
    public let cover: Data?
    private let packagePath: String
    private let coverPath: String?

    private static let maxXMLSize: UInt64 = 16 << 20

    public init(url: URL, limits: ArchiveLimits = ArchiveLimits()) throws {
        let archive = try SafeArchive(url: url, limits: limits)
        try Self.checkForDRM(archive)
        let path = try Self.packagePath(in: archive)
        let document = try PackageDocument(data: archive.read(path, limit: Self.maxXMLSize))
        let coverPath = Self.coverPath(in: archive, document: document, packagePath: path)

        self.url = url
        self.packagePath = path
        self.metadata = document.metadata
        self.identity = document.identity
        self.coverPath = coverPath
        self.cover = coverPath.flatMap { try? archive.read($0, limit: 64 << 20) }
    }

    /// Writes a new EPUB with the edit applied, then reads it back to make sure it says what it should.
    public func write(applying edit: MetadataEdit = MetadataEdit(), to destination: URL) throws {
        let archive = try SafeArchive(url: url)
        let original = try archive.read(packagePath, limit: Self.maxXMLSize)
        var document = try PackageDocument(data: original)
        try document.apply(edit)

        var replacements: [String: Data] = [:]
        var additions: [(path: String, data: Data)] = []
        if let image = edit.cover {
            try replaceCover(with: image, in: &document, archive: archive, replacements: &replacements, additions: &additions)
        }
        let edited = document.data
        if edited != original { replacements[packagePath] = edited }

        do {
            let writer = try EPUBWriter(url: destination)
            for item in archive.items where item.path != "mimetype" {
                let data = try replacements[item.path] ?? archive.read(item)
                try writer.add(item.path, data: data, compressed: item.entry.isCompressed,
                               date: item.entry.fileAttributes[.modificationDate] as? Date, isDirectory: item.isDirectory)
            }
            for addition in additions {
                try writer.add(addition.path, data: addition.data, compressed: false, date: nil)
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error is EspalierError ? error : EspalierError.onThisMac(error, otherwise: "The new copy couldn’t be made. Check this Mac’s free space, then try again.")
        }

        var expected = edit.applied(to: metadata)
        let written = try EPUB(url: destination).metadata
        if expected.authors.isEmpty {
            // With no author left, an editor or illustrator is shown instead.
            (expected.authors, expected.authorSort) = (written.authors, written.authorSort)
        }
        guard written == expected else {
            try? FileManager.default.removeItem(at: destination)
            throw EspalierError.fileProblem("Espalier Books couldn’t apply these edits to this book, so it wrote nothing.")
        }
    }

    // MARK: Container

    private static func packagePath(in archive: SafeArchive) throws -> String {
        guard archive.contains("META-INF/container.xml") else { throw EspalierError.notAnEPUB }
        let data = try archive.read("META-INF/container.xml", limit: maxXMLSize)
        let root = try XMLScanner.parse(TextEncoding(detecting: data).decode(data))
        let files = root.descendants { $0.localName == "rootfile" }
        let file = files.first { $0["media-type"] == "application/oebps-package+xml" } ?? files.first
        guard let path = file?["full-path"], !path.isEmpty else {
            throw EspalierError.damaged("it doesn’t say where its book information is.")
        }
        if archive.contains(path) { return path }
        if let decoded = path.removingPercentEncoding, archive.contains(decoded) { return decoded }
        throw EspalierError.damaged("its book information is missing.")
    }

    // MARK: DRM

    private static let fontObfuscation: Set = [
        "http://www.idpf.org/2008/embedding", "http://ns.adobe.com/pdf/enc#RC",
    ]

    private static func checkForDRM(_ archive: SafeArchive) throws {
        if archive.contains("META-INF/sinf.xml") { throw EspalierError.drm("Apple FairPlay") }
        if archive.contains("META-INF/license.lcpl") { throw EspalierError.drm("Readium LCP") }
        var scheme = "unknown type"
        if archive.contains("META-INF/rights.xml") {
            let text = String(decoding: try archive.read("META-INF/rights.xml", limit: maxXMLSize), as: UTF8.self)
            if text.contains("ns.adobe.com/adept") { throw EspalierError.drm("Adobe") }
            if text.contains("kdrm") { throw EspalierError.drm("Kobo") }
            scheme = "unknown type, with a rights file"
        }
        guard archive.contains("META-INF/encryption.xml") else { return }
        let data = try archive.read("META-INF/encryption.xml", limit: maxXMLSize)
        let root = try XMLScanner.parse(TextEncoding(detecting: data).decode(data))
        for item in root.descendants(where: { $0.localName == "EncryptedData" }) {
            let algorithm = item.children.first { $0.localName == "EncryptionMethod" }?["Algorithm"] ?? ""
            // Obfuscated fonts are fine: the key is the book's identifier, which Espalier never changes.
            guard fontObfuscation.contains(algorithm) else { throw EspalierError.drm(scheme) }
        }
    }

    // MARK: Cover

    private static func coverPath(in archive: SafeArchive, document: PackageDocument, packagePath: String) -> String? {
        func resolve(_ href: String, from base: String) -> String? {
            BookPath.resolve(href, from: base).flatMap { archive.contains($0) ? $0 : nil }
        }
        if let item = document.declaredCover, let path = resolve(item.href, from: packagePath) { return path }
        let images = Set(document.manifest.filter { $0.mediaType.hasPrefix("image/") }
            .compactMap { resolve($0.href, from: packagePath) })
        guard let href = document.guideCoverHref, let page = resolve(href, from: packagePath) else { return nil }
        if images.contains(page) { return page }
        guard let data = try? archive.read(page, limit: maxXMLSize),
              let match = String(decoding: data, as: UTF8.self)
                .firstMatch(of: /<(?:[a-z]+:)?ima?ge?\s[^>]*?(?:src|href)\s*=\s*["']([^"']+)["']/),
              let image = resolve(XMLText.decode(String(match.1)), from: page), images.contains(image)
        else { return nil }
        return image
    }

    private func replaceCover(with image: Data, in document: inout PackageDocument, archive: SafeArchive,
                              replacements: inout [String: Data], additions: inout [(path: String, data: Data)]) throws {
        let item = document.manifest.first { coverPath != nil && BookPath.resolve($0.href, from: packagePath) == coverPath }
        if let coverPath, let item, let type = CoverImage.type(forMediaType: item.mediaType) {
            // Same name and format, so pages that show the cover keep working.
            replacements[coverPath] = try CoverImage.encoded(image, as: type)
            if document.declaredCover == nil { try document.declareCover(href: item.href, mediaType: item.mediaType) }
            return
        }
        let folder = packagePath.lastIndex(of: "/").map { String(packagePath[...$0]) } ?? ""
        let used = Set(archive.items.map { $0.path.lowercased() })
        let name = (1...).lazy.map { $0 == 1 ? "espalier-cover.jpg" : "espalier-cover-\($0).jpg" }
            .first { !used.contains((folder + $0).lowercased()) }!
        additions.append((folder + name, try CoverImage.encoded(image, as: .jpeg)))
        try document.declareCover(href: name, mediaType: "image/jpeg")
    }
}

enum BookPath {
    /// Resolves a link inside the book. Returns `nil` for anything outside it.
    static func resolve(_ href: String, from base: String) -> String? {
        let href = href.prefix { $0 != "#" && $0 != "?" }
        guard !href.isEmpty, !href.contains(":"), !href.hasPrefix("/") else { return nil }
        var parts = base.split(separator: "/").dropLast().map(String.init)
        for part in (href.removingPercentEncoding ?? String(href)).split(separator: "/") {
            switch part {
            case ".": continue
            case "..":
                guard !parts.isEmpty else { return nil }
                parts.removeLast()
            default: parts.append(String(part))
            }
        }
        return parts.joined(separator: "/")
    }
}
