import CryptoKit
@testable import EspalierCore
import Foundation
import Testing

/// Kobo software or a library that Espalier wasn't tested with.
extension KoboLibraryTests {
    /// The question for the fake Kobo, whose library says 100.
    func untested(_ software: String?, library: String? = "100", tested: Set<KoboVersions> = [], fixesNames: Bool = false) -> UntestedKobo {
        UntestedKobo(KoboVersions(software: software, library: library), tested: tested, fixesNames: fixesNames)!
    }

    /// `nil` removes the file that says which software a Kobo has.
    private func setVersion(_ text: String?) throws {
        let file = fake.volume.appending(path: ".kobo/version")
        if let text { try Data(text.utf8).write(to: file) } else { try FileManager.default.removeItem(at: file) }
    }

    /// Changes what the library says about its version.
    private func setLibrary(_ sql: String) throws {
        let db = try Database(database, on: .kobo)
        defer { db.close() }
        _ = try db.rows("PRAGMA locking_mode = EXCLUSIVE")
        _ = try db.rows(sql)
    }

    /// Every block of the fake Kobo, which is connected again afterwards.
    private func blocks() throws -> SHA256.Digest {
        try fake.unplug()
        defer { try? fake.attach() }
        return SHA256.hash(data: try Data(contentsOf: fake.image))
    }

    @Test func changesNothingWithoutAYesForThisVersion() throws {
        try makeBooks()
        let versions: [(file: String?, version: String?)] = [
            ("N1,4.9.77,4.38.23171,4.9.77", "4.38.23171"), ("N1,4.9.77,4.38.23170,4.9.77", "4.38.23170"), ("N1,4.9.77,6.0.274403,4.9.77", "6.0.274403"),
            ("N1,4.9.77,new,4.9.77", nil), ("N1,4.9.77,4.38.23171 beta,4.9.77", nil), ("4.38.23171", nil), ("", nil), (nil, nil),
        ]
        for (file, version) in versions {
            try setVersion(file)
            let before = try fake.everything(), place = Comment(rawValue: file ?? "no file")
            #expect(before.count == 6 - (file == nil ? 1 : 0), "two folders, two books, the library and the version")
            var library = try library { if $0 != .looking { Issue.record("reached \($0), \(place)") } }
            library.tested = [KoboVersions(software: "4.38.23172", library: "100")]
            let question = untested(version, fixesNames: true)
            #expect(throws: question, place) { try library.addSeries() }
            // A yes from before the Kobo, or its software, was another one.
            for other in ["4.38.23172", version == nil ? "4.38.23171" : nil] {
                #expect(throws: question, place) { try library.addSeries(accepting: untested(other, fixesNames: true)) }
            }
            try expectSame(fake.everything(), before, place)
            #expect(!FileManager.default.fileExists(atPath: backups.path), place)
        }
    }

    /// The software is one that was tested, but the library isn't. One of the books was renamed, which would change first.
    @Test func changesNothingWithoutAYesForThisLibrary() throws {
        let tested: Set = [KoboVersions(software: "4.38.23171", library: "174")]
        let libraries: [(sql: String, version: String?)] = [
            ("UPDATE DbVersion SET version = '175'", "175"), ("UPDATE DbVersion SET version = '173'", "173"),
            ("UPDATE DbVersion SET version = '174 beta'", nil), ("UPDATE DbVersion SET version = NULL", nil),
            ("DELETE FROM DbVersion", nil), ("DROP TABLE DbVersion", nil),
        ]
        try makeBooks()
        for (sql, version) in libraries {
            try makeDatabase(["('\(id)A.kepub.epub', '6', 'A', 0, NULL, NULL, 0.0, NULL)"])
            try setLibrary(sql)
            let before = try fake.everything(), place = Comment(rawValue: sql)
            var library = try library { if $0 != .looking { Issue.record("reached \($0), \(place)") } }
            library.tested = tested
            let question = untested("4.38.23171", library: version, tested: tested, fixesNames: true)
            #expect(throws: question, place) { try library.addSeries() }
            #expect(throws: question, place) {
                try library.addSeries(accepting: untested("4.38.23171", library: "176", tested: tested, fixesNames: true))
            }
            try expectSame(fake.everything(), before, place)
            #expect(!FileManager.default.fileExists(atPath: backups.path), place)
        }

