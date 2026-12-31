import Foundation

/// What a title says about its series, such as "The Way of Kings (The Stormlight Archive, Book 1)".
public struct SeriesTitle: Equatable, Sendable {
    public var title: String
    public var series = ""
    public var number = ""

    public init(_ text: String) {
        let text = XMLText.line(text.replacing("\u{A0}", with: " "))
        title = text
        // "L'Assassin royal (Tome 1) - L'Apprenti assassin", "Les Lames du Cardinal, T1 : Les Lames du Cardinal"
        let first = /(?i)(.+?)[\s,:;(\[\-–—]+(?:tome|t|book|bk|volume|vol|livre|band|no|n°|#)\.?\s*#?(\d{1,3}(?:[.,]\d{1,2})?)[)\]]?\s*[:\-–—]\s+(.+)/
        // "The Way of Kings (The Stormlight Archive, Book 1)", "Still Life (Gamache #1)"
        let last = /(?i)(.+?)\s*[(\[](.+?)[\s,:;\-–—]+(?:tome|t|book|bk|volume|vol|livre|band|no|n°|#)?\.?\s*#?(\d{1,3}(?:[.,]\d{1,2})?)[)\]]/
        // "L'Assassin royal, tome 3"
        let only = /(?i)(.+?)[\s,:;(\[\-–—]+(?:tome|livre|book|volume|vol)\.?\s*(\d{1,3}(?:[.,]\d{1,2})?)[)\]]?/
        // "The Expanse 01 - Leviathan Wakes"
        let file = /\[?(.+?)\s+(\d{2}(?:\.\d{1,2})?)\]?\s+[\-–—]\s+(.+)/
        // "01 - Leviathan Wakes"
        let numbered = /(\d{1,3})\s*[.\-–—]\s+(.+)/

        if let match = text.wholeMatch(of: numbered) {
            title = String(match.2)
        } else if let match = text.wholeMatch(of: first) {
            (series, title, number) = (String(match.1), String(match.3), Self.plain(match.2))
        } else if let match = text.wholeMatch(of: last) {
            (title, series, number) = (String(match.1), String(match.2), Self.plain(match.3))
        } else if let match = text.wholeMatch(of: only) {
            (series, number) = (String(match.1), Self.plain(match.2))
        } else if let match = text.wholeMatch(of: file) {
            (series, title, number) = (String(match.1), String(match.3), Self.plain(match.2))
        }
        series = series.trimmingCharacters(in: CharacterSet(charactersIn: " ,:;-–—([])"))
    }

    /// "The Expanse 01 – Leviathan Wakes", so that a Kobo sorted by title shows a series in order.
    /// `nil` if the book has no series and number.
    public static func forKobo(_ metadata: BookMetadata) -> String? {
        guard !metadata.series.isEmpty, !metadata.seriesNumber.isEmpty else { return nil }
        let parts = metadata.seriesNumber.split(separator: ".", maxSplits: 1).map(String.init)
        guard let whole = Int(parts[0]) else { return nil }
        let number = (whole < 10 ? "0\(whole)" : "\(whole)") + (parts.count > 1 ? ".\(parts[1])" : "")
        let start = "\(metadata.series) \(number) – "
        return metadata.title.hasPrefix(start) ? nil : start + metadata.title
    }

    /// The title without the start that `forKobo` adds.
    static func withoutKoboStart(_ metadata: BookMetadata) -> String {
        guard !metadata.series.isEmpty, metadata.title.hasPrefix(metadata.series + " ") else { return metadata.title }
        let rest = metadata.title.dropFirst(metadata.series.count + 1)
        guard let match = rest.prefixMatch(of: /\d{2,}(\.\d+)? –\s/), match.0.count < rest.count else { return metadata.title }
        return String(rest[match.range.upperBound...])
    }

    static func plain(_ number: Substring) -> String {
        let text = String(number).replacing(",", with: ".")
        guard let value = Double(text) else { return text }
        return value == value.rounded() ? String(Int(value)) : String(value)
    }
}

/// The orders the list can be in.
public enum BookOrder: Sendable {
    case title, author, series

    public func compare(_ a: BookMetadata, _ b: BookMetadata) -> ComparisonResult {
        let title = a.title.localizedStandardCompare(b.title)
        switch self {
        case .title: return title
        case .author:
            let names = (a.authorSort.isEmpty ? AuthorSort.sortName(for: a.authors) : a.authorSort)
                .localizedStandardCompare(b.authorSort.isEmpty ? AuthorSort.sortName(for: b.authors) : b.authorSort)
            return names == .orderedSame ? Self.series.compare(a, b) : names
        case .series:
            // Books without a series come after the ones that have one.
            if a.series.isEmpty != b.series.isEmpty { return a.series.isEmpty ? .orderedDescending : .orderedAscending }
            let names = a.series.localizedStandardCompare(b.series)
            if names != .orderedSame { return names }
            let (x, y) = (Double(a.seriesNumber) ?? .infinity, Double(b.seriesNumber) ?? .infinity)
            return x == y ? title : x < y ? .orderedAscending : .orderedDescending
        }
    }
}
