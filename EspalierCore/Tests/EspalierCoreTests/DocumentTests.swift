@testable import EspalierCore
import Foundation
import Testing

/// What people read on the project's page must be what the app says and does.
struct DocumentTests {
    private static let repository = URL(filePath: #filePath).appending(path: "../../../..").standardizedFileURL
    private static let pages = ["README.md", "CONTRIBUTING.md", "SECURITY.md", "CHANGELOG.md"]
    private static let forms = ["bug.yml", "suggestion.yml", "config.yml"].map { ".github/ISSUE_TEMPLATE/\($0)" }

    private func text(_ name: String) throws -> String {
        try String(contentsOf: Self.repository.appending(path: name), encoding: .utf8)
    }

    /// The files are written with straight quotes, the app with curly ones.
    private func straight(_ text: String) -> String {
        text.replacing("’", with: "'").replacing(/[“”]/, with: "\"")
    }

    /// A part of the README, from its heading to the next one.
    private func part(_ title: String) throws -> [String] {
        let lines = try text("README.md").components(separatedBy: "\n")
        let start = try #require(lines.firstIndex { $0.wholeMatch(of: /#+ (.+)/)?.1 == title[...] })
        return Array(lines[(start + 1)...].prefix { !$0.hasPrefix("#") })
    }

    @Test func theReadmeHasTheStepsOfHelp() throws {
        let home = URL(filePath: "/Homes/someone", directoryHint: .isDirectory)
        let guide = Guide(backups: BackupFolders(support: home.appending(path: "Library/Application Support"), home: home).path)
        for section in guide.sections where !section.steps.isEmpty {
            let lines = try part(section.title)
            let steps = lines.filter { $0.contains(#/^\d+\. /#) }
            #expect(steps == section.steps.enumerated().map { "\($0.offset + 1). \(straight($0.element))" })
            for text in [section.before, section.after].compactMap(\.self) { #expect(lines.contains(straight(text))) }
        }
    }

    @Test func theReadmeListsTheTestedVersions() throws {
        let rows = try part("Tested Kobo software").filter { $0.hasPrefix("| Kobo ") }.dropFirst()
        let listed = rows.map { $0.split(separator: "|")[1].trimmingCharacters(in: .whitespaces) }
        #expect(!listed.isEmpty && Set(listed) == Set(UntestedKobo.tested.compactMap(\.software)))
    }

    @Test func theReadmeNamesWhatIsInTheApp() throws {
        let lines = try part("Licenses"), package = try text("EspalierCore/Package.swift")
        let zip = try #require(package.firstMatch(of: /ZIPFoundation[^\n]*exact: "([0-9.]+)"/)?.1)
        #expect(lines.contains { $0.hasPrefix("| [kepubify]") && $0.contains("| \(Kepubify.version),") })
        #expect(lines.contains { $0.hasPrefix("| [ZIPFoundation]") && $0.contains("| \(zip) |") })
        #expect(License.others.count + 1 == 4 && lines.contains { $0.contains("All four license texts") })
    }

    @Test func theReadmeNamesWhatStaysOnTheMac() throws {
        let text = try part("Privacy").joined(separator: "\n")
        let home = URL(filePath: "/Homes/someone", directoryHint: .isDirectory)
        #expect(text.contains("`\(BackupFolders(support: home.appending(path: "Library/Application Support"), home: home).path)`"))
        #expect(text.contains("`~/Library/Preferences/\(AppInfo.identifier).plist`"))
    }

    /// Links to a file or a heading lead somewhere, and links to this project go to its own page.
    @Test func everyLinkLeadsSomewhere() throws {
        let headings = try text("README.md").matches(of: /(?m)^#+ (.+)$/).map { heading in
            heading.1.lowercased().filter { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" }.replacing(" ", with: "-")
        }
        let files = FileManager.default
        var count = 0
        for name in Self.pages + Self.forms {
            for match in try text(name).matches(of: /\]\(([^)]+)\)|url: "([^"]+)"/) {
                let link = String(match.1 ?? match.2!), place = Comment(rawValue: "\(name): \(link)")
                count += 1
                var target = link
                if link.hasPrefix("https://github.com/gdubeaux") {
                    let page = AppInfo.page
                    #expect(link == page || link.hasPrefix(page + "/") || link.hasPrefix(page + "#"), place)
                    target = String(link.dropFirst(page.count))
                    if let form = target.firstMatch(of: /\?template=(.+)/)?.1 { target = ".github/ISSUE_TEMPLATE/\(form)" }
                    if target.hasPrefix("/blob/main/") { target.removeFirst("/blob/main/".count) }
                    // GitHub's own pages.
                    if ["/releases", "/releases/latest", "/security/advisories/new"].contains(target) { continue }
                } else if link.hasPrefix("https://") {
                    continue
                }
                if target.hasPrefix("#") {
                    #expect(headings.contains(String(target.dropFirst())), place)
                } else {
                    #expect(files.fileExists(atPath: Self.repository.appending(path: target).path), place)
                }
            }
        }
        #expect(count > 20)
    }
}
