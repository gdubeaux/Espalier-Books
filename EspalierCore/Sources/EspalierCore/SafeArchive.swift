import Foundation
import ZIPFoundation

/// Limits that no real book reaches, but a hostile file might.
public struct ArchiveLimits: Sendable {
    public var maxEntries = 10_000
    public var maxEntrySize: UInt64 = 256 << 20
    public var maxTotalSize: UInt64 = 2 << 30
    /// Above `ratioFloor` bytes, an archive may not expand more than this many times.
    public var maxRatio: UInt64 = 150
    public var ratioFloor: UInt64 = 50 << 20

    public init() {}
}

/// Read access to an untrusted zip. The whole directory is checked before any entry is unpacked,
/// and unpacked bytes are counted against the declared size.
final class SafeArchive {
    struct Item {
        let path: String
        let entry: Entry
        var isDirectory: Bool { entry.type == .directory }
        var size: UInt64 { entry.uncompressedSize }
    }

    let items: [Item]
    private let archive: Archive
    private let index: [String: Int]

    init(url: URL, limits: ArchiveLimits = ArchiveLimits()) throws {
        let directory = try CentralDirectory(url: url)
        do {
            archive = try Archive(url: url, accessMode: .read)
        } catch {
            throw EspalierError.damaged("its zip structure can’t be read.")
        }
        guard directory.records.count <= limits.maxEntries else {
            throw EspalierError.unsafe("it holds too many files.")
        }

        var items: [Item] = []
        var index: [String: Int] = [:]
        var total: UInt64 = 0
        var records = directory.records.makeIterator()
        for entry in archive {
            guard let record = records.next() else { break }
            if record.isEncrypted { throw EspalierError.drm("an encrypted zip") }
            // Many tools write UTF-8 names without setting the flag for it.
            let path = String(validating: record.name, as: UTF8.self) ?? entry.path
            try Self.check(path: path)
            guard entry.type != .symlink else { throw EspalierError.unsafe("it contains a symbolic link.") }
            guard index[path] == nil else { throw EspalierError.unsafe("it contains two files with the same name.") }
            guard entry.uncompressedSize <= limits.maxEntrySize else {
                throw EspalierError.unsafe("one of its files is far too large.")
            }
            total += entry.uncompressedSize
            index[path] = items.count
            items.append(Item(path: path, entry: entry))
        }
        guard items.count == directory.records.count else {
            throw EspalierError.damaged("its list of files is incomplete.")
        }
        guard total <= limits.maxTotalSize,
              total <= limits.ratioFloor || total / max(directory.fileSize, 1) <= limits.maxRatio
        else { throw EspalierError.unsafe("it would unpack to an enormous size.") }

        self.items = items
        self.index = index
    }

    func contains(_ path: String) -> Bool { index[path] != nil }

    func item(_ path: String) -> Item? { index[path].map { items[$0] } }

    func read(_ path: String, limit: UInt64 = .max) throws -> Data {
        guard let item = item(path) else { throw EspalierError.damaged("“\(path)” is missing.") }
        return try read(item, limit: limit)
    }

    func read(_ item: Item, limit: UInt64 = .max) throws -> Data {
        guard !item.isDirectory else { return Data() }
        guard item.size <= limit else { throw EspalierError.unsafe("“\(item.path)” is far too large.") }
        let expected = Int(item.size)
        var data = Data()
        do {
            let checksum = try archive.extract(item.entry) { chunk in
                // The declared size is only a claim, so stop as soon as it is exceeded.
                guard data.count + chunk.count <= expected else {
                    throw EspalierError.unsafe("“\(item.path)” is larger than it claims.")
                }
                data.append(chunk)
            }
            guard data.count == expected, checksum == item.entry.checksum else {
                throw EspalierError.damaged("“\(item.path)” is corrupt.")
            }
        } catch let error as EspalierError {
            throw error
        } catch {
            throw EspalierError.damaged("“\(item.path)” can’t be unpacked.")
        }
        return data
    }

