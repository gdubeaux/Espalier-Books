import Foundation

/// The fields Espalier shows. An empty string means the book doesn't have that field.
public struct BookMetadata: Equatable, Sendable {
    public var title = ""
    /// Several authors are written "A & B".
    public var authors = ""
    public var authorSort = ""
    public var series = ""
    public var seriesNumber = ""
    public var language = ""
    public var publisher = ""
    public var description = ""

    public init() {}

    /// "3.0" reads as "3".
    static func shortNumber(_ text: String) -> String {
        text.contains(/^\d+\.0+$/) ? String(text.prefix { $0 != "." }) : text
    }

    static func names(in text: String) -> [String] {
        text.components(separatedBy: "&").map(XMLText.line).filter { !$0.isEmpty }
    }
}

/// The changes to make to a book. A field that is `nil` wasn't touched and won't be written.
public struct MetadataEdit: Equatable, Sendable {
    public var title: String?
    public var authors: String?
    public var authorSort: String?
    public var series: String?
    public var seriesNumber: String?
    public var language: String?
    public var publisher: String?
    public var description: String?
    /// Image data for a new cover.
    public var cover: Data?

    public init() {}

    public var isEmpty: Bool { self == MetadataEdit() }

    /// The same edit the way it will read back: no stray spaces or HTML, and "1,5" written as "1.5".
    var normalized: MetadataEdit {
        func names(_ text: String) -> String { BookMetadata.names(in: XMLText.clean(text)).joined(separator: " & ") }
        var edit = self
        edit.title = title.map(XMLText.line)
        edit.authors = authors.map(names)
        edit.authorSort = authorSort.map(names)
        edit.series = series.map(XMLText.line)
        edit.seriesNumber = seriesNumber.map { XMLText.line($0).replacing(",", with: ".") }
        edit.language = language.map(XMLText.line)
        edit.publisher = publisher.map(XMLText.line)
        edit.description = description.map { text in
            var text = XMLText.clean(text).trimmingCharacters(in: .whitespacesAndNewlines)
            for _ in 0..<5 { text = XMLText.plain(fromHTML: text) }
            return text
        }
        return edit
    }

    /// Why this edit can't be written, or `nil` if it can.
    public func problem(for metadata: BookMetadata) -> String? {
        let edit = normalized
        if edit.title == "" { return "A book needs a title." }
        if let language = edit.language, language.wholeMatch(of: /[A-Za-z]{2,3}(-[A-Za-z0-9]{1,8})*/) == nil {
            return "Language needs a code such as “en”, “fr” or “pt-BR”."
        }
        if let number = edit.seriesNumber, !number.isEmpty {
            if number.wholeMatch(of: /\d{1,6}(\.\d{1,3})?/) == nil { return "The series number must be a number, such as 2 or 2.5." }
            if (edit.series ?? metadata.series).isEmpty { return "A series number needs a series name." }
        }
        if let sort = edit.authorSort, !sort.isEmpty,
           BookMetadata.names(in: edit.authors ?? metadata.authors).isEmpty {
            return "An author sort needs an author."
        }
        return nil
    }

    /// What the book will say once this edit is written.
    public func applied(to metadata: BookMetadata) -> BookMetadata {
        let edit = normalized
        var result = metadata
        if let title = edit.title { result.title = title }
        if let authors = edit.authors, authors != metadata.authors {
            result.authors = authors
            result.authorSort = AuthorSort.renewed(metadata.authorSort, from: metadata.authors, to: authors)
        }
        if let sort = edit.authorSort { result.authorSort = sort }
        if let series = edit.series { result.series = series }
        if let number = edit.seriesNumber { result.seriesNumber = BookMetadata.shortNumber(number) }
        if result.series.isEmpty { result.seriesNumber = "" }
        if let language = edit.language { result.language = language }
        if let publisher = edit.publisher { result.publisher = publisher }
        if let description = edit.description { result.description = description }
        return result
    }
}

enum AuthorSort {
    /// "Ursula K. Le Guin" becomes "Le Guin, Ursula K."
    static func sortName(for name: String) -> String {
        var words = name.split(separator: " ").map(String.init)
        guard words.count > 1, !name.contains(",") else { return name }
        var suffix = ""
        if ["jr", "jr.", "sr", "sr.", "ii", "iii", "iv"].contains(words.last!.lowercased()), words.count > 2 {
            suffix = ", " + words.removeLast()
        }
        var start = words.count - 1
        let particles: Set = ["le", "la", "du", "des", "van", "von", "der", "den", "ten", "ter", "del", "della", "di", "da"]
        while start > 1, particles.contains(words[start - 1].lowercased()) { start -= 1 }
        return words[start...].joined(separator: " ") + ", " + words[..<start].joined(separator: " ") + suffix
    }

    /// Keeps the sort names of authors who stay and makes new ones for the rest.
    /// A book that had no sort name doesn't get one.
    static func renewed(_ sort: String, from old: String, to new: String) -> String {
        guard !sort.isEmpty else { return "" }
        let oldNames = BookMetadata.names(in: old), oldSorts = BookMetadata.names(in: sort)
        let known = oldNames.count == oldSorts.count
            ? Dictionary(zip(oldNames, oldSorts), uniquingKeysWith: { first, _ in first }) : [:]
        return BookMetadata.names(in: new).map { known[$0] ?? sortName(for: $0) }.joined(separator: " & ")
    }
}