        // With a yes, it goes on.
        var library = try library()
        library.tested = tested
        let outcome = try library.addSeries(accepting: untested("4.38.23171", library: nil, tested: tested, fixesNames: true))
        #expect(outcome.updated == 1 && outcome.restored == 1)
    }

    /// The same as after Cancel in the app, which does nothing more.
    @Test func leavesEveryBlockAsItWas() throws {
        try makeBooks()
        // macOS finishes its own writing when a drive is disconnected and connected for the first time.
        _ = try blocks()
        let before = try blocks()
        var library = try library()
        library.tested = []
        #expect(throws: untested("4.38.23171", fixesNames: true)) { try library.addSeries() }
        try expectSame(blocks(), before)

        let outcome = try library.addSeries(accepting: untested("4.38.23171", fixesNames: true))
        #expect(outcome.updated == 1 && outcome.restored == 1)
        let isSame = try blocks() == before
        #expect(!isSame)
    }

    @Test func goesOnWithoutAQuestionIfTested() throws {
        try makeBooks()
        try setVersion("N1,4.9.77,4.38.23697,4.9.77")
        try setLibrary("UPDATE DbVersion SET version = '174'")
        // The list as it is in the app.
        let library = KoboLibrary(kobo: try fake.kobo, backups: folders, work: work, scan: { [fake] in fake.findings })
        // The Kobo updated its software since Espalier first saw it.
        try setVersion("N1,4.9.77,4.38.23698,4.9.77")
        #expect(throws: untested("4.38.23698", library: "174", fixesNames: true)) { try library.addSeries() }
        try setVersion("N1,4.9.77,4.38.23697,4.9.77")
        #expect(try library.addSeries().updated == 1)
    }

    @Test func knowsOnePair() {
        #expect(UntestedKobo.tested == [KoboVersions(software: "4.38.23697", library: "174")])
        #expect(UntestedKobo(KoboVersions(software: "4.38.23697", library: "174"), tested: UntestedKobo.tested, fixesNames: true) == nil)
    }

    @Test func asksInItsOwnWords() {
        let tested: Set = [KoboVersions(software: "4.38.23697", library: "174")]
        func title(_ software: String?, _ library: String?) -> String { untested(software, library: library, tested: tested).question.title }
        #expect(title("4.38.23171", "174") == "Espalier Books hasn’t been tested with Kobo software 4.38.23171.")
        #expect(title(nil, "174") == "Espalier Books can’t read this Kobo’s software version.")
        #expect(title("4.38.23697", "175") == "Espalier Books hasn’t been tested with Kobo library version 175.")
        #expect(title("4.38.23697", nil) == "Espalier Books can’t read this Kobo’s library version.")
        // If neither is known, only the software is named.
        #expect(title("4.38.23171", "175") == title("4.38.23171", "174") && title("4.38.23171", nil) == title("4.38.23171", "174"))
        #expect(title(nil, "175") == title(nil, "174") && title(nil, nil) == title(nil, "174"))

        for (software, library) in [("4.38.23171", "174"), (nil, "174"), ("4.38.23697", "175"), ("4.38.23697", nil)] as [(String?, String?)] {
            let add = untested(software, library: library, tested: tested).question
            let fix = untested(software, library: library, tested: tested, fixesNames: true).question
            #expect(add.detail == "Adding series changes the Kobo’s library, and the change may not work or may damage it. Espalier Books makes a backup on this Mac first. You can still copy books without adding series.")
            #expect(add.confirm == "Add Series Anyway")
            #expect(fix.detail == "Fix gives books their names back and adds series to the Kobo’s library. The change may not work or may damage the library. Espalier Books makes a backup on this Mac first.")
            #expect(fix.confirm == "Fix Anyway" && fix.title == add.title)
        }
    }

    /// Adding series from the menu does the same as Fix if books were renamed, so it asks with the same words.
    @Test func asksAboutNamesOnlyIfTheyWouldChange() throws {
        try makeBooks()
        var library = try library()
        library.tested = []
        let fix = #expect(throws: UntestedKobo.self) { try library.addSeries() }
        #expect(fix?.question.confirm == "Fix Anyway")
        try Data("not a book".utf8).write(to: fake.folder.appending(path: "FSCK0000.000"))
        let add = #expect(throws: UntestedKobo.self) { try library.addSeries() }
        #expect(add?.question.confirm == "Add Series Anyway")
    }
}
