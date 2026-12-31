@testable import EspalierCore
import Foundation
import Testing

struct GuideTests {
    private let steps = [
        "Connect the Kobo. In Espalier Books, choose **Books › Show Kobo Backups in Finder**. Or in Finder, choose **Go › Go to Folder** and enter `~/Library/Application Support/io.demandinggeek.kobo-backups`.",
        "Quit Espalier Books. The backups are in folders named by date and time. Open the one from just before the change. If its name has “Kobo” and four characters after it, check that this Kobo’s serial number ends in them.",
        "Open the Kobo in another Finder window. Press ⇧⌘. (Shift, Command and period) to show hidden files, then open the `.kobo` folder.",
        "Copy `KoboReader.sqlite`, and any file whose name starts with `KoboReader.sqlite-`, from the Kobo to a new folder on your Mac. If something goes wrong, you can put them back.",
        "On the Kobo, delete the files whose names start with `KoboReader.sqlite-`. There may be none.",
        "Copy `KoboReader.sqlite` from the backup into the `.kobo` folder, and choose **Replace**.",
        "Eject the Kobo, then unplug it.",
    ]

    @Test func showsTheFolderThatThisAppUses() {
        let home = URL(filePath: "/Homes/someone", directoryHint: .isDirectory), support = home.appending(path: "Library/Application Support")
        func guide(_ support: URL) -> Guide { Guide(backups: BackupFolders(support: support, home: home).path) }
        #expect(guide(support).sections.first { $0.id == .goingBack }?.steps == steps)
        let debug = guide(support.appending(path: "io.demandinggeek.kobo-debug")).sections[1].steps
        #expect(debug[0] == steps[0].replacing("kobo-backups", with: "kobo-debug/io.demandinggeek.kobo-backups") && debug.dropFirst() == steps.dropFirst())
    }

    /// Going back to a backup means quitting the app, and its Help with it. Then only the note is left.
    @Test func theNoteHasEveryStep() throws {
        let scratch = try Scratch()
        let folders = BackupFolders(support: scratch.file("Library/Application Support"), home: scratch.url)
        let backup = try KoboBackup(of: "KOBOeReader", serialEnding: "0000", in: folders)
        backup.writeNote(volume: scratch.url, libraryVersion: "174", backups: folders.path)
        let note = try String(contentsOf: backup.folder.appending(path: KoboBackup.noteName), encoding: .utf8)
        let lines = steps.enumerated().map { "\($0 + 1). \($1.replacing("**", with: "").replacing("`", with: ""))" }
        #expect(note.contains("How to go back to it:\n\(lines.joined(separator: "\n"))\n"))
        #expect(!note.contains("**") && !note.contains("`"))
    }

    @Test func hasEveryPart() {
        let sections = Guide(backups: "~/Backups").sections
        #expect(sections.map(\.title) == ["Copy your first books", "How to go back to a backup", "What goes online"])
        #expect(sections.map(\.steps.count) == [4, 7, 0])
        #expect(Set(sections.map(\.id)).count == 3)
        // Every one of them can be read as Markdown, with nothing left over.
        for text in sections.flatMap({ [$0.before, $0.after].compactMap(\.self) + $0.steps }) {
            let shown = (try? AttributedString(markdown: text)).map { String($0.characters) }
            #expect(shown == Guide.plain(text))
        }
    }
}
