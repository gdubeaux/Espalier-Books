import Foundation

/// The license texts that the app shows in About: its own, and those of everything it contains.
public struct License: Identifiable, Sendable {
    /// What it's for.
    public let name: String
    /// One line on what that is, and how it's used.
    public let note: String?
    /// The name of the file in the app.
    let file: String
    /// The file in the repository that it's a copy of.
    let source: String

    public var id: String { file }

    public static let own = License(name: "Espalier Books", note: nil, file: "Espalier Books LICENSE.txt", source: "LICENSE")

    public static let others = [
        License(name: "kepubify", note: "Converts books to KEPUB. In the download, it’s signed again for this app and otherwise unchanged.",
                file: "kepubify LICENSE.txt", source: "Vendor/kepubify/LICENSE"),
        License(name: "Go and the modules in kepubify", note: nil,
                file: "kepubify THIRD-PARTY-LICENSES.txt", source: "Vendor/kepubify/THIRD-PARTY-LICENSES.txt"),
        License(name: "ZIPFoundation", note: nil, file: "ZIPFoundation LICENSE.txt", source: "Vendor/ZIPFoundation/LICENSE"),
    ]

    /// The whole text, from the app.
    public func text(in bundle: Bundle) -> String? {
        bundle.url(forResource: file, withExtension: nil).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }
}
