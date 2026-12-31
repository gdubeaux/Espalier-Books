import Foundation

/// The OPF file of a book. Each change replaces the bytes of one element or attribute and nothing else.
struct PackageDocument {
    private static let dc = "http://purl.org/dc/elements/1.1/"
    private static let opf = "http://www.idpf.org/2007/opf"
    /// Titles, authors, subjects, and what describes them. An anthology with a hundred authors has about 400. Looking up what
    /// belongs to each one takes four times as long for twice as many, so a file with tens of thousands would keep a Mac busy.
    static let maxEntries = 1000

    private var bytes: [UInt8]
    private var root: XMLNode
    private let encoding: TextEncoding

    init(data: Data) throws {
        encoding = TextEncoding(detecting: data)
        bytes = try encoding.decode(data)
        root = try XMLScanner.parse(bytes)
        guard root.localName.lowercased() == "package", metadataNode != nil, manifestNode != nil else {
            throw EspalierError.damaged("its book information is incomplete.")
        }
        guard metadataNode!.hasAtMost(Self.maxEntries) else { throw XMLScanner.broken("it has too many entries") }
    }

    var data: Data { encoding.encode(bytes) }

    var isEPUB3: Bool { (root["version"] ?? "").hasPrefix("3") }

    // MARK: Finding things

    private var metadataNode: XMLNode? { root.children.first { $0.localName == "metadata" } }
    private var manifestNode: XMLNode? { root.children.first { $0.localName == "manifest" } }

    private func dcNodes(_ name: String) -> [XMLNode] {
        metadataNode?.descendants {
            $0.localName.lowercased() == name && ($0.namespace?.lowercased() == Self.dc || $0.prefix == "dc")
        } ?? []
    }

    private var metas: [XMLNode] { metadataNode?.descendants { $0.localName == "meta" } ?? [] }

    private func meta(named name: String) -> XMLNode? { metas.first { $0["name"] == name } }

    private func refinements(of node: XMLNode, _ property: String? = nil) -> [XMLNode] {
        guard let id = node["id"] else { return [] }
        return metadataNode?.descendants {
            $0["refines"]?.trimmingCharacters(in: .whitespaces) == "#\(id)"
                && (property == nil || $0["property"] == property)
        } ?? []
    }

    private var titleNode: XMLNode? {
        let titles = dcNodes("title")
        return titles.first { refinements(of: $0, "title-type").contains { $0.line == "main" } }
            ?? titles.first { !$0.line.isEmpty } ?? titles.first
    }

    /// Creators who are authors. If no one is marked as one, every creator counts.
    private var authorNodes: [XMLNode] {
        let creators = dcNodes("creator")
        let authors = creators.filter {
            let role = refinements(of: $0, "role").first?.line ?? $0.attribute(localName: "role")?.value
            return role == nil || role == "" || role == "aut"
        }
        return authors.isEmpty ? creators : authors
    }

    private func sortName(of creator: XMLNode) -> String {
        refinements(of: creator, "file-as").first?.line
            ?? creator.attribute(localName: "file-as").map { XMLText.line($0.value) } ?? ""
    }

    private var seriesCollection: XMLNode? {
        let collections = metas.filter { $0["property"] == "belongs-to-collection" && $0["refines"] == nil }
        func type(_ node: XMLNode) -> String? { refinements(of: node, "collection-type").first?.line }
        return collections.first { type($0) == "series" } ?? collections.first { type($0) == nil }
    }

    // MARK: Reading

    var metadata: BookMetadata {
        var result = BookMetadata()
        result.title = titleNode?.line ?? ""
        result.authors = authorNodes.map(\.line).filter { !$0.isEmpty }.joined(separator: " & ")
        result.authorSort = authorNodes.map(sortName).filter { !$0.isEmpty }.joined(separator: " & ")
        result.language = dcNodes("language").first?.line ?? ""
        result.publisher = dcNodes("publisher").first?.line ?? ""
        result.description = XMLText.plain(fromHTML: dcNodes("description").first?.trimmedText ?? "")
        if let collection = seriesCollection, !collection.line.isEmpty {
            result.series = collection.line
            result.seriesNumber = refinements(of: collection, "group-position").first?.line ?? ""
        } else if let series = meta(named: "calibre:series")?["content"], !series.isEmpty {
            result.series = XMLText.line(series)
        }
        if !result.series.isEmpty, result.seriesNumber.isEmpty {
            result.seriesNumber = XMLText.line(meta(named: "calibre:series_index")?["content"] ?? "")
        }
        result.seriesNumber = BookMetadata.shortNumber(result.seriesNumber)
        return result
    }

