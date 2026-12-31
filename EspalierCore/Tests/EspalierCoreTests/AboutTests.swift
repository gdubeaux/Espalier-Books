@testable import EspalierCore
import Foundation
import Testing

struct AboutTests {
    private let repository = URL(filePath: #filePath).appending(path: "../../../..").standardizedFileURL

    private func read(_ path: String) throws -> String { try String(contentsOf: repository.appending(path: path), encoding: .utf8) }

    /// Every text is in the repository, and the build puts it in the app under the name that About looks for.
    @Test func hasEveryLicense() throws {
        let all = [License.own] + License.others, project = try read("project.yml")
        #expect(Set(all.map(\.file)).count == 4)
        for license in all {
            #expect(try read(license.source).contains("Copyright"), "\(license.source)")
            #expect(project.contains("- $(SRCROOT)/\(license.source)\n"), "\(license.source)")
            #expect(project.contains("- $(TARGET_BUILD_DIR)/$(UNLOCALIZED_RESOURCES_FOLDER_PATH)/\(license.file)\n"), "\(license.file)")
        }
        // Nothing the app contains is left out.
        let vendor = try FileManager.default.subpathsOfDirectory(atPath: repository.appending(path: "Vendor").path)
        let texts = vendor.filter { $0.contains("LICENSE") }.map { "Vendor/\($0)" }
        #expect(Set(texts) == Set(License.others.map(\.source)))
    }

    @Test func readsTheTextInTheApp() throws {
        let scratch = try Scratch()
        try Data("The text".utf8).write(to: scratch.file(License.own.file))
        let bundle = try #require(Bundle(url: scratch.url))
        #expect(License.own.text(in: bundle) == "The text")
        #expect(License.others[0].text(in: bundle) == nil)
    }

    @Test func saysWhoMadeItAndWhichOneItIs() throws {
        #expect(AppInfo(name: "A", version: "1.0", build: "10").versionText == "Version 1.0 (10)")
        // The license writes the sign in letters.
        #expect(try read("LICENSE").contains(AppInfo.copyright.replacing("©", with: "(c)")))
        #expect(URL(string: AppInfo.page)?.scheme == "https")
    }
}
