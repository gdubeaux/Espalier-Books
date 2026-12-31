import AppKit
import EspalierCore
import Observation
import UniformTypeIdentifiers

/// The state of the window and the actions in it. The real work happens in EspalierCore, off the main thread.
@Observable final class Library {
    /// Each one is new, so that asking for the same part again shows it again.
    struct HelpRequest: Equatable {
        let section: Guide.Section.ID
        private let id = UUID()

        init(_ section: Guide.Section.ID) { self.section = section }
    }

    struct Activity {
        var verb: String
        var current = 1
        var total: Int
        var canStop = true
        var text: String { Labels.progress(verb, current, of: total) }
    }

    private(set) var books: [Book] = []
    var selection: Set<Book.ID> = []
    var showsInspector = true
    /// The order of the list. The books move when you choose an order, not while you type.
    var order: [ListOrder] = [] { didSet { sort() } }
    /// The open lookup sheet.
    var lookup: Lookup?
    private(set) var connected = ConnectedKobos()
    /// The Kobo to write to. `nil` also if there is more than one.
    var kobo: Kobo? { connected.only }
    private(set) var ejecting: Kobo?
    /// Books were copied with a series, and the Kobo has been reconnected since.
    private(set) var offersSeries = false
    /// Books that the Kobo's disk check renamed, which Espalier can put right.
    private(set) var renamedCount = 0
    private(set) var activity: Activity?
    var notice: Notice?
    /// The part of Help that was asked for last.
    private(set) var helpRequest: HelpRequest?
    /// The book the list should scroll to.
    var revealed: Book.ID?

    /// After copying books with a series, until the series are in that Kobo's library.
    private static let remindersKey = "SeriesPendingKobos"
    /// A reminder that doesn't say which Kobo it's about. It counts for any.
    private static let oldReminderKey = "SeriesPending"
    static let seriesInTitleKey = "SeriesInKoboTitle"
    /// macOS shows this to anyone who asks what keeps the Mac awake.
    private static let awakeReason = "Writing to a Kobo"

    /// What was said last about ejecting a Kobo or connecting it again.
    @ObservationIgnored private var settledNotice: Notice?
    /// The last problem that only asks to eject the Kobo and connect it again.
    @ObservationIgnored private var requestNotice: Notice?
    /// The Kobo that `offersSeries` is about.
    @ObservationIgnored private var offeredTo: URL?
    @ObservationIgnored private var reminders = SeriesReminders(UserDefaults.standard.stringArray(forKey: Library.remindersKey) ?? [])
    /// What was said last about edits that Espalier made.
    @ObservationIgnored private var editNotice: Notice?
    @ObservationIgnored private var missing = MissingBooks()
    /// What's going on now, if anything.
    @ObservationIgnored private(set) var work: Task<WorkEnd, Never>?
    @ObservationIgnored private var scan: Task<Void, Never>?

