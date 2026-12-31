/// The app's Help. The steps for going back to a backup are also in the note inside each backup, because the app has to be
/// quit before the second one.
///
/// Names of buttons and menu items are in bold, and paths in code style, both written as Markdown.
public struct Guide: Sendable {
    public struct Section: Identifiable, Sendable {
        public enum ID: Sendable { case copying, goingBack, online }

        public let id: ID
        public let title: String
        public var before: String?
        public var steps: [String] = []
        public var after: String?
    }

    public let sections: [Section]

    /// `backups` is the path from `BackupFolders`, so Help always shows the folder that this app uses.
    public init(backups: String) {
        sections = [
            Section(id: .copying, title: "Copy your first books", steps: [
                "Drop your EPUBs on the window, or press ⌘O.",
                "Select a book to edit its details. Select several to edit them together.",
                "Choose **Copy to Kobo**. With nothing selected, Espalier Books copies every book in the list.",
                "Eject the Kobo with ⌘E, wait for “It’s safe to unplug it”, then unplug it. The Kobo adds the books to its library.",
            ], after: """
                **To fill the Kobo’s Series tab,** connect the Kobo again after step 4 and choose **Books › Add Series to Kobo \
                Library**. It takes a second connection because the Kobo has to add the books first.
                """),
            Section(id: .goingBack, title: "How to go back to a backup", before: """
                Going back also undoes everything the Kobo has saved since that backup, such as reading progress, highlights and \
                collections. Use a backup only on the Kobo it came from, and only if that Kobo’s software version is still the same.
                """, steps: Self.goingBack(backups: backups)),
            Section(id: .online, title: "What goes online", before: """
                Espalier Books has no account, no ads and no analytics. It goes online only when you choose **Look Up**. The search \
                starts as soon as the Look Up window opens, for the selected books, or for the whole list if none is selected. For \
                each book it sends Wikidata the title or part of it, the book’s language and, if the title isn’t enough, the first \
                author’s last name. Like any website, Wikidata also sees your IP address. Espalier Books tells it the app’s \
                name, version and web page. It never sends the book itself, its file name, or anything from your Kobo.
                """),
        ]
    }

    static func goingBack(backups: String) -> [String] {
        [
            """
            Connect the Kobo. In Espalier Books, choose **Books › Show Kobo Backups in Finder**. Or in Finder, choose **Go › Go to \
            Folder** and enter `\(backups)`.
            """,
            """
            Quit Espalier Books. The backups are in folders named by date and time. Open the one from just before the change. \
            If its name has “Kobo” and four characters after it, check that this Kobo’s serial number ends in them.
            """,
            """
            Open the Kobo in another Finder window. Press ⇧⌘. (Shift, Command and period) to show hidden files, then open the \
            `.kobo` folder.
            """,
            """
            Copy `KoboReader.sqlite`, and any file whose name starts with `KoboReader.sqlite-`, from the Kobo to a new folder on \
            your Mac. If something goes wrong, you can put them back.
            """,
            "On the Kobo, delete the files whose names start with `KoboReader.sqlite-`. There may be none.",
            "Copy `KoboReader.sqlite` from the backup into the `.kobo` folder, and choose **Replace**.",
            "Eject the Kobo, then unplug it.",
        ]
    }

    /// For a plain text file.
    static func plain(_ text: String) -> String { text.replacing("**", with: "").replacing("`", with: "") }
}
