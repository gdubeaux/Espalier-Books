import CryptoKit
import Foundation

/// Runs the bundled kepubify helper. Every method blocks, so call them off the main thread.
public struct Kepubify: Sendable {
    public static let version = "v5.1.0"
    public static let pinnedSHA256 = "e9e1cb1fe9f2847fb04b6e268bc6cc691786240ec935f6bb37a56899d4cc4e27"

    private let executable: URL
    private let check: HelperCheck
    private let timeout: TimeInterval

    public init(executable: URL) { self.init(executable: executable, check: .real) }

    /// Another check or timeout is only for tests.
    init(executable: URL, check: HelperCheck, timeout: TimeInterval = 300) {
        (self.executable, self.check, self.timeout) = (executable, check, timeout)
    }

    /// Converts an EPUB that Espalier wrote, then checks that the result opens and kept its metadata. Refuses a helper that isn't the
    /// one Espalier came with, each time right before it starts.
    public func convert(_ epub: EPUB, to destination: URL) throws {
        guard check.accepts(executable) else {
            throw EspalierError.conversionFailed("a part of Espalier Books is missing or was changed. Reinstall Espalier Books.")
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = ["--output", destination.path, epub.url.path]
        process.environment = [:]
        process.currentDirectoryURL = destination.deletingLastPathComponent()
        process.standardInput = FileHandle.nullDevice
        // What it says is for programmers.
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw EspalierError.conversionFailed("a part of Espalier Books couldn’t start. Try again, or reinstall Espalier Books.")
        }

        let deadline = Date(timeIntervalSinceNow: timeout)
        while process.isRunning {
            if Task.isCancelled || Date() > deadline {
                process.terminate()
                process.waitUntilExit()
                try? FileManager.default.removeItem(at: destination)
                throw Task.isCancelled ? EspalierError.cancelled : EspalierError.conversionFailed("it took too long.")
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard process.terminationStatus == 0 else {
            try? FileManager.default.removeItem(at: destination)
            throw EspalierError.conversionFailed(nil)
        }
        do {
            guard try EPUB(url: destination).metadata == epub.metadata else {
                throw EspalierError.conversionFailed("the result lost some of its book information.")
            }
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

extension Digest {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
