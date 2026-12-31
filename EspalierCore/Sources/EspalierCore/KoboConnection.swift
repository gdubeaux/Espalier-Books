import Foundation

/// One connection of a Kobo, from plugging it in to unplugging it.
///
/// A Kobo that is unplugged and comes straight back gets the same path and the same numbers from macOS, so those can't tell.
/// An open folder can: it stops working for good the moment its drive goes away.
final class KoboConnection: Sendable {
    private let folder: Int32

    init?(to volume: URL) {
        folder = open(volume.path, O_RDONLY | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0, Kobo.mountID(of: volume) != nil else { return nil }
    }

    deinit { if folder >= 0 { close(folder) } }

    var isOpen: Bool {
        var info = stat()
        return fstat(folder, &info) == 0
    }

    func check() throws { guard isOpen else { throw EspalierError.koboDisconnected } }

    /// Whether the Kobo is gone, or goes within this time. Reading fails first, and macOS takes a moment to notice why.
    func isLost(within seconds: Double) -> Bool {
        let end = Date.now + seconds
        while isOpen {
            guard Date.now < end else { return false }
            usleep(100_000)
        }
        return true
    }
}

/// The Kobo's drive didn't read or write what it was asked to. An unplugged Kobo also looks like this at first.
struct DriveError: LocalizedError {
    var errorDescription: String? { "Espalier Books couldn’t read or change the Kobo’s library." }
}

extension FileHandle {
    /// Opens a file to read what the drive itself holds. macOS otherwise answers from memory, where a file that was just
    /// written looks fine even if the drive didn't keep it.
    static func readingFromDrive(_ url: URL) throws -> FileHandle {
        let descriptor = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError.current }
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        var info = stat()
        guard fstat(descriptor, &info) == 0, fcntl(descriptor, F_NOCACHE, 1) == 0 else { throw POSIXError.current }
        let size = Int(info.st_size)
        guard size > 0 else { return file }
        guard let memory = mmap(nil, size, PROT_READ, MAP_SHARED, descriptor, 0), memory != MAP_FAILED else { throw POSIXError.current }
        defer { munmap(memory, size) }
        guard msync(memory, size, MS_SYNC | MS_INVALIDATE) == 0 else { throw POSIXError.current }
        return file
    }
}

extension POSIXError {
    static var current: POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
}