    /// The package names one identifier as the unique one. Edits leave it alone.
    var identity: BookIdentity {
        let identifiers = dcNodes("identifier").filter { !$0.line.isEmpty }
        let unique = identifiers.first { $0["id"] != nil && $0["id"] == root["unique-identifier"] } ?? identifiers.first
        // The converter adds a page of its own to some books.
        let pages = manifest.filter { $0.mediaType.contains("html") && !$0.id.hasPrefix("kepubify-") }
        return BookIdentity(identifier: unique?.line ?? "", pages: pages.map(\.href).sorted())
    }

    // MARK: Editing

    mutating func apply(_ edit: MetadataEdit) throws {
        let before = metadata
        let edit = edit.normalized
        if let problem = edit.problem(for: before) { throw EspalierError.invalidEdit(problem) }
        let after = edit.applied(to: before)

        if after.title != before.title { try setFirst("title", to: after.title, node: { $0.titleNode }) }
        if after.authors != before.authors { try setAuthors(BookMetadata.names(in: after.authors)) }
        if after.authorSort != metadata.authorSort { try setAuthorSort(after.authorSort) }
        if after.series != before.series || after.seriesNumber != before.seriesNumber {
            try setSeries(after.series, number: after.seriesNumber)
        }
        for (name, path) in [("language", \BookMetadata.language), ("publisher", \.publisher), ("description", \.description)]
        where after[keyPath: path] != before[keyPath: path] {
            try setFirst(name, to: after[keyPath: path]) { $0.dcNodes(name).first }
        }
    }

    /// Changes the first element of a kind, adds it if it's missing, or removes them all for an empty value.
    private mutating func setFirst(_ name: String, to value: String, node: (Self) -> XMLNode?) throws {
        if value.isEmpty {
            while let node = dcNodes(name).first { try remove(node) }
        } else if let node = node(self) {
            try setText(of: node, to: value)
        } else {
            try insertDC(name, value: value)
        }
    }

    private mutating func setAuthors(_ names: [String]) throws {
        let old = authorNodes
        // An author who stays keeps the whole element, with its role and sort name.
        var free = Array(old.indices)
        var sources: [Int?] = names.map { name in
            guard let position = free.firstIndex(where: { old[$0].line == name }) else { return nil }
            return free.remove(at: position)
        }
        for index in sources.indices where sources[index] == nil && !free.isEmpty {
            let position = free.firstIndex(of: index) ?? 0
            sources[index] = free.remove(at: position)
        }

        let elements: [String] = zip(names, sources).map { name, source in
            guard let source else { return dcElement("creator", value: name) }
            let node = old[source]
            return node.line == name ? string(node.range) : string(node, withText: name)
        }
        let removedIDs = free.compactMap { old[$0]["id"] }

        // Work from the end so that earlier ranges stay valid.
        let shared = min(old.count, elements.count)
        for node in old[shared...].reversed() { splice(rangeWithIndent(of: node), "") }
        if let last = shared > 0 ? old[shared - 1] : nil, elements.count > shared {
            let extra = elements[shared...].map { indent(of: last) + $0 }.joined()
            splice(last.range.upperBound..<last.range.upperBound, extra)
        }
        for index in (0..<shared).reversed() where string(old[index].range) != elements[index] {
            splice(old[index].range, elements[index])
        }
        try rescan()
        if old.isEmpty {
            for name in names { try insertDC("creator", value: name) }
        }
        for id in removedIDs { try removeRefinements(ofID: id) }
    }

    private mutating func setAuthorSort(_ value: String) throws {
        let parts = BookMetadata.names(in: value)
        let count = authorNodes.count
        // One name per author if the numbers match, otherwise everything on the first author, as some book tools do.
        for index in 0..<count {
            let sort = parts.count == count ? parts[index] : (index == 0 ? value : "")
            try setSortName(sort, ofAuthor: index)
        }
    }