    private static func check(path: String) throws {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let isDrive = path.utf8.count >= 2 && path.utf8.dropFirst().first == UInt8(ascii: ":")
        guard !path.isEmpty, path.utf8.count <= 1024, !path.hasPrefix("/"), !path.contains("\\"),
              !isDrive, !parts.contains(".."),
              !path.unicodeScalars.contains(where: { $0.value < 0x20 })
        else { throw EspalierError.unsafe("it contains a file path that points outside the book.") }
    }
}

/// The few facts ZIPFoundation doesn't expose: the raw names, the encryption flag and the number of entries.
private struct CentralDirectory {
    struct Record {
        let name: [UInt8]
        let isEncrypted: Bool
    }

    /// The list of files, up to the end of the zip. No real book comes close.
    private static let maxSize = 64 << 20

    let records: [Record]
    let fileSize: UInt64

    /// Only reads the parts it needs. Mapping the file into memory would crash the app if it's on a Kobo that gets unplugged.
    init(url: URL) throws {
        let start: Data, tail: Data, file: FileHandle
        do {
            file = try FileHandle(forReadingFrom: url)
            fileSize = try file.seekToEnd()
            start = try file.read(2, from: 0)
            tail = try file.read(22 + 0xFFFF, from: fileSize - min(fileSize, 22 + 0xFFFF))
        } catch {
            throw EspalierError.unreadable
        }
        defer { try? file.close() }
        guard tail.count >= 22, start == Data([0x50, 0x4B]) else { throw EspalierError.notAnEPUB }

        var data = tail
        func number(_ offset: Int, _ length: Int) -> Int {
            (0..<length).reduce(0) { $0 | Int(data[offset + $1]) << (8 * $1) }
        }
        guard let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: { number($0, 4) == 0x0605_4B50 })
        else { throw EspalierError.damaged("the end of the file is missing.") }

        let count = number(end + 10, 2), first = number(end + 16, 4)
        guard count != 0xFFFF, first != 0xFFFF_FFFF else {
            throw EspalierError.unsafe("it is far larger than a normal book.")
        }
        guard Int(fileSize) - first <= Self.maxSize else { throw EspalierError.unsafe("it holds too many files.") }
        do { data = try file.read(Self.maxSize, from: UInt64(first)) } catch {
            throw EspalierError.unreadable
        }
        var offset = 0
        var records: [Record] = []
        for _ in 0..<count {
            guard offset + 46 <= data.count, number(offset, 4) == 0x0201_4B50 else {
                throw EspalierError.damaged("its list of files is incomplete.")
            }
            let nameLength = number(offset + 28, 2)
            guard offset + 46 + nameLength <= data.count else {
                throw EspalierError.damaged("its list of files is incomplete.")
            }
            records.append(Record(name: Array(data[(offset + 46)..<(offset + 46 + nameLength)]),
                                  isEncrypted: number(offset + 8, 2) & 1 != 0))
            offset += 46 + nameLength + number(offset + 30, 2) + number(offset + 32, 2)
        }
        self.records = records
    }
}

private extension FileHandle {
    /// Up to `count` bytes, fewer at the end of the file.
    func read(_ count: Int, from offset: UInt64) throws -> Data {
        try seek(toOffset: offset)
        return try read(upToCount: count) ?? Data()
    }
}

/// Writes a new EPUB zip: `mimetype` first and stored, then everything else in the order it is added.
final class EPUBWriter {
    private let archive: Archive

    init(url: URL) throws {
        archive = try Archive(url: url, accessMode: .create)
        try add("mimetype", data: Data("application/epub+zip".utf8), compressed: false, date: nil)
    }

    func add(_ path: String, data: Data, compressed: Bool, date: Date?, isDirectory: Bool = false) throws {
        try archive.addEntry(with: path, type: isDirectory ? .directory : .file,
                             uncompressedSize: Int64(data.count),
                             modificationDate: date ?? Date(),
                             compressionMethod: compressed ? .deflate : .none,
                             bufferSize: 1 << 16) { position, size in
            let start = data.startIndex + Int(position)
            return data.subdata(in: start..<min(start + size, data.endIndex))
        }
    }
}
