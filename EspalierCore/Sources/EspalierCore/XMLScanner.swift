import Foundation

/// An element with the byte ranges it occupies, so it can be edited without touching anything around it.
final class XMLNode {
    struct Attribute {
        let name: String
        let value: String
        /// The bytes between the quotes.
        let valueRange: Range<Int>
        /// The whole `name="value"`.
        let range: Range<Int>
        var localName: String { XMLNode.split(name).local }
        var prefix: String { XMLNode.split(name).prefix }
    }

    let name: String
    let attributes: [Attribute]
    let startTag: Range<Int>
    let isSelfClosing: Bool
    fileprivate(set) var endTag: Range<Int>
    fileprivate(set) var children: [XMLNode] = []
    fileprivate(set) var text = ""
    fileprivate(set) weak var parent: XMLNode?

    fileprivate init(name: String, attributes: [Attribute], startTag: Range<Int>, isSelfClosing: Bool) {
        self.name = name
        self.attributes = attributes
        self.startTag = startTag
        self.isSelfClosing = isSelfClosing
        self.endTag = startTag.upperBound..<startTag.upperBound
    }

    var range: Range<Int> { startTag.lowerBound..<endTag.upperBound }
    var content: Range<Int> { startTag.upperBound..<endTag.lowerBound }
    var localName: String { Self.split(name).local }
    var prefix: String { Self.split(name).prefix }

    /// All text inside, with entities decoded and surrounding whitespace removed.
    var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The text as one line.
    var line: String { XMLText.line(text) }

    subscript(attribute: String) -> String? {
        attributes.first { $0.name == attribute }?.value
    }

    func attribute(localName: String) -> Attribute? {
        attributes.first { $0.localName == localName && $0.prefix != "xmlns" }
    }

    func descendants(where matches: (XMLNode) -> Bool) -> [XMLNode] {
        children.flatMap { (matches($0) ? [$0] : []) + $0.descendants(where: matches) }
    }

    /// Whether there are at most this many elements inside, at any depth.
    func hasAtMost(_ limit: Int) -> Bool {
        var count = 0, waiting = children
        while let node = waiting.popLast() {
            count += 1
            guard count <= limit else { return false }
            waiting += node.children
        }
        return true
    }

    func firstDescendant(localName: String) -> XMLNode? {
        for child in children {
            if child.localName == localName { return child }
            if let found = child.firstDescendant(localName: localName) { return found }
        }
        return nil
    }

    /// The namespace bound to a prefix at this element.
    func namespace(for prefix: String) -> String? {
        let key = prefix.isEmpty ? "xmlns" : "xmlns:\(prefix)"
        return self[key] ?? parent?.namespace(for: prefix)
    }

    var namespace: String? { namespace(for: prefix) }

    /// A non-empty prefix bound to a namespace at this element.
    func prefix(for namespace: String) -> String? {
        for attribute in attributes where attribute.prefix == "xmlns" && attribute.value == namespace {
            return attribute.localName
        }
        guard let found = parent?.prefix(for: namespace), self.namespace(for: found) == namespace else { return nil }
        return found
    }

    static func split(_ name: String) -> (prefix: String, local: String) {
        guard let colon = name.firstIndex(of: ":") else { return ("", name) }
        return (String(name[..<colon]), String(name[name.index(after: colon)...]))
    }
}

/// A deliberately small XML reader for untrusted files. It has no DTD support at all: entities can't be
/// defined, nothing external is ever loaded, and a document that tries is refused.
struct XMLScanner {
    private static let maxDepth = 200
    /// A book can have 10,000 files, each with a few entries. This is well above that.
    private static let maxElements = 100_000
    /// Real ones have a handful.
    private static let maxAttributes = 100
    private let bytes: [UInt8]
    private var position = 0

