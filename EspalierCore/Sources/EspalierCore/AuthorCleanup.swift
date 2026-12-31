import Foundation

/// Tidies author names: "SIMMONS, DAN" becomes "Dan Simmons". Anything ambiguous is left as it is.
public enum AuthorCleanup {
    /// The edits that tidy these books, `nil` for the ones that are fine.
    /// All books in `list` help to choose one spelling for each person.
    public static func edits(for books: [BookMetadata], among list: [BookMetadata]) -> [MetadataEdit?] {
        let spellings = spellings(in: (list + books).flatMap { names(in: $0.authors) })
        return books.map { book in
            guard !OnlineLookup.isUnknown(book.authors) else { return nil }
            var seen: Set<String> = []
            let tidy = names(in: book.authors).filter { seen.insert(key($0)).inserted }.map { spellings[key($0)] ?? $0 }
            let authors = tidy.joined(separator: " & ")
            guard !authors.isEmpty else { return nil }

            var edit = MetadataEdit()
            if authors != book.authors { edit.authors = authors }
            // A sort name that is only the author again, or made for the untidy name, is made anew.
            let sorts = BookMetadata.names(in: book.authorSort)
            let isCopy = !sorts.isEmpty && Set(sorts.map(key)).isSubset(of: Set(tidy.map(key)))
            if edit.authors != nil && !sorts.isEmpty || isCopy {
                let sort = tidy.map(AuthorSort.sortName).joined(separator: " & ")
                if sort != book.authorSort { edit.authorSort = sort }
            }
            return edit.isEmpty ? nil : edit
        }
    }

    // MARK: One field

    static func names(in text: String) -> [String] {
        XMLText.clean(text).split { $0 == "&" || $0 == ";" || $0.isNewline }
            .flatMap { splitWords(withoutLabel(XMLText.line(String($0)))) }
            .flatMap(splitCommas)
            .map(tidy).filter { !$0.isEmpty }
    }

    /// "Dan Simmons (Author)" and "Simmons, Dan, 1948-" lose the extra part. Other roles stay, since they mean something.
    private static func withoutLabel(_ name: String) -> String {
        name.replacing(/(?i)\s*[(\[](author|auteur|autor|aut)[)\]]\s*$/, with: "")
            .replacing(/\s*[,(]\s*\d{4}\s*[-–—]\s*(\d{4})?\s*\)?\s*$/, with: "")
    }

    /// "Terry Pratchett and Neil Gaiman" is two people, if both sides look like full names.
    private static func splitWords(_ text: String) -> [String] {
        let parts = text.split(separator: /(?i)\s+(?:and|et|und|y)\s+/).map(String.init)
        return parts.count > 1 && parts.allSatisfy { $0.contains(" ") || $0.contains(",") } ? parts : [text]
    }

    private static let suffixes: Set = ["jr", "jr.", "sr", "sr.", "ii", "iii", "iv", "phd", "ph.d.", "md", "m.d."]
    private static let particles: Set = ["le", "la", "de", "du", "des", "van", "von", "der", "den", "del", "della", "di", "da", "el", "al", "st.", "saint"]

    private static func splitCommas(_ text: String) -> [String] {
        let parts = text.split(separator: ",").map { XMLText.line(String($0)) }.filter { !$0.isEmpty }
        func words(_ part: String) -> [String] { part.split(separator: " ").map(String.init) }
        guard parts.count > 1, !text.contains("("), !text.contains("[") else { return [parts.count == 1 ? parts[0] : text] }

        if suffixes.contains(parts.last!.lowercased()) {
            // "Martin Luther King, Jr." is already in order. "King, Martin Luther, Jr." isn't.
            return parts.count == 3 ? ["\(parts[1]) \(parts[0]), \(parts[2])"] : [text]
        }
        if parts.count == 2 {
            let (last, first) = (words(parts[0]), words(parts[1]))
            let endsWithInitial = first.last!.wholeMatch(of: /\p{Lu}\.?/) != nil
            if last.count == 1 || first.count == 1 || endsWithInitial || particles.contains(last[0].lowercased()) {
                return ["\(parts[1]) \(parts[0])"]
            }
            return parts
        }
        // "Dan Simmons, Martha Wells, Robin Hobb"
        if parts.allSatisfy({ words($0).count > 1 }) { return parts }
        // "Simmons, Dan, Wells, Martha"
        if parts.count.isMultiple(of: 2), parts.allSatisfy({ words($0).count == 1 }) {
            return stride(from: 0, to: parts.count, by: 2).map { "\(parts[$0 + 1]) \(parts[$0])" }
        }
        return [text]
    }

    private static func tidy(_ name: String) -> String {
        var words = name.split(separator: " ").map(String.init)
        // One word in capitals, such as CLAMP, may well be the real name.
        if words.count > 1, name == name.uppercased(), name != name.lowercased(), words.contains(where: { $0.count { $0.isLetter } > 3 }) {
            words = words.map { suffixes.contains($0.lowercased()) ? $0 : $0.contains(".") ? $0 : capitalized($0) }
        }
        return words.map { word in
            // "J.K." and "J" become "J. K." and "J."
            if words.count > 1, word.wholeMatch(of: /(\p{Lu}\.)+\p{Lu}?\.?|\p{Lu}/) != nil {
                return word.filter(\.isLetter).map { "\($0)." }.joined(separator: " ")
            }
            return word
        }.joined(separator: " ")
    }

    private static func capitalized(_ word: String) -> String {
        guard word.count(where: \.isLetter) > 1 else { return word }
        var result = ""
        var startsPart = true
        for character in word.lowercased() {
            result += startsPart ? character.uppercased() : String(character)
            startsPart = !character.isLetter
        }
        if result.hasPrefix("Mc"), result.count > 3 { result = "Mc" + result.dropFirst(2).prefix(1).uppercased() + result.dropFirst(3) }
        return result
    }

    // MARK: One spelling

    /// The same for "J.K. Rowling", "J. K. Rowling" and "JK Rowling", and with or without accents.
    static func key(_ name: String) -> String { OnlineLookup.fold(name).replacing(" ", with: "") }

    /// The best spelling of each person: with its accents first, then the most common one.
    private static func spellings(in names: [String]) -> [String: String] {
        Dictionary(grouping: names, by: key).mapValues { same in
            let counts = Dictionary(grouping: same, by: { $0 }).mapValues(\.count)
            func rank(_ name: String) -> (Int, Int, Int, String) {
                (name.unicodeScalars.count { !$0.isASCII && $0 != "’" }, name == name.lowercased() ? 0 : 1, counts[name]!, name)
            }
            return counts.keys.max { rank($0) < rank($1) }!
        }
    }
}
