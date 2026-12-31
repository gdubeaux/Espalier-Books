@testable import EspalierCore
import Foundation
import Security
import Testing

/// The signatures here are made on this Mac, without a certificate, so none of them can show that the real one is accepted. They show
/// that everything around it is refused, and that a signed helper still works.
struct HelperCheckTests {
    let scratch = try! Scratch()
    /// Asks only for the name, because a signature without a certificate has nothing else.
    let nameOnly = HelperCheck(sha256: Kepubify.pinnedSHA256, requirement: "identifier \"\(HelperCheck.identifier)\"")
    let someTeam = HelperCheck(sha256: Kepubify.pinnedSHA256, requirement: HelperCheck.requirement(team: "ABCDE12345"))

    /// A copy of the helper, signed the way the one in the download is, but without a certificate.
    func signedCopy(_ identifier: String = HelperCheck.identifier) throws -> URL {
        let copy = scratch.file(UUID().uuidString)
        try FileManager.default.copyItem(at: Kepubify.bundled, to: copy)
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/codesign")
        process.arguments = ["--force", "--sign", "-", "--options", "runtime", "--timestamp=none", "--identifier", identifier, copy.path]
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        #expect(process.terminationStatus == 0)
        return copy
    }

    func changeAByte(of file: URL) throws {
        var data = try Data(contentsOf: file)
        data[data.count / 2] ^= 1
        try data.write(to: file)
    }

    @Test func acceptsTheMakersOwnFile() throws {
        #expect(HelperCheck.real.accepts(Kepubify.bundled))
        #expect(!HelperCheck(sha256: "", requirement: nil).accepts(Kepubify.bundled))
        let changed = scratch.file("changed")
        try FileManager.default.copyItem(at: Kepubify.bundled, to: changed)
        try changeAByte(of: changed)
        #expect(!HelperCheck.real.accepts(changed))
        #expect(!HelperCheck.real.accepts(scratch.file("missing")))
    }

    @Test func acceptsNoSignatureWithoutTheTeam() throws {
        let copy = try signedCopy()
        #expect(!HelperCheck.real.accepts(copy))
        #expect(!someTeam.accepts(copy), "valid, but without a Developer ID")
        #expect(HelperCheck.requirement(team: "") == nil)
        #expect(!HelperCheck(sha256: "", requirement: nil).accepts(copy))
    }

    /// The hardened runtime, which Apple asks for, doesn't stop it.
    @Test func aSignedHelperConvertsABook() throws {
        let copy = try signedCopy(), book = try scratch.open(.epub2())
        #expect(!HelperCheck(sha256: Kepubify.pinnedSHA256, requirement: nil).accepts(copy), "the signature changes the hash")
        #expect(nameOnly.accepts(copy))
        let kepubify = Kepubify(executable: copy, check: nameOnly)
        let result = scratch.file("a.kepub.epub")
        try kepubify.convert(book, to: result)
        #expect(try EPUB(url: result).metadata == book.metadata)

        // Changed since: the check is made each time.
        try changeAByte(of: copy)
        #expect(!nameOnly.accepts(copy))
        let again = scratch.file("b.kepub.epub")
        #expect(throws: EspalierError.conversionFailed("a part of Espalier Books is missing or was changed. Reinstall Espalier Books.")) {
            try kepubify.convert(book, to: again)
        }
        #expect(!FileManager.default.fileExists(atPath: again.path))
    }

    @Test func refusesOtherSigners() throws {
        #expect(!nameOnly.accepts(try signedCopy("\(AppInfo.identifier).kepubify-5.0.0")))
        #expect(!nameOnly.accepts(try signedCopy(AppInfo.identifier)))
        let apples = URL(filePath: "/bin/echo")
        #expect(HelperCheck(sha256: "", requirement: "anchor apple").accepts(apples), "it is signed")
        #expect(!nameOnly.accepts(apples) && !someTeam.accepts(apples) && !HelperCheck.real.accepts(apples))
    }

    @Test func theRequirementIsWholeAndMacOSReadsIt() throws {
        let text = try #require(HelperCheck.requirement(team: "ABCDE12345"))
        #expect(text == #"anchor apple generic and identifier "io.demandinggeek.espalier-books.kepubify-5.1.0" and certificate 1[field.1.2.840.113635.100.6.2.6] exists and certificate leaf[field.1.2.840.113635.100.6.1.13] exists and certificate leaf[subject.OU] = "ABCDE12345""#)
        var requirement: SecRequirement?
        #expect(SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess && requirement != nil)
        #expect(HelperCheck.real.sha256 == Kepubify.pinnedSHA256 && HelperCheck.real.requirement == HelperCheck.requirement(team: HelperCheck.team))
        #expect(HelperCheck.team.isEmpty || HelperCheck.team.wholeMatch(of: /[A-Z0-9]{10}/) != nil)
    }
}