    private mutating func setSortName(_ value: String, ofAuthor index: Int) throws {
        let node = authorNodes[index]
        guard sortName(of: node) != value else { return }
        if value.isEmpty {
            while let refinement = refinements(of: authorNodes[index], "file-as").first { try remove(refinement) }
            if let attribute = authorNodes[index].attribute(localName: "file-as") { try removeAttribute(attribute) }
        } else if let refinement = refinements(of: node, "file-as").first {
            try setText(of: refinement, to: value)
        } else if let attribute = node.attribute(localName: "file-as") {
            try replace(attribute.valueRange, XMLText.escapeAttribute(value))
        } else if isEPUB3 {
            let id = try ensureID(on: { $0.authorNodes[index] }, base: "creator")
            try insertMeta(refining: id, property: "file-as", value: value, after: { $0.authorNodes[index] })
        } else if let prefix = node.prefix(for: Self.opf) {
            try addAttribute("\(prefix):file-as", value, to: node)
        } else {
            try addAttribute("opf:file-as", value, to: node, extra: " xmlns:opf=\"\(Self.opf)\"")
        }
    }

    private mutating func setSeries(_ name: String, number: String) throws {
        try setNamedMeta("calibre:series", to: name)
        let oldIndex = meta(named: "calibre:series_index")?["content"] ?? ""
        if BookMetadata.shortNumber(oldIndex) != number { try setNamedMeta("calibre:series_index", to: number) }
        guard isEPUB3 else { return }

        guard !name.isEmpty else {
            if let node = seriesCollection {
                let id = node["id"]
                try remove(node)
                if let id { try removeRefinements(ofID: id) }
            }
            return
        }
        if let node = seriesCollection {
            if node.line != name { try setText(of: node, to: name) }
        } else {
            let id = unusedID("series")
            try insertMeta(attributes: "property=\"belongs-to-collection\" id=\"\(id)\"", value: name)
        }
        let id = try ensureID(on: { $0.seriesCollection }, base: "series")
        if refinements(of: seriesCollection!, "collection-type").isEmpty {
            try insertMeta(refining: id, property: "collection-type", value: "series", after: { $0.seriesCollection })
        }
        if let position = refinements(of: seriesCollection!, "group-position").first {
            if number.isEmpty {
                try remove(position)
            } else if BookMetadata.shortNumber(position.line) != number {
                try setText(of: position, to: number)
            }
        } else if !number.isEmpty {
            try insertMeta(refining: id, property: "group-position", value: number) {
                $0.refinements(of: $0.seriesCollection!, "collection-type").last
            }
        }
    }

    private mutating func setNamedMeta(_ name: String, to value: String) throws {
        if value.isEmpty {
            while let node = meta(named: name) { try remove(node) }
        } else if let node = meta(named: name) {
            if let content = node.attribute(localName: "content") {
                if content.value != value { try replace(content.valueRange, XMLText.escapeAttribute(value)) }
            } else {
                try addAttribute("content", value, to: node)
            }
        } else {
            try insertInMetadata("<\(opfName("meta")) name=\"\(name)\" content=\"\(XMLText.escapeAttribute(value))\"/>")
        }
    }

    // MARK: Cover

    struct ManifestItem {
        let id: String
        let href: String
        let mediaType: String
        let properties: [String]
    }

    var manifest: [ManifestItem] {
        (manifestNode?.children ?? []).filter { $0.localName == "item" }.map {
            ManifestItem(id: $0["id"] ?? "", href: $0["href"] ?? "", mediaType: ($0["media-type"] ?? "").lowercased(),
                         properties: ($0["properties"] ?? "").split(whereSeparator: \.isWhitespace).map(String.init))
        }
    }

    /// The cover image the book declares, in the EPUB 3 or EPUB 2 way.
    var declaredCover: ManifestItem? {
        let images = manifest.filter { $0.mediaType.hasPrefix("image/") }
        if let item = images.first(where: { $0.properties.contains("cover-image") }) { return item }
        guard let content = meta(named: "cover")?["content"] else { return nil }
        // Some books wrongly give the file name instead of the id.
        return images.first { $0.id == content } ?? images.first { $0.href == content }
    }

    /// The page or image that an EPUB 2 guide calls the cover.
    var guideCoverHref: String? {
        root.children.first { $0.localName == "guide" }?.children
            .first { $0.localName == "reference" && $0["type"]?.lowercased() == "cover" }?["href"]
    }

