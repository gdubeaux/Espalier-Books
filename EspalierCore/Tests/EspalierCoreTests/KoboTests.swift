import Foundation
import Testing
@testable import EspalierCore

/// A FAT32 disk image that looks like a Kobo.
final class FakeKobo: Sendable {
    let scratch: Scratch
    let volume: URL
    let image: URL
    /// Where the books go.
    var folder: URL { volume.appending(path: Kobo.folderName) }

    init(megabytes: Int = 48, serial: String = "N000000000000", format: String = "MS-DOS FAT32") throws {
        scratch = try Scratch()
        image = scratch.file("kobo.dmg")
        volume = scratch.file("KOBOeReader").resolvingSymlinksInPath()
        try Self.hdiutil("create", "-size", "\(megabytes)m", "-fs", format, "-volname", "KOBOEREADER",
                         "-layout", format == "APFS" ? "GPTSPUD" : "MBRSPUD", image.path)
        try attach()
        let folder = volume.appending(path: ".kobo")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        try Data("\(serial),4.9.77,4.38.23171,4.9.77,4.9.77,00000000-0000-0000-0000-000000000390".utf8)
            .write(to: folder.appending(path: "version"))
        try Data("not really a database".utf8).write(to: folder.appending(path: "KoboReader.sqlite"))
    }

    func attach() throws { try Self.hdiutil("attach", "-nobrowse", "-mountpoint", volume.path, image.path) }
    func unplug() throws { try Self.hdiutil("detach", "-force", volume.path) }

    deinit { if Kobo.mountID(of: volume) != nil { try? unplug() } }

    var kobo: Kobo {
        get throws {
            guard case .kobo(let kobo)? = Kobo.inspect(volume) else { throw EspalierError.koboDisconnected }
            return kobo
        }
    }

    /// Only this one. The other tests that run now have their own fake Kobos.
    var findings: [Kobo.Finding] { [Kobo.inspect(volume)].compactMap(\.self) }

    var sender: KoboSender { get throws { KoboSender(kobo: try kobo, scan: { [self] in findings }) } }

    /// Changes text on the drive itself, behind the back of macOS, which keeps the old text in its memory.
    func damage(_ text: String) throws {
        // Without the image there, this path is on the Mac's own drive.
        guard Kobo.mountID(of: volume) != nil else { throw EspalierError.koboDisconnected }
        var info = statfs()
        guard statfs(volume.path, &info) == 0 else { throw POSIXError.current }
        let device = withUnsafeBytes(of: info.f_mntfromname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let drive = try FileHandle(forUpdating: URL(filePath: device.replacing("/dev/disk", with: "/dev/rdisk")))
        defer { try? drive.close() }
        var data = Data()
        while let chunk = try drive.read(upToCount: 1 << 20), !chunk.isEmpty { data += chunk }
        var found = 0
        while let range = data.range(of: Data(text.utf8)) {
            data[range.lowerBound] ^= 1
            // A raw drive takes whole sectors only.
            let sector = range.lowerBound / 512 * 512
            try drive.seek(toOffset: UInt64(sector))
            try drive.write(contentsOf: data[sector..<(sector + 512)])
            found += 1
        }
        guard found > 0 else { throw EspalierError.fileProblem("“\(text)” isn’t on the drive") }
    }

    /// Everything on it: the path, date and contents of each file, hidden ones too.
    func everything() throws -> [String: [Data]] {
        var result: [String: [Data]] = [:]
        for path in try FileManager.default.subpathsOfDirectory(atPath: volume.path) {
            let url = volume.appending(path: path)
            let date = try #require(try FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
            result[path] = [Data("\(date)".utf8), Kobo.isDirectory(url) ? Data() : try Data(contentsOf: url)]
        }
        return result
    }

    /// Every file in a folder, with its contents.
    func files(in folder: String) throws -> [String: Data] {
        let url = volume.appending(path: folder)
        let names = try FileManager.default.contentsOfDirectory(atPath: url.path)
        return try Dictionary(uniqueKeysWithValues: names.map { ($0, try Data(contentsOf: url.appending(path: $0))) })
    }

    func book(megabytes: Int, seed: UInt8 = 7) throws -> (url: URL, data: Data) {
        // Each megabyte differs, so a missing or repeated block can't go unnoticed.
        var data = Data(capacity: megabytes << 20)
        for index in 0..<megabytes { data.append(Data(repeating: UInt8(index + 1) ^ seed, count: 1 << 20)) }
        let url = scratch.file("\(UUID().uuidString).kepub.epub")
        try data.write(to: url)
        return (url, data)
    }

    private static func hdiutil(_ arguments: String...) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/hdiutil")
        process.arguments = arguments + ["-quiet"]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw EspalierError.fileProblem("hdiutil \(arguments.joined(separator: " "))") }
    }
}