    static func parse(_ bytes: [UInt8]) throws -> XMLNode {
        var scanner = XMLScanner(bytes: bytes)
        return try scanner.document()
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    static func broken(_ detail: String) -> EspalierError {
        .damaged("its book information can’t be read (\(detail)).")
    }

    private mutating func document() throws -> XMLNode {
        var root: XMLNode?
        var stack: [XMLNode] = []
        var count = 0
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { position = 3 }

        while position < bytes.count {
            guard bytes[position] == UInt8(ascii: "<") else {
                let start = position
                while position < bytes.count, bytes[position] != UInt8(ascii: "<") { position += 1 }
                if !stack.isEmpty {
                    Self.append(XMLText.decode(string(start..<position)), to: stack)
                }
                continue
            }
            if starts(with: "<!--") {
                position = try end(of: "-->", from: position + 4)
            } else if starts(with: "<![CDATA[") {
                let start = position + 9
                position = try end(of: "]]>", from: start)
                Self.append(string(start..<(position - 3)), to: stack)
            } else if starts(with: "<?") {
                position = try end(of: "?>", from: position + 2)
            } else if starts(with: "<!") {
                try skipDoctype()
            } else if starts(with: "</") {
                let start = position
                position += 2
                let name = readName()
                skipSpace()
                guard position < bytes.count, bytes[position] == UInt8(ascii: ">") else {
                    throw Self.broken("a tag isn’t closed")
                }
                position += 1
                guard let node = stack.popLast(), node.name == name else { throw Self.broken("its tags don’t match") }
                node.endTag = start..<position
            } else {
                let node = try startTag()
                count += 1
                guard count <= Self.maxElements else { throw Self.broken("it has too many entries") }
                if let parent = stack.last {
                    node.parent = parent
                    parent.children.append(node)
                } else if root == nil {
                    root = node
                } else {
                    throw Self.broken("it has more than one root")
                }
                if !node.isSelfClosing {
                    stack.append(node)
                    guard stack.count <= Self.maxDepth else { throw EspalierError.unsafe("its XML is nested too deeply.") }
                }
            }
        }
        guard let root, stack.isEmpty else { throw Self.broken("it stops too early") }
        return root
    }

    private static func append(_ text: String, to stack: [XMLNode]) {
        for node in stack.suffix(8) { node.text += text }
    }

    private mutating func startTag() throws -> XMLNode {
        let start = position
        position += 1
        let name = readName()
        guard !name.isEmpty else { throw Self.broken("a stray “<”") }
        var attributes: [XMLNode.Attribute] = []
        while true {
            skipSpace()
            guard position < bytes.count else { throw Self.broken("a tag isn’t closed") }
            if bytes[position] == UInt8(ascii: ">") {
                position += 1
                return XMLNode(name: name, attributes: attributes, startTag: start..<position, isSelfClosing: false)
            }
            if starts(with: "/>") {
                position += 2
                return XMLNode(name: name, attributes: attributes, startTag: start..<position, isSelfClosing: true)
            }
            guard attributes.count < Self.maxAttributes else { throw Self.broken("it has too many entries") }
            let attributeStart = position
            let attributeName = readName()
            guard !attributeName.isEmpty else { throw Self.broken("a bad attribute") }
            skipSpace()
            guard position < bytes.count, bytes[position] == UInt8(ascii: "=") else { throw Self.broken("a bad attribute") }
            position += 1
            skipSpace()
            guard position < bytes.count, bytes[position] == UInt8(ascii: "\"") || bytes[position] == UInt8(ascii: "'")
            else { throw Self.broken("a bad attribute") }
            let quote = bytes[position]
            position += 1
            let valueStart = position
            while position < bytes.count, bytes[position] != quote { position += 1 }
            guard position < bytes.count else { throw Self.broken("a bad attribute") }
            let valueRange = valueStart..<position
            position += 1
            attributes.append(.init(name: attributeName, value: XMLText.decode(string(valueRange)),
                                    valueRange: valueRange, range: attributeStart..<position))
        }
    }

    private mutating func skipDoctype() throws {
        while position < bytes.count, bytes[position] != UInt8(ascii: ">") {
            if bytes[position] == UInt8(ascii: "[") {
                throw EspalierError.unsafe("its XML defines its own entities.")
            }
            position += 1
        }
        guard position < bytes.count else { throw Self.broken("a tag isn’t closed") }
        position += 1
    }

    private mutating func readName() -> String {
        let start = position
        while position < bytes.count {
            switch bytes[position] {
            case 0x00...0x20, UInt8(ascii: "="), UInt8(ascii: ">"), UInt8(ascii: "/"), UInt8(ascii: "<"),
                 UInt8(ascii: "\""), UInt8(ascii: "'"):
                return string(start..<position)
            default:
                position += 1
            }
        }
        return string(start..<position)
    }

    private mutating func skipSpace() {
        while position < bytes.count, XMLText.isSpace(bytes[position]) { position += 1 }
    }

    private func starts(with text: StaticString) -> Bool {
        let length = text.utf8CodeUnitCount
        guard position + length <= bytes.count else { return false }
        return (0..<length).allSatisfy { bytes[position + $0] == text.utf8Start[$0] }
    }

    private func end(of marker: String, from start: Int) throws -> Int {
        let marker = Array(marker.utf8)
        var index = start
        while index + marker.count <= bytes.count {
            if bytes[index] == marker[0], bytes[index..<(index + marker.count)].elementsEqual(marker) {
                return index + marker.count
            }
            index += 1
        }
        throw Self.broken("it stops too early")
    }

    private func string(_ range: Range<Int>) -> String { String(decoding: bytes[range], as: UTF8.self) }
}

enum XMLText {
    static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || byte == 0x09 || byte == 0x0A || byte == 0x0D }