    /// Declares an image as the cover, adding it to the manifest if needed.
    mutating func declareCover(href: String, mediaType: String) throws {
        if !manifest.contains(where: { $0.href == href }) {
            let id = unusedID("cover-image")
            let item = "<\(opfName("item")) id=\"\(id)\" href=\"\(XMLText.escapeAttribute(href))\" media-type=\"\(mediaType)\"/>"
            if let last = manifestNode!.children.last {
                try replace(last.range.upperBound..<last.range.upperBound, indent(of: last) + item)
            } else if !manifestNode!.isSelfClosing {
                try replace(manifestNode!.content.lowerBound..<manifestNode!.content.lowerBound, item)
            } else {
                throw EspalierError.damaged("its list of contents is empty.")
            }
        }
        func item(_ document: Self) -> XMLNode? { document.manifestNode?.children.first { $0["href"] == href } }

        if isEPUB3 {
            while let other = manifestNode!.children.first(where: {
                $0["href"] != href && Self.words($0["properties"]).contains("cover-image")
            }) {
                let attribute = other.attribute(localName: "properties")!
                let rest = Self.words(attribute.value).filter { $0 != "cover-image" }
                if rest.isEmpty {
                    try removeAttribute(attribute)
                } else {
                    try replace(attribute.valueRange, XMLText.escapeAttribute(rest.joined(separator: " ")))
                }
            }
            let node = item(self)!
            let properties = Self.words(node["properties"])
            if !properties.contains("cover-image") {
                if let attribute = node.attribute(localName: "properties") {
                    try replace(attribute.valueRange, XMLText.escapeAttribute((properties + ["cover-image"]).joined(separator: " ")))
                } else {
                    try addAttribute("properties", "cover-image", to: node)
                }
            }
        }
        let id = try ensureID(on: item, base: "cover-image")
        try setNamedMeta("cover", to: id)
    }

    private static func words(_ text: String?) -> [String] {
        (text ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
    }

    // MARK: Small edits

    private func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }

    /// Changes bytes without reading the document again. Follow a group of these with `rescan()`.
    private mutating func splice(_ range: Range<Int>, _ text: String) { bytes.replaceSubrange(range, with: text.utf8) }

    private mutating func rescan() throws { root = try XMLScanner.parse(bytes) }

    private mutating func replace(_ range: Range<Int>, _ text: String) throws {
        splice(range, text)
        try rescan()
    }

    /// The element's own text with a new value inside.
    private func string(_ node: XMLNode, withText text: String) -> String {
        guard node.isSelfClosing else {
            return string(node.startTag) + XMLText.escape(text) + string(node.endTag)
        }
        return string(node.startTag).dropLast(2) + ">" + XMLText.escape(text) + "</\(node.name)>"
    }

    private mutating func setText(of node: XMLNode, to text: String) throws {
        try replace(node.range, string(node, withText: text))
    }

    private mutating func addAttribute(_ name: String, _ value: String, to node: XMLNode, extra: String = "") throws {
        let end = node.startTag.lowerBound + 1 + node.name.utf8.count
        try replace(end..<end, "\(extra) \(name)=\"\(XMLText.escapeAttribute(value))\"")
    }

    private mutating func removeAttribute(_ attribute: XMLNode.Attribute) throws {
        var start = attribute.range.lowerBound
        while XMLText.isSpace(bytes[start - 1]) { start -= 1 }
        try replace(start..<attribute.range.upperBound, "")
    }

    private mutating func remove(_ node: XMLNode) throws { try replace(rangeWithIndent(of: node), "") }

    private mutating func removeRefinements(ofID id: String) throws {
        while let node = metadataNode?.descendants(where: {
            $0["refines"]?.trimmingCharacters(in: .whitespaces) == "#\(id)"
        }).first {
            let nested = node["id"]
            try remove(node)
            if let nested, nested != id { try removeRefinements(ofID: nested) }
        }
    }

    /// The line break and spaces before an element, if it starts its own line.
    private func indent(of node: XMLNode) -> String {
        let range = rangeWithIndent(of: node)
        return string(range.lowerBound..<node.range.lowerBound)
    }

    private func rangeWithIndent(of node: XMLNode) -> Range<Int> {
        var start = node.range.lowerBound
        while start > 0, bytes[start - 1] == 0x20 || bytes[start - 1] == 0x09 { start -= 1 }
        guard start > 0, bytes[start - 1] == 0x0A else { return node.range }
        start -= 1
        if start > 0, bytes[start - 1] == 0x0D { start -= 1 }
        return start..<node.range.upperBound
    }

    private mutating func insertInMetadata(_ element: String, after anchor: XMLNode? = nil) throws {
        let parent = metadataNode!
        guard !parent.isSelfClosing else {
            let open = string(parent.startTag).dropLast(2) + ">"
            return try replace(parent.range, open + element + "</\(parent.name)>")
        }
        if let anchor = anchor ?? parent.children.last {
            try replace(anchor.range.upperBound..<anchor.range.upperBound, indent(of: anchor) + element)
        } else {
            try replace(parent.content.lowerBound..<parent.content.lowerBound, element)
        }
    }