/// Each test has its own disk image, so they can run side by side.
struct KoboTests {
    let fake: FakeKobo

    init() throws { fake = try FakeKobo() }


    @Test func findsTheKobo() throws {
        let kobo = try fake.kobo
        #expect(kobo.name == "KOBOEREADER")
        #expect(kobo.firmware == "4.38.23171")
        #expect(kobo.freeSpace > 30 << 20 && kobo.freeSpace < 48 << 20)
        #expect(Kobo.scan().contains { if case .kobo(let found) = $0 { found.name == kobo.name } else { false } })
        #expect(Kobo.inspect(fake.scratch.url) == nil)
    }

    /// Such as a Time Machine drive. macOS keeps apps out of those, so nobody could look for a Kobo on one.
    @Test(arguments: ["HFS+", "APFS"]) func aDriveInAMacFormatIsNoKobo(_ format: String) throws {
        let drive = try FakeKobo(format: format)
        #expect(Kobo.inspect(drive.volume) != nil, "even if it looks like one")
        #expect(Kobo.scan([drive.volume, fake.volume]) == fake.findings)
        #expect(chmod(drive.volume.path, 0) == 0)
        #expect(Kobo.inspect(drive.volume) == .accessDenied(name: "KOBOEREADER"), "it really is blocked")
        #expect(Kobo.scan([drive.volume]).isEmpty)
        #expect(chmod(drive.volume.path, 0o755) == 0)
    }

    @Test func sendsReplacesAndLeavesNothingElse() throws {
        let before = try fake.files(in: ".kobo")
        let root = Set(try FileManager.default.contentsOfDirectory(atPath: fake.volume.path))
        let sender = try fake.sender
        let name = "José Muñoz - L’Été à Łódź.kepub.epub"
        let first = try fake.book(megabytes: 3), second = try fake.book(megabytes: 2, seed: 9)

        // Extended attributes are what makes macOS write "._" files on FAT32.
        setxattr(first.url.path, "com.apple.quarantine", "0081;0;Test;", 12, 0, 0)
        var steps: [Int64] = []
        try sender.send(first.url, as: name) { steps.append($0) }
        #expect(steps == [1 << 20, 2 << 20, 3 << 20])
        #expect(try fake.files(in: Kobo.folderName) == [name: first.data])

        #expect(throws: EspalierError.alreadyExists(name)) { try sender.send(second.url, as: name) }
        #expect(try fake.files(in: Kobo.folderName) == [name: first.data])
        try sender.send(second.url, as: name, replacing: true)
        #expect(try fake.files(in: Kobo.folderName) == [name: second.data])

        #expect(try fake.files(in: ".kobo") == before)
        let new = Set(try FileManager.default.contentsOfDirectory(atPath: fake.volume.path)).subtracting(root)
        #expect(new == [Kobo.folderName])
    }

    @Test func refusesABookThatDoesNotFit() throws {
        let book = try fake.book(megabytes: 50)
        do {
            try fake.sender.send(book.url, as: "Big.kepub.epub")
            Issue.record("it fitted")
        } catch let EspalierError.koboFull(needed, available) {
            #expect(needed == 50 << 20 && available < needed)
        }
        #expect(try fake.files(in: Kobo.folderName).isEmpty)
    }

