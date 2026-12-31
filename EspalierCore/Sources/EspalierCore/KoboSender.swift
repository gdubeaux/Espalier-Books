import CryptoKit
import Foundation

/// Copies finished files into the "Espalier" folder of a Kobo. Blocks, so call it off the main thread.
///
/// It only ever removes its own temporary file. A book is replaced only when `replacing` is true. It stays with the Kobo that was
/// connected when it was made, even if another one gets the same path, and it doesn't start a book while there is a second Kobo.
public struct KoboSender: Sendable {
    private static let chunkSize = 1 << 20
    /// Space to leave free, because the Kobo needs some for its own database.
    private static let reserve: Int64 = 4 << 20

    public let kobo: Kobo
    private let connection: KoboConnection?
    private let scan: @Sendable () -> [Kobo.Finding]
    /// Runs between the copy and the check. Tests use it to damage the copy.
    var copied: @Sendable () throws -> Void = {}

    /// `scan` is `Kobo.scan`, except in tests.
    public init(kobo: Kobo, scan: @escaping @Sendable () -> [Kobo.Finding]) {
        self.kobo = kobo
        self.scan = scan
        connection = KoboConnection(to: kobo.volume)
    }

    /// `progress` gets the number of bytes copied so far. If it throws, the copy stops and is cleaned up.
    public func send(_ file: URL, to place: BookPlace, replacing: Bool = false,
                     progress: (Int64) throws -> Void = { _ in }) throws {
        try send(file, as: place.name, insteadOf: place.existing, replacing: replacing, progress: progress)
    }

