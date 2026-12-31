@testable import EspalierCore
import Foundation
import Testing

struct ConnectedKobosTests {
    private func makeKobo(_ folder: String, name: String = "KOBOeReader", serial: String? = nil) -> Kobo {
        Kobo(volume: URL(filePath: "/nowhere/\(folder)", directoryHint: .isDirectory), name: name, freeSpace: 0, firmware: nil, serialEnding: serial)
    }

    @Test func writesOnlyToTheOnlyOne() throws {
        let a = makeKobo("A"), b = makeKobo("B")
        let none = ConnectedKobos([.accessDenied(name: "Stick"), .accessDenied(name: "Other")])
        #expect(none.only == nil && none.request == nil && none.blockedDrive == "Stick")
        try none.checkForOthers(.severalKobos)

        // A drive that macOS blocks may be anything, so it doesn't count as a second Kobo.
        let one = ConnectedKobos([.accessDenied(name: "Stick"), .kobo(a)])
        #expect(one.only == a && one.request == nil && one.blockedDrive == nil)
        try one.checkForOthers(.severalKobos)

        var two = ConnectedKobos([.kobo(a), .kobo(b)])
        #expect(two.only == nil && two.all == [a, b])
        #expect(two.request == "More than one Kobo is connected, so Espalier Books writes to none of them. Eject all but the one you want to use.")
        #expect(throws: EspalierError.severalKobos) { try two.checkForOthers(.severalKobos) }
        two.remove(a)
        #expect(two.only == b && two.request == nil)
    }

