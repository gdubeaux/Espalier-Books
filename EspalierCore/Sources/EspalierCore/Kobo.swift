import Foundation

/// A mounted Kobo: a volume with a `.kobo` folder at its root.
public struct Kobo: Equatable, Sendable, Identifiable {
    public let volume: URL
    public let name: String
    public let freeSpace: Int64
    /// From `.kobo/version`, one of two files in `.kobo` that Espalier reads. The other is in `KoboLibrary`.
    public let firmware: String?
    let serialEnding: String?

    /// The folder on the Kobo for the books Espalier copies. A Kobo knows a book by its path, so with another name here, each book
    /// is a new one to it.
    public static let folderName = "Espalier"

    public var id: URL { volume }
    var booksFolder: URL { volume.appending(path: Self.folderName, directoryHint: .isDirectory) }

    public enum Finding: Equatable, Sendable {
        case kobo(Kobo)
        /// A removable drive that macOS doesn't let Espalier look at. It may or may not be a Kobo.
        case accessDenied(name: String)
    }

    /// Looks at every mounted volume except the startup disk, internal disks, network drives and drives in a Mac format.
    public static func scan() -> [Finding] { scan(FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys) ?? []) }

    private static let keys: [URLResourceKey] = [.volumeIsLocalKey, .volumeIsInternalKey, .volumeIsRootFileSystemKey]

    static func scan(_ volumes: [URL]) -> [Finding] {
        volumes.compactMap { volume in
            let values = try? volume.resourceValues(forKeys: Set(keys))
            guard values?.volumeIsRootFileSystem != true, values?.volumeIsLocal != false,
                  values?.volumeIsInternal != true, !isInMacFormat(volume)
            else { return nil }
            return inspect(volume)
        }
    }

    /// Checks one volume.
    public static func inspect(_ volume: URL) -> Finding? {
        let name = (try? volume.resourceValues(forKeys: [.volumeNameKey]))?.volumeName ?? volume.lastPathComponent
        guard let folder = opendir(volume.path) else {
            return errno == EPERM || errno == EACCES ? .accessDenied(name: name) : nil
        }
        closedir(folder)
        guard isDirectory(volume.appending(path: ".kobo")), let space = freeSpace(of: volume) else { return nil }
        return .kobo(Kobo(volume: volume, name: name, freeSpace: space, firmware: firmware(of: volume), serialEnding: serialEnding(of: volume)))
    }

    /// Unmounts and ejects with the normal macOS call. Returning without an error means it's safe to unplug.
    /// Another program may look at a drive for a moment, so a busy one gets a few tries.
    public func eject() async throws {
        for triesLeft in (0...3).reversed() {
            do {
                try await FileManager.default.unmountVolume(at: volume, options: [.allPartitionsAndEjectDisk, .withoutUI])
                return
            } catch {
                let isBusy = (error as NSError).userInfo[NSFileManagerUnmountDissentingProcessIdentifierErrorKey] != nil
                guard isBusy else { throw EspalierError.ejectFailed("Wait a moment, then try again.") }
                guard triesLeft > 0 else { throw EspalierError.ejectFailed("Another app is using it. Close that app and try again.") }
                try await Task.sleep(for: .seconds(1))
            }
        }
    }

    // MARK: Facts about the volume

    /// The volume mounted at exactly this path, or `nil` if there isn't one.
    static func mountID(of volume: URL) -> [Int32]? {
        var info = statfs()
        guard statfs(volume.path, &info) == 0 else { return nil }
        let mountPoint = withUnsafeBytes(of: info.f_mntonname) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        guard let real = realpath(volume.path, nil) else { return nil }
        defer { free(real) }
        guard mountPoint == String(cString: real) else { return nil }
        return [info.f_fsid.val.0, info.f_fsid.val.1]
    }

    /// A Kobo can't read these, so its drive never has one of them. Time Machine drives always do, and macOS keeps apps out of
    /// those: without this, each would look like a Kobo that macOS blocks. Asking for the format needs no permission. If it's any other
    /// or can't be told, the drive still counts as one that may be a Kobo.
    private static func isInMacFormat(_ volume: URL) -> Bool {
        var info = statfs()
        guard statfs(volume.path, &info) == 0 else { return false }
        return ["apfs", "hfs"].contains(withUnsafeBytes(of: info.f_fstypename) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) })
    }

    static func freeSpace(of volume: URL) -> Int64? {
        var info = statfs()
        guard statfs(volume.path, &info) == 0 else { return nil }
        return Int64(info.f_bavail) * Int64(info.f_bsize)
    }

    static func isDirectory(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.path, &info) == 0 && info.st_mode & S_IFMT == S_IFDIR
    }

    static func firmware(of volume: URL) -> String? {
        let fields = versionFields(of: volume)
        guard fields.count > 2, fields[2].wholeMatch(of: /\d+(\.\d+)+/) != nil else { return nil }
        return fields[2]
    }

    /// The last four characters of the serial number, to tell Kobos with the same name apart. The rest is never kept, and these
    /// never leave the Mac.
    static func serialEnding(of volume: URL) -> String? {
        guard let serial = versionFields(of: volume).first, serial.wholeMatch(of: /[A-Za-z0-9]{8,}/) != nil else { return nil }
        return String(serial.suffix(4))
    }

    /// What `.kobo/version` says: serial number, kernel, software version, …
    private static func versionFields(of volume: URL) -> [String] {
        guard let file = try? FileHandle(forReadingFrom: volume.appending(path: ".kobo/version")) else { return [] }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: 1024) else { return [] }
        return String(decoding: data, as: UTF8.self).split(separator: ",", omittingEmptySubsequences: false).map(String.init)
    }
}