    /// `old` is the book's file until now, if it has one. Unless it has the same name, it's removed at the end.
    func send(_ file: URL, as name: String, insteadOf old: String? = nil, replacing: Bool = false,
              progress: (Int64) throws -> Void = { _ in }) throws {
        precondition(!name.contains("/"))
        guard let connection, connection.isOpen, let mount = Kobo.mountID(of: kobo.volume),
              Kobo.isDirectory(kobo.volume.appending(path: ".kobo")) else { throw EspalierError.koboDisconnected }
        try ConnectedKobos(scan()).checkForOthers(.severalKobos)
        let folder = kobo.booksFolder
        let target = folder.appending(path: name)
        do {
            try prepare(folder)
            for name in Set([name, old ?? name]) where Self.exists(folder.appending(path: name)) {
                guard replacing else { throw EspalierError.alreadyExists(name) }
                guard Self.isRegularFile(folder.appending(path: name)) else {
                    throw EspalierError.fileProblem("“\(name)” on the Kobo is a folder, so it can’t be replaced.")
                }
            }
            let size = Int64(try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
            let available = Kobo.freeSpace(of: kobo.volume) ?? 0
            guard available >= size + Self.reserve else { throw EspalierError.koboFull(needed: size, available: available) }

            let temporary = folder.appending(path: ".espalier-\(UUID().uuidString).part")
            do {
                let hash = try copy(file, to: temporary, progress: progress)
                try copied()
                try verify(temporary, size: size, hash: hash)
                if !replacing, Self.exists(target) { throw EspalierError.alreadyExists(name) }
                guard Kobo.mountID(of: kobo.volume) == mount else { throw EspalierError.koboDisconnected }
                let hadSidecar = Self.exists(Self.sidecar(of: target))
                guard rename(temporary.path, target.path) == 0 else { throw POSIXError.current }
                unlink(Self.sidecar(of: temporary).path)
                if !hadSidecar { unlink(Self.sidecar(of: target).path) }
                if let old, old != name { unlink(folder.appending(path: old).path) }
                Self.flush(folder: folder)
            } catch {
                // If the Kobo is gone, the next send removes the leftover instead.
                unlink(temporary.path)
                unlink(Self.sidecar(of: temporary).path)
                throw error
            }
        } catch {
            throw explain(error, mount: mount, size: (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
    }

    // MARK: Steps

    private func prepare(_ folder: URL) throws {
        if !Kobo.isDirectory(folder) {
            let sidecar = Self.sidecar(of: folder)
            let hadSidecar = Self.exists(sidecar)
            guard mkdir(folder.path, 0o755) == 0 else {
                if errno == EEXIST { throw EspalierError.fileProblem("The Kobo has a file called “\(Kobo.folderName)” where the folder should go.") }
                throw POSIXError.current
            }
            if !hadSidecar { unlink(sidecar.path) }
        }
        // Leftovers from a copy that was cut off. The name can only be one of ours.
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        where name.wholeMatch(of: /(\._)?\.espalier-[0-9A-F]{8}(-[0-9A-F]{4}){3}-[0-9A-F]{12}\.part/) != nil {
            unlink(folder.appending(path: name).path)
        }
    }

    private func copy(_ file: URL, to temporary: URL, progress: (Int64) throws -> Void) throws -> SHA256.Digest {
        let input = try FileHandle(forReadingFrom: file)
        defer { try? input.close() }
        let output = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o644)
        guard output >= 0 else { throw POSIXError.current }
        defer { close(output) }

        var hash = SHA256()
        var written: Int64 = 0
        while let chunk = try input.read(upToCount: Self.chunkSize), !chunk.isEmpty {
            hash.update(data: chunk)
            try chunk.withUnsafeBytes { buffer in
                var offset = 0
                while offset < buffer.count {
                    let count = write(output, buffer.baseAddress! + offset, buffer.count - offset)
                    if count < 0 && errno == EINTR { continue }
                    guard count > 0 else { throw POSIXError.current }
                    offset += count
                }
            }
            written += Int64(chunk.count)
            try progress(written)
        }
        if fcntl(output, F_FULLFSYNC) != 0 {
            guard fsync(output) == 0 else { throw POSIXError.current }
        }
        return hash.finalize()
    }

    /// Reads the copy back from the device, not from the Mac's cache.
    private func verify(_ copy: URL, size: Int64, hash: SHA256.Digest) throws {
        let handle = try FileHandle.readingFromDrive(copy)
        defer { try? handle.close() }
        var actual = SHA256()
        var count: Int64 = 0
        while let chunk = try handle.read(upToCount: Self.chunkSize), !chunk.isEmpty {
            actual.update(data: chunk)
            count += Int64(chunk.count)
        }
        guard count == size, actual.finalize() == hash else { throw EspalierError.verificationFailed }
    }

    private func explain(_ error: Error, mount: [Int32], size: Int) -> Error {
        if error is EspalierError || error is CancellationError { return error }
        guard Kobo.mountID(of: kobo.volume) == mount else { return EspalierError.koboDisconnected }
        let code = (error as? POSIXError)?.code
            ?? ((error as NSError).userInfo[NSUnderlyingErrorKey] as? NSError).flatMap { POSIXErrorCode(rawValue: Int32($0.code)) }
        switch code {
        case .ENOSPC: return EspalierError.koboFull(needed: Int64(size), available: Kobo.freeSpace(of: kobo.volume) ?? 0)
        case .EROFS: return EspalierError.koboReadOnly
        case .EPERM, .EACCES: return EspalierError.accessDenied(kobo.name)
        case .ENXIO, .EIO, .ENODEV, .EBADF: return EspalierError.koboDisconnected
        default: return EspalierError.fileProblem("This book couldn’t be copied to the Kobo. Try again.")
        }
    }

    // MARK: Small helpers

    static func exists(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0
    }

    static func isRegularFile(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFREG
    }

    /// The "._" file macOS may add next to a file on FAT32.
    static func sidecar(of url: URL) -> URL {
        url.deletingLastPathComponent().appending(path: "._" + url.lastPathComponent)
    }

    private static func flush(folder: URL) {
        let descriptor = open(folder.path, O_RDONLY)
        guard descriptor >= 0 else { return }
        fsync(descriptor)
        close(descriptor)
    }
}
