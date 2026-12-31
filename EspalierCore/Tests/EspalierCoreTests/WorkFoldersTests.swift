@testable import EspalierCore
import Foundation
import Testing

struct WorkFoldersTests {
    let scratch: Scratch
    let folders: WorkFolders
    let debug: WorkFolders

    init() throws {
        scratch = try Scratch()
        folders = WorkFolders(in: scratch.url, name: WorkFolders.name)
        debug = WorkFolders(in: scratch.url, name: "io.demandinggeek.kobo-debug")
    }

    private func make(_ names: [String]) throws {
        for name in names {
            let folder = scratch.file(name)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("x".utf8).write(to: folder.appending(path: "KoboReader.sqlite"))
        }
    }

    private var names: Set<String> { get throws { Set(try FileManager.default.contentsOfDirectory(atPath: scratch.url.path)) } }

    @Test func namesSayWhoMadeThem() {
        let id = getpid()
        #expect(folders.books.lastPathComponent == "io.demandinggeek.kobo-work-\(id)")
        #expect(folders.newCheck.lastPathComponent.hasPrefix("io.demandinggeek.kobo-check-\(id)-"))
        #expect(debug.books.lastPathComponent == "io.demandinggeek.kobo-debug-work-\(id)")
        #expect(debug.newCheck.lastPathComponent.hasPrefix("io.demandinggeek.kobo-debug-check-\(id)-"))
    }

    @Test func removesOnlyItsOwnLeftovers() throws {
        let id = UUID().uuidString
        let gone = ["io.demandinggeek.kobo-work-4242", "io.demandinggeek.kobo-check-4242-\(id)"]
        let ofDebug = ["io.demandinggeek.kobo-debug-work-4242", "io.demandinggeek.kobo-debug-check-4242-\(id)"]
        let others = ["io.demandinggeek.kobo-work-4243", "io.demandinggeek.kobo-check-4243-\(id)", "Espalier-4242", "Espalier-check-\(id)",
                      "espalier-other-\(id)", "io.demandinggeek.kobo-work-4242 2", "io.demandinggeek.kobo-work-", "io.demandinggeek.kobo-work-0",
                      "io.demandinggeek.kobo-check-4242", "io.demandinggeek.kobo-check-4242-\(UUID().uuidString.lowercased())", "io.demandinggeek.kobo-backups",
                      "my io.demandinggeek.kobo-work-4242", "io.demandinggeek.kobo-work--1"]
        try make(gone + ofDebug + others)
        // Things with the right name that aren't a folder of ours.
        let link = "io.demandinggeek.kobo-work-4244", file = "io.demandinggeek.kobo-work-4245"
        try FileManager.default.createSymbolicLink(at: scratch.file(link), withDestinationURL: scratch.file("Espalier-4242"))
        try Data("x".utf8).write(to: scratch.file(file))
        let isRunning: (pid_t) -> Bool = { $0 == 4243 }

        folders.removeLeftovers(isRunning: isRunning)
        #expect(try names == Set(ofDebug + others + [link, file]))
        try make(gone)
        debug.removeLeftovers(isRunning: isRunning)
        #expect(try names == Set(gone + others + [link, file]))
        #expect(KoboSender.exists(scratch.file("Espalier-4242/KoboReader.sqlite")), "never through a link")
    }

    /// A folder with the right name, reached through a link.
    @Test func cleansUpNothingThroughALink() throws {
        try make(["io.demandinggeek.kobo-work-4242"])
        let link = scratch.file("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: scratch.url)
        WorkFolders(in: link, name: WorkFolders.name).removeLeftovers { _ in false }
        #expect(try names == ["io.demandinggeek.kobo-work-4242", "link"])
    }

    /// The first process belongs to the system, so asking about it gives "not permitted".
    @Test func anUnknownAnswerMeansRunning() throws {
        try make(["io.demandinggeek.kobo-work-1", "io.demandinggeek.kobo-work-\(getpid())"])
        folders.removeLeftovers(isRunning: RunningProcess.exists)
        #expect(try names == ["io.demandinggeek.kobo-work-1", "io.demandinggeek.kobo-work-\(getpid())"])
    }
}

extension KoboLibraryTests {
    @Test func leavesNoCopyOfTheLibraryBehind() throws {
        try makeLibrary()
        let folder = fake.scratch.file("work")
        let library = try library { step in
            guard step == .looking else { return }
            let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(names.count == 1 && names[0].hasPrefix("test-check-\(getpid())-"))
        }
        #expect(try library.addSeries().updated == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
    }
}

struct StayingAwakeTests {
    /// What macOS says about who keeps this Mac awake.
    private func isHeld(_ reason: String) throws -> Bool {
        let process = Process(), output = Pipe()
        process.executableURL = URL(filePath: "/usr/bin/pmset")
        process.arguments = ["-g", "assertions"]
        process.standardOutput = output
        try process.run()
        let data = try output.fileHandleForReading.readToEnd() ?? Data()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).split(separator: "\n").contains { $0.contains(reason) && $0.contains("PreventUserIdleSystemSleep") }
    }

    @Test func lasts() async throws {
        let reason = "Test \(UUID().uuidString)"
        #expect(try !isHeld(reason))
        let isAwake = try await stayingAwake(reason) { try isHeld(reason) }
        #expect(isAwake)
        #expect(try !isHeld(reason))
        await #expect(throws: CancellationError.self) { try await stayingAwake(reason) { throw CancellationError() } }
        #expect(try !isHeld(reason), "let go after an error too")
    }
}