    private func dcElement(_ name: String, value: String) -> String {
        // Match the prefix and capitals that the book already uses.
        let sibling = metadataNode?.descendants { $0.namespace?.lowercased() == Self.dc }.first
        let prefix = sibling?.prefix ?? metadataNode?.prefix(for: Self.dc)
        let isCapitalized = sibling?.localName.first?.isUppercase == true
        let tag = (prefix.map { $0.isEmpty ? "" : $0 + ":" } ?? "dc:") + (isCapitalized ? name.capitalized : name)
        let declaration = prefix == nil ? " xmlns:dc=\"\(Self.dc)\"" : ""
        return "<\(tag)\(declaration)>\(XMLText.escape(value))</\(tag)>"
    }

    private mutating func insertDC(_ name: String, value: String) throws {
        let anchor = dcNodes(name).last ?? metadataNode?.descendants { $0.namespace?.lowercased() == Self.dc }.last
        try insertInMetadata(dcElement(name, value: value), after: anchor)
    }

    private func opfName(_ name: String) -> String {
        let prefix = metadataNode?.prefix ?? ""
        return prefix.isEmpty ? name : "\(prefix):\(name)"
    }

    private mutating func insertMeta(attributes: String, value: String, after anchor: XMLNode? = nil) throws {
        let tag = opfName("meta")
        try insertInMetadata("<\(tag) \(attributes)>\(XMLText.escape(value))</\(tag)>", after: anchor)
    }

    private mutating func insertMeta(refining id: String, property: String, value: String,
                                     after anchor: (Self) -> XMLNode?) throws {
        try insertMeta(attributes: "refines=\"#\(XMLText.escapeAttribute(id))\" property=\"\(property)\"",
                       value: value, after: anchor(self))
    }

    private mutating func ensureID(on find: (Self) -> XMLNode?, base: String) throws -> String {
        guard let node = find(self) else { throw EspalierError.damaged("its book information is incomplete.") }
        if let id = node["id"], !id.isEmpty { return id }
        let id = unusedID(base)
        try addAttribute("id", id, to: node)
        return id
    }

    private func unusedID(_ base: String) -> String {
        let used = Set(root.descendants { $0["id"] != nil }.compactMap { $0["id"] })
        guard used.contains(base) else { return base }
        return (2...).lazy.map { "\(base)-\($0)" }.first { !used.contains($0) }!
    }
}

/// The text encoding of an XML file. Espalier edits it as UTF-8 and writes it back the way it was.
struct TextEncoding {
    private let encoding: String.Encoding

    init(detecting data: Data) {
        let start = [UInt8](data.prefix(4))
        if start.starts(with: [0xFF, 0xFE]) || start.starts(with: [0x3C, 0x00]) {
            encoding = .utf16LittleEndian
        } else if start.starts(with: [0xFE, 0xFF]) || start.starts(with: [0x00, 0x3C]) {
            encoding = .utf16BigEndian
        } else {
            let head = String(decoding: data.prefix(200), as: UTF8.self)
            let name = head.firstMatch(of: /^\s*<\?xml[^>]*encoding\s*=\s*["']([A-Za-z0-9._\-]+)["']/)?.1 ?? "utf-8"
            let found = CFStringConvertIANACharSetNameToEncoding(String(name) as CFString)
            encoding = found == kCFStringEncodingInvalidId
                ? .utf8 : String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(found))
        }
    }

    func decode(_ data: Data) throws -> [UInt8] {
        if encoding == .utf8 || encoding == .ascii {
            guard String(validating: data, as: UTF8.self) != nil else {
                throw EspalierError.damaged("its book information isn’t readable text.")
            }
            return [UInt8](data)
        }
        guard let text = String(data: data, encoding: encoding) else {
            throw EspalierError.damaged("its book information isn’t readable text.")
        }
        return Array(text.utf8)
    }

    func encode(_ bytes: [UInt8]) -> Data {
        guard encoding != .utf8 else { return Data(bytes) }
        let text = String(decoding: bytes, as: UTF8.self)
        if let data = text.data(using: encoding) { return data }
        // A character this encoding doesn't have becomes a character reference.
        return text.unicodeScalars.reduce(into: Data()) { data, scalar in
            data.append(String(scalar).data(using: encoding) ?? Data("&#\(scalar.value);".utf8))
        }
    }
}
