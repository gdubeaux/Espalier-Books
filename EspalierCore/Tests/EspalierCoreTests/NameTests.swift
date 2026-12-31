@testable import EspalierCore
import Foundation
import Testing

/// The app is "Espalier Books" wherever people read about it. "Espalier" alone is only the folder on the Kobo.
struct NameTests {
    private static let repository = URL(filePath: #filePath).appending(path: "../../../..").standardizedFileURL

    /// The places in a text with "Espalier" on its own, and not as a part of a longer word such as `EspalierCore`.
    private func short(_ text: String) -> [Substring] {
        text.matches(of: /.{0,25}Espalier(?! Books|[A-Za-z]).{0,25}/).map { $0.output }
    }

    @Test func everyMessageHasTheWholeName() throws {
        let scratch = try Scratch(), folders = BackupFolders(support: scratch.file("support"), home: scratch.url)
        let backup = try KoboBackup(of: "K", serialEnding: "0000", in: folders)
        backup.writeNote(volume: scratch.url, libraryVersion: nil, backups: folders.path)
        var texts = [try String(contentsOf: backup.folder.appending(path: KoboBackup.noteName), encoding: .utf8)]

        let errors: [EspalierError] = [
            .notAnEPUB, .damaged("x"), .drm("x"), .unsafe("x"), .invalidEdit("x"), .conversionFailed("x"), .conversionFailed(nil), .originalFile,
            .alreadyExists("x"), .koboDisconnected, .severalKobos, .severalKobosForLibrary, .koboFull(needed: 1, available: 0), .koboReadOnly,
            .accessDenied("x"), .verificationFailed, .ejectFailed("x"), .koboLibrary("x"), .koboLibraryDamaged, .cancelled, .unreadable, .macFull,
        ]
        texts += ((errors as [any Error]) + [DriveError(), POSIXError(.EIO)]).map(\.plainReason)

        let problems = [LibraryProblem.unpluggedBeforeWriting, .unpluggedWhileWriting(backup), .unpluggedBeforeCheck(backup), .nothingChanged(nil),
                        .nothingChanged(POSIXError(.EIO)), .nothingChanged(EspalierError.koboLibraryDamaged),
                        .nothingChanged(EspalierError.koboLibraryDamaged) { .init(newest: scratch.url, unreadable: []) },
                        .nothingChanged(EspalierError.koboLibraryDamaged) { .init(newest: nil, unreadable: ["~/x"]) }, .unfinished(backup, DriveError()), .unchecked(DriveError()), .mismatch(backup)]
        texts += problems.map(\.plainReason)

        let versions = [KoboVersions(software: "1.0", library: "1"), KoboVersions(software: nil, library: nil)]
        let untested = versions.flatMap { version in [true, false].compactMap { UntestedKobo(version, tested: [], fixesNames: $0)?.question } }
            + ["2", nil].compactMap { UntestedKobo(KoboVersions(software: "1.0", library: $0), tested: [versions[0]], fixesNames: true)?.question }
        let questions = untested + [Question.replacing("x", isOneOfSeveral: true)]
            + [Question.removing([("x", true)]), .removing([("x", true), ("y", true)]), .quitting(unusedEdits: 1, canStop: nil),
               .quitting(unusedEdits: 2, canStop: true), .quitting(unusedEdits: 0, canStop: false)].compactMap(\.self)
        #expect(questions.count == 12)
        texts += questions.flatMap { [$0.title, $0.detail, $0.confirm, $0.cancel, $0.repeats ?? ""] }

        var notices: [Notice?] = [.addedDetails(to: 1), .addedDetails(to: 2), .ended(done: 1, failed: 1, stopped: true) { Notice.copied($0, hasSeries: true) }]
        for found in [nil, scratch.url] {
            for unreadable in [[], ["x"], ["x", "y"]] {
                notices += [.any, .thisKobo, .unnamed, .uncertain, .onlyOthers].map { BackupFolders.Search(newest: found, unreadable: unreadable, origin: $0).notice }
            }
        }
        for (updated, missing) in [(0, []), (1, []), (0, ["x"]), (0, ["x", "y"]), (1, ["x"]), (1, ["x", "y"])] as [(Int, Set<String>)] {
            var outcome = KoboLibrary.Outcome()
            (outcome.updated, outcome.notFound) = (updated, missing)
            notices += [true, false].map { outcome.notice(isStillMissing: $0) }
        }
        texts += notices.compactMap { notice in
            switch notice {
            case .info(let text)?, .problem(let text)?: text
            case nil: nil
            }
        }

        let kobos = ["A", "B"].map { Kobo(volume: URL(filePath: "/nowhere/\($0)"), name: $0, freeSpace: 0, firmware: nil, serialEnding: nil) }
        texts.append(try #require(ConnectedKobos(kobos.map(Kobo.Finding.kobo)).request))
        texts += Guide(backups: "x").sections.flatMap { [$0.title, $0.before ?? "", $0.after ?? ""] + $0.steps }

        #expect(texts.count { $0.contains("Espalier Books") } > 30)
        let left = texts.flatMap(short)
        #expect(!left.isEmpty && left.allSatisfy { $0.contains("the Kobo’s Espalier folder") }, "\(left)")
    }

    /// The same for texts in the app itself, and for those that a test can't easily bring about.
    @Test func nothingInTheCodeSaysLess() throws {
        for (folder, expected) in [("App", []), ("EspalierCore/Sources/EspalierCore", ["\"Espalier/Kobo Backups\"", "folderName = \"Espalier\""])] {
            let files = try FileManager.default.contentsOfDirectory(at: Self.repository.appending(path: folder), includingPropertiesForKeys: nil)
                .filter { ["swift", "plist"].contains($0.pathExtension) }.sorted { $0.path < $1.path }
            #expect(files.count > 9)
            let left = try files.flatMap { file in
                try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
                    .map { $0.replacing(/(^|\s)\/\/.*/, with: "") }.flatMap { short(String($0).replacing(AppInfo.page, with: "")).map(String.init) }
            }
            #expect(left.count == expected.count && zip(left, expected).allSatisfy { $0.contains($1) }, "\(left)")
        }
    }

    @Test func theProjectNamesTheApp() throws {
        let project = try String(contentsOf: Self.repository.appending(path: "project.yml"), encoding: .utf8)
        for line in ["PRODUCT_NAME: Espalier Books", "PRODUCT_MODULE_NAME: Espalier", "PRODUCT_BUNDLE_IDENTIFIER: \(AppInfo.identifier)",
                     "NSRemovableVolumesUsageDescription: \"Espalier Books copies books to your Kobo and, when you ask, adds series to its library.\""] {
            #expect(project.contains(line + "\n"), Comment(rawValue: line))
        }
    }
}