    /// macOS asks whether Espalier may use the drive. After "Don't Allow", it can be allowed in System Settings.
    @Test func findsAKoboOnceItIsAllowed() throws {
        let scratch = try Scratch(), volume = scratch.file("KOBOeReader")
        try FileManager.default.createDirectory(at: volume.appending(path: ".kobo"), withIntermediateDirectories: true)
        #expect(chmod(volume.path, 0) == 0)
        defer { chmod(volume.path, 0o755) }
        let finding = try #require(Kobo.inspect(volume)), blocked = ConnectedKobos([finding])
        guard case .accessDenied(let name) = finding else {
            Issue.record("\(finding)")
            return
        }
        #expect(blocked.blockedDrive == name && blocked.only == nil && blocked.all.isEmpty)

        #expect(chmod(volume.path, 0o755) == 0)
        let allowed = ConnectedKobos([try #require(Kobo.inspect(volume))])
        #expect(allowed.blockedDrive == nil && allowed.only?.volume == volume)
        #expect(allowed.hasNew(since: blocked), "so everything about a Kobo that was just connected happens now")
    }

    @Test func forgetsWhatIsDoneOnceAKoboIsConnected() {
        let copied = Notice.info(Notice.copied(2, hasSeries: true)), other = Notice.problem("1 book failed. The reason is in the list.")
        let one = ConnectedKobos([.kobo(makeKobo("A"))]), two = ConnectedKobos([.kobo(makeKobo("A")), .kobo(makeKobo("B"))])
        #expect(Notice.afterConnecting(copied, settled: copied, to: one) == nil, "so the offer to add the series shows")
        #expect(Notice.afterConnecting(other, settled: copied, to: one) == other)
        #expect(Notice.afterConnecting(other, settled: other, to: one) == other, "a problem stays until you dismiss it")
        #expect(Notice.afterConnecting(other, settled: nil, to: one) == other && Notice.afterConnecting(nil, settled: nil, to: one) == nil)
        #expect(Notice.afterConnecting(other, settled: nil, to: two) == nil, "the request to eject one comes first")

        // The Kobo hasn't added a book yet. That asks for the same thing.
        var missing = MissingBooks(), outcome = KoboLibrary.Outcome()
        let kobo = makeKobo("A")
        outcome.notFound = ["A"]
        let request = missing.notice(for: outcome, on: kobo)
        #expect(missing.asksToReconnect && Notice.afterConnecting(request, settled: nil, request: request, to: one) == nil)
        #expect(Notice.afterConnecting(other, settled: nil, request: request, to: one) == other)
        // It had its chance to add it, so connecting it again is no help.
        missing.left(kobo.volume)
        _ = missing.notice(for: outcome, on: kobo)
        #expect(!missing.asksToReconnect)
        _ = missing.notice(for: KoboLibrary.Outcome(), on: kobo)
        #expect(!missing.asksToReconnect)
    }

    @Test func forgetsNewDetailsOnceTheyAreDiscarded() {
        let added = Notice.addedDetails(to: 7), other = Notice.info("Saved a copy."), problem = Notice.problem("x")
        #expect(Notice.after(added, showing: added) == nil)
        #expect(Notice.after(added, showing: other) == other && Notice.after(nil, showing: other) == other)
        #expect(Notice.after(problem, showing: problem) == problem && Notice.after(added, showing: nil) == nil)
    }

    @Test func tellsKobosWithTheSameNameApart() {
        let a = makeKobo("A", serial: "1234"), b = makeKobo("B", serial: "6789"), c = makeKobo("C", name: "Mine", serial: "5555"), d = makeKobo("D")
        #expect(ConnectedKobos([.kobo(a)]).label(of: a) == "“KOBOeReader”")
        let all = ConnectedKobos([a, b, c, d].map(Kobo.Finding.kobo))
        #expect([a, b, c, d].map(all.label) == ["“KOBOeReader” (serial number ends in 1234)", "“KOBOeReader” (serial number ends in 6789)", "“Mine”", "“KOBOeReader”"])
    }

    @Test func noticesANewOne() {
        let a = makeKobo("A"), b = makeKobo("B"), one = ConnectedKobos([.kobo(a)]), two = ConnectedKobos([.kobo(b), .kobo(a)])
        #expect(one.hasNew(since: ConnectedKobos()) && two.hasNew(since: one) && ConnectedKobos([.kobo(b)]).hasNew(since: one))
        #expect(!one.hasNew(since: two) && !one.hasNew(since: one) && !ConnectedKobos().hasNew(since: one))
    }
}

extension KoboLibraryTests {
    /// A book that needs a series, and one that the Kobo renamed.
    func makeBooks() throws {
        try put("A.kepub.epub", series: "Été", number: "1")
        try put("B.kepub.epub", series: "Été", number: "2")
        try FileManager.default.moveItem(at: fake.folder.appending(path: "B.kepub.epub"), to: fake.folder.appending(path: "FSCK0000.000"))
        try makeDatabase(["('\(id)A.kepub.epub', '6', 'A', 0, NULL, NULL, 0.0, NULL)"])
    }

    @Test func writesNothingWithTwoKobos() async throws {
        try makeBooks()
        let other = try FakeKobo(serial: "N418123456789")
        let find: @Sendable () -> [Kobo.Finding] = { [fake] in other.findings + fake.findings }
        #expect(ConnectedKobos(find()).all.map(\.serialEnding) == ["6789", "0000"])
        let sender = KoboSender(kobo: try fake.kobo, scan: find), book = try fake.scratch.open(.epub2())
        var library = KoboLibrary(kobo: try fake.kobo, backups: folders, work: work, scan: find)
        library.tested = [KoboVersions(software: "4.38.23171", library: "100")]
        let before = try fake.everything(), otherBefore = try other.everything()

        #expect(throws: EspalierError.severalKobos) { try sender.send(book.url, as: "New.kepub.epub") }
        #expect(throws: EspalierError.severalKobos) { try sender.send(book.url, as: "A.kepub.epub", replacing: true) }
        // Add Series and Fix, with tested software and without.
        #expect(throws: EspalierError.severalKobosForLibrary) { try library.addSeries() }
        library.tested = []
        #expect(throws: EspalierError.severalKobosForLibrary) { try library.addSeries() }
        #expect(throws: EspalierError.severalKobosForLibrary) { try library.addSeries(accepting: untested("4.38.23171", fixesNames: true)) }
        try expectSame(fake.everything(), before)
        try expectSame(other.everything(), otherBefore)
        #expect(!FileManager.default.fileExists(atPath: backups.path))

        // Ejecting one of them is enough, and which one is up to you.
        try await other.kobo.eject()
        #expect(ConnectedKobos(find()).only?.volume == fake.volume)
        try sender.send(book.url, as: "New.kepub.epub")
        let outcome = try library.addSeries(accepting: untested("4.38.23171", fixesNames: true))
        #expect(outcome.updated == 1 && outcome.restored == 1)
    }

    /// The second one is connected after the click.
    @Test func stopsIfASecondKoboComesLater() throws {
        let other = try FakeKobo()
        try other.unplug()
        let find: @Sendable () -> [Kobo.Finding] = { [fake] in fake.findings + other.findings }
        let sender = KoboSender(kobo: try fake.kobo, scan: find), book = try fake.scratch.open(.epub2())
        try other.attach()
        #expect(throws: EspalierError.severalKobos) { try sender.send(book.url, as: "New.kepub.epub") }
        #expect(!KoboSender.exists(fake.folder), "not even the folder")
        try other.unplug()

        // Not in the middle of a book: that one is finished, on the Kobo where it started.
        try sender.send(book.url, as: "New.kepub.epub") { _ in try other.attach() }
        #expect(try fake.files(in: Kobo.folderName) == ["New.kepub.epub": Data(contentsOf: book.url)])
        #expect(!KoboSender.exists(other.folder))
        #expect(throws: EspalierError.severalKobos) { try sender.send(book.url, as: "Next.kepub.epub") }
        try other.unplug()

        try put("A.kepub.epub", series: "Été", number: "1")
        try makeDatabase(["('\(id)A.kepub.epub', '6', 'A', 0, NULL, NULL, 0.0, NULL)"])
        let before = try fake.everything()
        var library = KoboLibrary(kobo: try fake.kobo, backups: folders, work: work, scan: find)
        library.tested = [KoboVersions(software: "4.38.23171", library: "100")]
        library.reached = { if $0 == .backedUp { try other.attach() } }
        #expect(throws: EspalierError.severalKobosForLibrary) { try library.addSeries() }
        try expectSame(fake.everything(), before)
        #expect(try FileManager.default.contentsOfDirectory(atPath: backups.path).isEmpty)
    }

    /// Most Kobos have the same name, so the next one gets the same path as soon as the first is gone.
    @Test func neverGoesOnWithAnotherKobo() throws {
        let sender = try fake.sender, book = try fake.scratch.open(.epub2())
        try sender.send(book.url, as: "One.kepub.epub")
        try fake.unplug()
        try fake.attach()
        #expect(throws: EspalierError.koboDisconnected) { try sender.send(book.url, as: "Two.kepub.epub") }
        #expect(try fake.files(in: Kobo.folderName).keys.sorted() == ["One.kepub.epub"])
        try fake.sender.send(book.url, as: "Two.kepub.epub")
    }
}