    @Test func cleansUpWhenTheDiskFillsWhileCopying() throws {
        let sender = try fake.sender
        let old = try fake.book(megabytes: 1)
        try sender.send(old.url, as: "Book.kepub.epub")
        let book = try fake.book(megabytes: 20)
        let filler = fake.volume.appending(path: "filler.bin")
        #expect {
            try sender.send(book.url, as: "Book.kepub.epub", replacing: true) { written in
                // Something else takes the rest of the space after the check has passed.
                guard written == 2 << 20 else { return }
                let handle = open(filler.path, O_CREAT | O_WRONLY, 0o644)
                defer { close(handle) }
                let block = [UInt8](repeating: 1, count: 1 << 16)
                while write(handle, block, block.count) > 0 {}
            }
        } throws: { if case EspalierError.koboFull = $0 { true } else { false } }
        #expect(try fake.files(in: Kobo.folderName) == ["Book.kepub.epub": old.data], "the old book survives")
    }

    /// The drive lost part of the copy, while the Mac still remembers it as fine.
    @Test func findsDamageOnTheKoboItself() throws {
        let old = try fake.book(megabytes: 1), book = fake.scratch.file("new.kepub.epub")
        try Data("A sentence that is nowhere else.".utf8).write(to: book)
        var sender = try fake.sender
        try sender.send(old.url, as: "Book.kepub.epub")
        sender.copied = { [fake] in try fake.damage("A sentence that is nowhere else.") }
        #expect(throws: EspalierError.verificationFailed) { try sender.send(book, as: "Book.kepub.epub", replacing: true) }
        #expect(throws: EspalierError.verificationFailed) { try sender.send(book, as: "New.kepub.epub") }
        #expect(try fake.files(in: Kobo.folderName) == ["Book.kepub.epub": old.data], "the old book survives")
    }

    @Test func stopsCleanlyWhenCancelled() throws {
        let book = try fake.book(megabytes: 4)
        #expect(throws: CancellationError.self) {
            try fake.sender.send(book.url, as: "B.kepub.epub") { if $0 >= 2 << 20 { throw CancellationError() } }
        }
        #expect(try fake.files(in: Kobo.folderName).isEmpty)
    }

    @Test func survivesBeingUnpluggedHalfway() throws {
        let sender = try fake.sender
        let book = try fake.book(megabytes: 12)
        #expect(throws: EspalierError.koboDisconnected) {
            try sender.send(book.url, as: "B.kepub.epub") { if $0 == 5 << 20 { try fake.unplug() } }
        }
        #expect(throws: EspalierError.koboDisconnected) { try sender.send(book.url, as: "B.kepub.epub") }

        // Plugged in again: no book, and the next send clears what was left behind.
        try fake.attach()
        #expect(try fake.files(in: Kobo.folderName)["B.kepub.epub"] == nil)
        let theirs = fake.folder.appending(path: ".espalier-mine.part")
        try Data("x".utf8).write(to: theirs)
        try Data("x".utf8).write(to: fake.folder.appending(path: ".espalier-\(UUID().uuidString).part"))
        try fake.sender.send(book.url, as: "B.kepub.epub")
        #expect(Set(try fake.files(in: Kobo.folderName).keys) == ["B.kepub.epub", ".espalier-mine.part"])
    }

    @Test func ejects() async throws {
        let kobo = try fake.kobo
        // An open file keeps it busy, so it must not claim to be safe.
        let handle = open(fake.volume.appending(path: ".kobo/version").path, O_RDONLY)
        await #expect(throws: EspalierError.ejectFailed("Another app is using it. Close that app and try again.")) { try await kobo.eject() }
        #expect(Kobo.mountID(of: fake.volume) != nil)
        close(handle)
        // Sending keeps a folder open. Once it's done, as in the app, that must not be in the way.
        func send() throws -> Task<Void, Error> {
            let sender = try fake.sender, book = try fake.book(megabytes: 1)
            return Task { try sender.send(book.url, as: "B.kepub.epub") }
        }
        let work = try send()
        try await work.value
        try await kobo.eject()
        #expect(Kobo.mountID(of: fake.volume) == nil)
        // Whatever macOS says about one that is gone.
        await #expect(throws: EspalierError.ejectFailed("Wait a moment, then try again.")) { try await kobo.eject() }
    }
}
