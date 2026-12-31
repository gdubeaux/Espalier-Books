import Foundation

public enum BookFormat: String, CaseIterable, Sendable {
    case epub
    case kepub

    public var fileExtension: String { self == .epub ? ".epub" : ".kepub.epub" }
}

public enum FileNaming {
    /// Linux on the Kobo and APFS both allow 255 bytes. This leaves room for a number such as " (12)".
    static let maxBytes = 200

    /// "Author - Title.epub", safe on FAT32.
    public static func name(for metadata: BookMetadata, format: BookFormat) -> String {
        let authors = BookMetadata.names(in: metadata.authors)
        let author = switch authors.count {
        case 0: ""
        case 1, 2: authors.joined(separator: " & ")
        default: "\(authors[0]) et al"
        }
        let title = clean(metadata.title).isEmpty ? "Untitled" : clean(metadata.title)
        // A very long author list must not push the title out of the name.
        let start = author.isEmpty ? "" : shorten(clean(author), to: 80)
        let stem = start.isEmpty ? title : "\(start) - \(title)"
        return safeStem(shorten(stem, to: maxBytes - format.fileExtension.utf8.count)) + format.fileExtension
    }

    /// The first of "name", "name (2)", "name (3)" that isn't taken. FAT32 and APFS ignore case, so this does too.
    public static func unique(_ name: String, isTaken: (String) -> Bool) -> String {
        guard isTaken(name) else { return name }
        let suffix = BookFormat.allCases.reversed().map(\.fileExtension).first { name.hasSuffix($0) } ?? ""
        let stem = name.dropLast(suffix.count)
        return (2...).lazy.map { "\(stem) (\($0))\(suffix)" }.first { !isTaken($0) }!
    }

    /// What stands for the title of a book that has none: its file's name, without the extension. Only to show, never in a file's name.
    public static func title(from name: String) -> String {
        for format in BookFormat.allCases.reversed() where name.count > format.fileExtension.count && name.lowercased().hasSuffix(format.fileExtension) {
            return String(name.dropLast(format.fileExtension.count))
        }
        return name
    }

    /// The form to compare names in, since FAT32 and APFS ignore case.
    public static func key(_ name: String) -> String {
        name.precomposedStringWithCanonicalMapping.lowercased()
    }

    private static func clean(_ text: String) -> String {
        var result = ""
        let text = text.precomposedStringWithCanonicalMapping.replacing(": ", with: " - ")
        for scalar in text.unicodeScalars {
            switch scalar {
            case "/", "\\", "|", ":": result += "-"
            case "\"": result += "'"
            case "?", "*", "<", ">": continue
            default:
                switch scalar.properties.generalCategory {
                case .control, .lineSeparator, .paragraphSeparator: result += " "
                // Invisible marks go, except the joiner that emoji and some scripts need.
                case .format where scalar.value != 0x200D && scalar.value != 0x200C: continue
                case .unassigned, .privateUse, .surrogate: continue
                default: result.unicodeScalars.append(scalar)
                }
            }
        }
        let words = result.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return words.trimmingCharacters(in: CharacterSet(charactersIn: ". "))
    }

    private static func shorten(_ text: String, to limit: Int) -> String {
        guard text.utf8.count > limit else { return text }
        var result = ""
        var size = 0
        for character in text {
            size += character.utf8.count
            guard size <= limit else { break }
            result.append(character)
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: " .-"))
    }

    private static func safeStem(_ stem: String) -> String {
        let reserved = /(?i)(con|prn|aux|nul|com[1-9]|lpt[1-9])(\..*)?/
        return stem.wholeMatch(of: reserved) == nil ? stem : "_\(stem)"
    }
}
