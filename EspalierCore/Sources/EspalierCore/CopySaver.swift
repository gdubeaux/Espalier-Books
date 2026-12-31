import Foundation

public enum CopySaver {
    /// Puts a finished file at `destination`. Never writes over one of the originals.
    public static func save(_ file: URL, to destination: URL, protecting originals: [URL]) throws {
        guard !originals.contains(where: { isSameFile($0, destination) }) else { throw EspalierError.originalFile }
        let manager = FileManager.default
        do {
            // Copy next to the destination first, so a failure never leaves half a book there.
            let folder = try manager.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: destination, create: true)
            defer { try? manager.removeItem(at: folder) }
            let temporary = folder.appending(path: destination.lastPathComponent)
            try manager.copyItem(at: file, to: temporary)
            if manager.fileExists(atPath: destination.path) {
                _ = try manager.replaceItemAt(destination, withItemAt: temporary)
            } else {
                try manager.moveItem(at: temporary, to: destination)
            }
        } catch {
            // It can be any disk, not only this Mac's.
            throw EspalierError.fileProblem(EspalierError.isDiskFull(error) ? "There isn’t enough space for the copy. Make some room, or choose a folder on another disk."
                                                                            : "The copy couldn’t be saved in that folder. Try again, or choose another folder.")
        }
    }

    static func isSameFile(_ first: URL, _ second: URL) -> Bool {
        func identity(_ url: URL) -> [UInt64]? {
            var info = stat()
            return stat(url.path, &info) == 0 ? [UInt64(info.st_ino), UInt64(bitPattern: Int64(info.st_dev))] : nil
        }
        if let first = identity(first), let second = identity(second) { return first == second }
        return first.standardizedFileURL == second.standardizedFileURL
    }
}
