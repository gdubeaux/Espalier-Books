import Foundation

/// What the app says about itself to others. The name and the version come from the app, so they are never written down twice.
public struct AppInfo: Sendable {
    /// The app's public page. This is the only place with its address: About, Wikidata, the tests and Tools/check-release take it from
    /// here.
    public static let page = "https://github.com/gdubeaux/Espalier-Books"

    /// The app's identifier, as in `project.yml`.
    static let identifier = "io.demandinggeek.espalier-books"

    public static let copyright = "Copyright © 2026 Guillaume Dubeaux"

    public let name: String
    let version: String
    let build: String

    init(name: String, version: String, build: String = "0") {
        self.name = name
        self.version = version
        self.build = build
    }

    public init(_ bundle: Bundle) {
        func value(_ key: String) -> String? { bundle.object(forInfoDictionaryKey: key) as? String }
        self.init(name: value("CFBundleName") ?? ProcessInfo.processInfo.processName, version: value("CFBundleShortVersionString") ?? "0",
                  build: value("CFBundleVersion") ?? "0")
    }

    /// For About.
    public var versionText: String { "Version \(version) (\(build))" }

    /// Wikidata asks every app to say what it is and where to find out more.
    var userAgent: String { "\(name.replacing(" ", with: "-"))/\(version) (\(Self.page))" }
}