    init() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didMountNotification, NSWorkspace.didUnmountNotification, NSWorkspace.didRenameVolumeNotification] {
            center.addObserver(self, selector: #selector(volumesChanged), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(volumesChanged),
                                               name: NSApplication.didBecomeActiveNotification, object: nil)
        refreshKobo()
    }

    var selectedBooks: [Book] { books.filter { selection.contains($0.id) } }

    /// The selected books, or all of them if nothing is selected.
    var targets: [Book] { (selection.isEmpty ? books : selectedBooks).filter { $0.epub != nil } }

    var canSave: Bool { activity == nil && !targets.isEmpty }
    var canLookUp: Bool { canSave && lookup == nil }
    var canCopy: Bool { canSave && kobo != nil && ejecting == nil }
    var canEject: Bool { kobo != nil && ejecting == nil && activity == nil }
    var canRemove: Bool { activity == nil && lookup == nil }

    // MARK: The list

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.epub]
        panel.allowsMultipleSelection = true
        panel.message = "Choose EPUB books. Your edits go into new copies."
        guard panel.runModal() == .OK else { return }
        add(panel.urls)
    }

    func add(_ urls: [URL]) {
        let known = Dictionary(books.map { ($0.original.standardizedFileURL, $0) }, uniquingKeysWith: { first, _ in first })
        var new: [Book] = []
        var shown: [Book] = []
        // Files are often numbered, so their names give the best first order.
        let urls = urls.map(\.standardizedFileURL).sorted {
            $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending
        }
        for url in urls where url.isFileURL {
            if let book = known[url] {
                shown.append(book)
            } else if !new.contains(where: { $0.original == url }) {
                new.append(Book(original: url))
            }
        }
        books += new
        shown += new
        // The new books are selected, ready to edit or copy together.
        selection = Set(shown.map(\.id))
        revealed = shown.first?.id
        Task {
            var failed: [Book] = []
            for book in new {
                do {
                    book.finishOpening(try await Workspace.open(book.original))
                } catch {
                    book.status = .failed(error.plainReason)
                    failed.append(book)
                }
            }
            sort()
            guard let first = failed.first, activity == nil else { return }
            revealed = first.id
            show(.problem(failed.count == 1 ? "“\(first.title)” couldn’t be opened. The reason is in the list."
                                            : "\(failed.count) files couldn’t be opened. The reasons are in the list."))
        }
    }

    /// Every way to remove books ends here. Asks first if that would lose edits.
    func remove(_ ids: Set<Book.ID>) {
        // Not behind an open sheet or panel.
        guard canRemove, NSApp.modalWindow == nil, NSApp.mainWindow?.attachedSheet == nil else { return }
        // The selection can change while the question is open, for example when Finder opens a book. Only these books go.
        let removed = books.filter { ids.contains($0.id) }
        if let question = Question.removing(removed.map { (title: $0.title, hasUnusedEdits: $0.hasUnusedEdits) }), !question.ask() { return }
        for book in removed { if let epub = book.epub { Workspace.remove(epub.url) } }
        let gone = Set(removed.map(\.id))
        books.removeAll { gone.contains($0.id) }
        selection.subtract(gone)
    }

    /// The menu item, or its shortcut ⌘⌫, which the menu also gets while you type.
    func removeFromMenu() {
        guard !TypingDelete.handle(NSApp.currentEvent, in: NSApp.keyWindow?.firstResponder) else { return }
        remove(selection)
    }

    private func sort() {
        // Swift's sort keeps equal books in place.
        guard !order.isEmpty else { return }
        books.sort(using: order)
    }

    /// Numbers these books 1, 2, 3 in the order of the list.
    func number(_ books: [Book]) {
        for (index, book) in books.enumerated() { book.set(\.seriesNumber, \.seriesNumber, to: "\(index + 1)") }
    }

    /// Tidies the author names of the selected books, or of all of them. The result is an ordinary edit.
    func cleanUpAuthors() {
        guard canSave else { return }
        let targets = targets
        let edits = AuthorCleanup.edits(for: targets.map(\.metadata), among: books.filter { $0.epub != nil }.map(\.metadata))
        var changes: Set<String> = []
        var count = 0
        for (book, edit) in zip(targets, edits) {
            guard let edit else { continue }
            let old = book.metadata.authors
            book.merge(edit)
            count += 1
            if let new = edit.authors { changes.insert("“\(old)” is now “\(new)”.") }
        }
        guard count > 0 else { return show(.info("The author names are already tidy.")) }
        let detail = changes.count == 1 ? changes.first! : "Check the Author column, then copy or save them."
        let cleaned = Notice.info("Cleaned up the authors of \(count == 1 ? "1 book" : "\(count) books"). \(detail)")
        editNotice = cleaned
        show(cleaned)
    }

    func startLookup() {
        guard canLookUp else { return }
        lookup = Lookup(targets)
    }

    func finishLookup(applying count: Int) {
        lookup = nil
        guard count > 0 else { return }
        if books.contains(where: { !$0.metadata.series.isEmpty }) { order = [ListOrder(.series)] }
        let added = Notice.addedDetails(to: count)
        editNotice = added
        show(added)
    }

    func discardEdits() { discardEdits(of: selectedBooks) }

    func discardEdits(of books: [Book]) {
        for book in books { book.edit = MetadataEdit() }
        // It says to check them, and to copy or save them.
        notice = .after(editNotice, showing: notice)
    }

    // MARK: Saving copies

    func saveCopies(as format: BookFormat) {
        let targets = targets
        guard canSave, let first = targets.first else { return }
        if targets.count == 1 {
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.epub]
            panel.nameFieldStringValue = FileNaming.name(for: first.metadata, format: format)
            panel.isExtensionHidden = false
            panel.title = "Save a Copy"
            guard panel.runModal() == .OK, let url = panel.url else { return }
            save(targets, as: format) { _ in url }
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = "Save Here"
            panel.message = "Choose a folder for \(targets.count) copies."
            guard panel.runModal() == .OK, let folder = panel.url else { return }
            save(targets, as: format) { book in
                let name = FileNaming.unique(FileNaming.name(for: book.metadata, format: format)) {
                    FileManager.default.fileExists(atPath: folder.appending(path: $0).path)
                }
                return folder.appending(path: name)
            }
        }
    }

    private func save(_ targets: [Book], as format: BookFormat, to destination: @escaping (Book) -> URL) {
        run("Saving", targets) { library, book in
            let edit = book.edit
            book.status = .converting
            let file = try await Workspace.prepare(book.epub!, edit: edit, format: format)
            defer { Workspace.remove(file) }
            try await Self.save(file, to: destination(book), protecting: library.books.map(\.original))
            book.status = .ready
            book.usedEdit = edit
            return true
        } finished: { count in
            count == 1 ? "Saved a copy." : "Saved \(count) copies."
        }
    }

    @concurrent private static func save(_ file: URL, to destination: URL, protecting originals: [URL]) async throws {
        try CopySaver.save(file, to: destination, protecting: originals)
    }

    // MARK: Copying to the Kobo

    func copyToKobo() {
        guard canCopy, let kobo else { return }
        // It stays with this Kobo until the last book, whatever `refreshKobo` finds in the meantime.
        let sender = KoboSender(kobo: kobo, scan: Kobo.scan)
        let targets = targets
        var answers = ReplaceAnswers()
        let putsSeriesInTitle = UserDefaults.standard.bool(forKey: Self.seriesInTitleKey)

        run("Copying", targets, staysAwake: true) { library, book in
            let edit = book.edit
            if let problem = book.problem { throw EspalierError.invalidEdit(problem) }
            book.status = .converting
            let place = await Self.place(of: book.epub!.identity, FileNaming.name(for: book.metadata, format: .kepub), with: sender)
            var step = answers.step(for: place)
            if step == .ask {
                let reply = Question.replacing(book.title, isOneOfSeveral: targets.count > 1).answer()
                step = answers.answer(replace: reply.goesOn, sameForOthers: reply.repeats)
            }
            guard step != .skip else {
                book.status = .ready
                return false
            }
            // Only the Kobo's copy gets the longer title, not the file name.
            var sentEdit = edit
            if putsSeriesInTitle, let title = SeriesTitle.forKobo(book.metadata) { sentEdit.title = title }
            let file = try await Workspace.prepare(book.epub!, edit: sentEdit, format: .kepub)
            defer { Workspace.remove(file) }
            book.status = .copying(0)
            try await Self.copy(file, to: place, replacing: step == .replace, with: sender) { fraction in
                Task { @MainActor in
                    if case .copying = book.status { book.status = .copying(fraction) }
                }
            }
            answers.didCopy(to: place)
            book.status = .copied
            if !book.metadata.series.isEmpty { library.remind(true, for: kobo) }
            book.usedEdit = edit
            return true
        } finished: { [self] count in
            Notice.copied(count, hasSeries: hasReminder(for: kobo))
        }
    }

    @concurrent private static func place(of book: BookIdentity, _ name: String, with sender: KoboSender) async -> BookPlace {
        sender.place(for: book, named: name)
    }

    @concurrent private static func copy(_ file: URL, to place: BookPlace, replacing: Bool, with sender: KoboSender,
                                         progress: @Sendable (Double) -> Void) async throws {
        let size = Double(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 1)
        try sender.send(file, to: place, replacing: replacing) { written in
            try Task.checkCancellation()
            progress(Double(written) / size)
        }
    }

    // MARK: Running and stopping

    /// Handles books one at a time. `step` returns whether the book counts as done.
    private func run(_ verb: String, _ targets: [Book], staysAwake: Bool = false, step: @escaping (Library, Book) async throws -> Bool,
                     finished: @escaping (Int) -> String) {
        notice = nil
        activity = Activity(verb: verb, total: targets.count)
        work = Task {
            let (done, failed) = staysAwake ? await stayingAwake(Self.awakeReason) { await each(targets, step: step) }
                                            : await each(targets, step: step)
            let stopped = Task.isCancelled
            activity = nil
            work = nil
            refreshKobo()
            if let notice = Notice.ended(done: done, failed: failed, stopped: stopped, summary: finished) {
                if staysAwake { settledNotice = notice }
                show(notice)
            }
            return .done
        }
    }

    private func each(_ targets: [Book], step: (Library, Book) async throws -> Bool) async -> (done: Int, failed: Int) {
        var done = 0
        var failed = 0
        for (index, book) in targets.enumerated() {
            activity?.current = index + 1
            announceProgress()
            do {
                try Task.checkCancellation()
                if try await step(self, book) { done += 1 }
            } catch {
                if Task.isCancelled {
                    book.status = .ready
                    break
                }
                book.status = .failed(error.plainReason)
                failed += 1
                // Without a Kobo, or with two, the other books would only fail in the same way.
                if let error = error as? EspalierError, [.koboDisconnected, .severalKobos].contains(error) { break }
            }
        }
        return (done, failed)
    }

    @discardableResult func stop() -> Task<WorkEnd, Never>? {
        work?.cancel()
        return work
    }

    private func show(_ notice: Notice) {
        self.notice = notice
        switch notice {
        case .info(let text), .problem(let text): AccessibilityNotification.Announcement(text).post()
        }
    }

    /// For VoiceOver, and less urgent than how it ends.
    private func announceProgress() {
        guard let activity else { return }
        var text = AttributedString(activity.text)
        text.accessibilitySpeechAnnouncementPriority = .low
        AccessibilityNotification.Announcement(text).post()
    }

    /// What the bar at the bottom says about the Kobo by itself, without a notice.
    var standingMessage: String? {
        if let drive = connected.blockedDrive { return Labels.blocked(drive) }
        if let request = connected.request { return request }
        guard kobo != nil else { return nil }
        return renamedCount > 0 ? Labels.renamed(renamedCount) : offersSeries ? Labels.seriesOffer : nil
    }

    // MARK: The Kobo

    @objc private func volumesChanged(_ notification: Notification) {
        if notification.name == NSWorkspace.didUnmountNotification,
           let volume = notification.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL {
            missing.left(volume)
            reminders.left(volume)
        }
        refreshKobo()
    }

    func refreshKobo() {
        scan?.cancel()
        scan = Task {
            let (found, renamed) = await Self.findKobos()
            guard !Task.isCancelled else { return }
            renamedCount = renamed
            let hasNew = found.hasNew(since: connected)
            connected = found
            if hasNew { notice = .afterConnecting(notice, settled: settledNotice, request: requestNotice, to: found) }
            // Also when a second Kobo went, and this is the one that's left.
            if hasNew || offeredTo != found.only?.volume {
                offeredTo = found.only?.volume
                offersSeries = found.only.map { hasReminder(for: $0) && !reminders.isWaiting($0) } ?? false
            }
        }
    }

    private func hasReminder(for kobo: Kobo) -> Bool { reminders.has(kobo) || UserDefaults.standard.bool(forKey: Self.oldReminderKey) }

    private func remind(_ isPending: Bool, for kobo: Kobo) {
        reminders.set(isPending, for: kobo)
        UserDefaults.standard.set(reminders.kobos, forKey: Self.remindersKey)
    }

    @concurrent private static func findKobos() async -> (found: ConnectedKobos, renamed: Int) {
        let found = ConnectedKobos(Kobo.scan())
        return (found, found.only.map { KoboLibrary.renamedBooks(on: $0).count } ?? 0)
    }

    /// Fills in the series on the Kobo, from the books in its Espalier folder. The menu, Add Series and Fix all end here.
    func addSeriesToKobo() {
        guard canEject, let kobo else { return }
        addSeries(to: kobo)
    }

    /// With a Kobo that Espalier wasn't tested with, this changes nothing and asks. A yes starts it again, for those versions only.
    private func addSeries(to kobo: Kobo) {
        let steps = WorkEnd.Steps(started: { [self] in
            notice = nil
            activity = Activity(verb: "Adding series. Keep the Kobo connected", total: 1, canStop: false)
            announceProgress()
            // Kept, so that quitting waits for it.
            work = $0
        }, ask: { $0.ask() }, show: { $0.show() }, help: { [self] in showHelp(.goingBack) }, say: { [self] in show(.problem($0.plainReason)) })
        WorkEnd.addingSeries(steps) { [self] accepted in
            var failure: (any Error)?
            do {
                let outcome = try await stayingAwake(Self.awakeReason) { try await Self.addSeries(to: kobo, accepting: accepted) }
                // Books the Kobo still has to import need their series at the next connection.
                remind(false, for: kobo)
                if !outcome.notFound.isEmpty { remind(true, for: kobo) }
                UserDefaults.standard.removeObject(forKey: Self.oldReminderKey)
                let notice = missing.notice(for: outcome, on: kobo)
                settledNotice = notice
                requestNotice = missing.asksToReconnect ? notice : nil
                show(notice)
            } catch {
                failure = error
            }
            if !SeriesOffer.stays(after: failure) { offersSeries = false }
            activity = nil
            work = nil
            refreshKobo()
            return failure
        }
    }

    #if DEBUG
    /// So that trying out a change to the app never touches anyone's real backups, nor what the installed app is working on.
    nonisolated private static let debugName = "io.demandinggeek.kobo-debug"
    #endif

    /// The only place that says where the backups go.
    nonisolated static var backups: BackupFolders {
        var support = URL.applicationSupportDirectory
        #if DEBUG
        support.append(path: debugName, directoryHint: .isDirectory)
        #endif
        return BackupFolders(support: support, home: .homeDirectory)
    }

    /// Espalier's own folders among the temporary ones.
    nonisolated static var workFolders: WorkFolders {
        #if DEBUG
        let name = debugName
        #else
        let name = WorkFolders.name
        #endif
        return WorkFolders(in: .temporaryDirectory, name: name)
    }

    /// Removes what an earlier run left behind when it crashed.
    @concurrent nonisolated static func removeLeftovers() async {
        backups.removeUnfinished(isRunning: RunningProcess.exists)
        workFolders.removeLeftovers(isRunning: RunningProcess.exists)
    }

    @concurrent private static func addSeries(to kobo: Kobo, accepting accepted: UntestedKobo?) async throws -> KoboLibrary.Outcome {
        try KoboLibrary(kobo: kobo, backups: backups, work: workFolders, scan: Kobo.scan).addSeries(accepting: accepted)
    }

    /// `MainView` opens the window.
    func showHelp(_ section: Guide.Section.ID) { helpRequest = HelpRequest(section) }

    func showBackups() {
        notice = nil
        let search = Self.backups.search(for: connected.all)
        if let newest = search.newest { NSWorkspace.shared.activateFileViewerSelecting([newest]) }
        if let found = search.notice { show(found) }
    }

    func eject() {
        if let kobo { eject(kobo) }
    }

    /// With more than one Kobo connected, you say which.
    func eject(_ kobo: Kobo) {
        guard ejecting == nil, activity == nil else { return }
        ejecting = kobo
        notice = nil
        let label = connected.label(of: kobo)
        Task {
            do {
                try await kobo.eject()
                connected.remove(kobo)
                let ejected = Notice.info("\(label) is ejected. It’s safe to unplug it.")
                settledNotice = ejected
                show(ejected)
            } catch {
                show(.problem(error.plainReason))
            }
            ejecting = nil
            refreshKobo()
        }
    }

    func openPrivacySettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders")!)
    }
}

/// A column the list can be sorted by.
nonisolated struct ListOrder: SortComparator, Hashable {
    let column: BookOrder
    var order = SortOrder.forward

    init(_ column: BookOrder) { self.column = column }

    func compare(_ a: Book, _ b: Book) -> ComparisonResult {
        // The list only sorts on the main thread.
        let result = MainActor.assumeIsolated { column.compare(a.metadata, b.metadata) }
        guard order == .reverse else { return result }
        return result == .orderedSame ? result : result == .orderedAscending ? .orderedDescending : .orderedAscending
    }
}
