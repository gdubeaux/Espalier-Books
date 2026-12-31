import CryptoKit
import Foundation

/// What makes a book the same book, whatever you edit: the identifier inside it and the names of its pages.
///
/// A Kobo knows a book by its file name, and keeps your place and highlights with that. So the name starts with a code made
/// from this, and the same book gets the same code each time, on any Mac. Don't change how it's made.
public struct BookIdentity: Hashable, Sendable {
    /// Empty if the book has none.
    let identifier: String
    let pages: [String]

    /// Without 0, 1, I and O, which are easy to mix up.
    private static let characters = Array("23456789ABCDEFGHJKLMNPQRSTUVWXYZ")

    /// Choice 0 is the book's own code. The others are for when a different book already uses it, because some books share an
    /// identifier that should be unique.
    func code(_ choice: Int) -> String {
        let source = choice == 0 && !identifier.isEmpty ? identifier : "\(identifier)\n\(choice)\n\(pages.joined(separator: "\n"))"
        return String(SHA256.hash(data: Data(source.utf8)).prefix(6).map { Self.characters[Int($0) % Self.characters.count] })
    }
}

/// Where a book goes in the Espalier folder on the Kobo.
public struct BookPlace: Equatable, Sendable {
    public let name: String
    /// The file this book already has there. It has another name only if it's from before Espalier used codes.
    public let existing: String?
}

extension KoboSender {
    /// `plain` is the name without a code. A book that is already on the Kobo keeps its file, even if `plain` changed since.
    ///
    /// The code also prevents clashes between the hidden short names that FAT32 gives every file: the first few characters and a
    /// number. macOS 27 numbers them without looking at the ones in use, and the Kobo then hides one of the two books. The number
    /// takes up to four digits, which leaves three characters, so a new code never starts with the same three as another name.
    public func place(for book: BookIdentity, named plain: String) -> BookPlace { place(for: book, named: plain, listed: []) }

    /// `listed` is for a book that the disk check renamed: the names in the Kobo's library, which may still have its old one.
    func place(for book: BookIdentity, named plain: String, listed: [String]) -> BookPlace {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: kobo.booksFolder.path)) ?? []
        let codes = (0..<10).map(book.code)
        for code in codes {
            if let name = names.first(where: { $0.hasPrefix(code + " ") && holds(book, $0) }) { return BookPlace(name: name, existing: name) }
        }
        // Names from the Kobo's disk check have no number, so they can't clash.
        let starts = Set(names.filter { !KoboLibrary.isRenamed($0) }.map(Self.start))
        // The first code comes last here, because a different book can have it too.
        for code in codes.dropFirst() + codes.prefix(1) where !starts.contains(Self.start(of: code)) {
            let old = listed.filter { $0.hasPrefix(code + " ") }
            if old.count == 1 { return BookPlace(name: old[0], existing: nil) }
        }
        let code = codes.first { !starts.contains(Self.start(of: $0)) } ?? codes[0]
        return BookPlace(name: "\(code) \(plain)",
                         existing: names.first { FileNaming.key($0) == FileNaming.key(plain) && holds(book, $0) })
    }

    /// Whether this file on the Kobo is the same book. If it can't be read, you get to decide, so it counts as the same.
    private func holds(_ book: BookIdentity, _ name: String) -> Bool {
        guard let file = try? EPUB(url: kobo.booksFolder.appending(path: name)) else { return true }
        return file.identity == book
    }

    /// What a hidden short name keeps of a name at least: three characters, without spaces and periods, in capitals.
    private static func start(of name: String) -> String {
        String(name.folding(options: .diacriticInsensitive, locale: nil).uppercased().filter { $0 != " " && $0 != "." }.prefix(3))
    }
}