    /// Decodes the five built-in entities and character references. Anything else stays as written.
    static func decode(_ text: String) -> String {
        guard text.contains("&") else { return text }
        var result = ""
        var rest = text[...]
        while let ampersand = rest.firstIndex(of: "&") {
            result += rest[..<ampersand]
            rest = rest[ampersand...]
            guard let semicolon = rest.prefix(12).firstIndex(of: ";"),
                  let decoded = entity(rest[rest.index(after: ampersand)..<semicolon])
            else {
                result.append("&")
                rest = rest.dropFirst()
                continue
            }
            result += decoded
            rest = rest[rest.index(after: semicolon)...]
        }
        return result + rest
    }

    private static func entity(_ name: Substring) -> String? {
        switch name {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        default:
            guard name.hasPrefix("#") else { return nil }
            let digits = name.dropFirst()
            let value = digits.hasPrefix("x") || digits.hasPrefix("X")
                ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
            guard let value, let scalar = Unicode.Scalar(value), isAllowed(scalar) else { return nil }
            return String(scalar)
        }
    }

    static func escape(_ text: String) -> String {
        clean(text).replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
    }

    static func escapeAttribute(_ text: String) -> String {
        escape(text).replacing("\"", with: "&quot;").replacing("'", with: "&#39;")
            .replacing("\n", with: "&#10;").replacing("\t", with: "&#9;")
    }

    /// One line of clean text, with every run of spaces and line breaks as a single space.
    static func line(_ text: String) -> String {
        clean(text).split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Drops the characters XML can't hold, such as ones that come along with a paste.
    static func clean(_ text: String) -> String {
        var scalars = String.UnicodeScalarView()
        scalars.append(contentsOf: text.replacing("\r\n", with: "\n").unicodeScalars.lazy.filter(isAllowed))
        return String(scalars)
    }

    private static func isAllowed(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x09, 0x0A, 0x0D, 0x20...0xD7FF, 0xE000...0xFFFD, 0x10000...0x10FFFF: true
        default: false
        }
    }

    /// Turns the HTML that many descriptions hold into plain text, without a web engine.
    static func plain(fromHTML html: String) -> String {
        guard html.contains(/<\/?[A-Za-z][^>]*>/) else { return html }
        // Line breaks only mean something if the text doesn't use tags for them.
        let hasBlocks = html.contains(/(?i)<(p|br|div|li|h[1-6]|blockquote)[\s\/>]/)
        let text = (hasBlocks ? html.replacing(/\s+/, with: " ") : html)
            .replacing(/(?i)<br\s*\/?>\s*/, with: "\n")
            .replacing(/(?i)<\/(p|div|li|h[1-6]|blockquote)\s*>\s*/, with: "\n\n")
            .replacing(/<\/?[A-Za-z!][^>]*>/, with: "")
        return decode(text).replacing("&nbsp;", with: " ").replacing(/\n{3,}/, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
