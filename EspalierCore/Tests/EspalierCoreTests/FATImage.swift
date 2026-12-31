import Foundation

/// Reads the folders of a detached FAT32 image from its raw blocks, because macOS doesn't show the hidden short names.
struct FATImage {
    struct Item { let short: String, long: String, cluster: Int }

    private let data: Data
    private let table: Int, clusters: Int, clusterSize: Int, root: Int

    init(_ image: URL) throws {
        let data = try Data(contentsOf: image, options: .mappedIfSafe)
        let start = Self.number(data, 454, 4) * 512
        let sector = Self.number(data, start + 11, 2)
        self.data = data
        table = start + Self.number(data, start + 14, 2) * sector
        clusterSize = Self.number(data, start + 13, 1) * sector
        clusters = table + Self.number(data, start + 16, 1) * Self.number(data, start + 36, 4) * sector
        root = Self.number(data, start + 44, 4)
    }

    func items(in folder: String) -> [Item] {
        guard let start = items(at: root).first(where: { $0.long == folder }) else { return [] }
        return items(at: start.cluster).filter { !$0.short.hasPrefix(".") }
    }

    private static func number(_ data: Data, _ offset: Int, _ length: Int) -> Int {
        (0..<length).reduce(0) { $0 | Int(data[offset + $1]) << (8 * $1) }
    }

    private func items(at first: Int) -> [Item] {
        var result: [Item] = [], long = "", cluster = first
        while cluster >= 2, cluster < 0x0FFF_FFF8 {
            let start = clusters + (cluster - 2) * clusterSize
            for offset in stride(from: start, to: start + clusterSize, by: 32) {
                let kind = data[offset + 11]
                if data[offset] == 0 { return result }
                if data[offset] == 0xE5 {
                    long = ""
                } else if kind == 0x0F {
                    // A long name is stored in pieces of 13 characters, the last one first.
                    let units = [1, 3, 5, 7, 9, 14, 16, 18, 20, 22, 24, 28, 30].map { UInt16(Self.number(data, offset + $0, 2)) }
                    long = String(decoding: units.prefix { $0 != 0 }, as: UTF16.self) + long
                } else {
                    if kind & 0x08 == 0 {
                        let name = text(offset, 8), ending = text(offset + 8, 3), short = ending.isEmpty ? name : "\(name).\(ending)"
                        result.append(Item(short: short, long: long.isEmpty ? short : long,
                                           cluster: Self.number(data, offset + 20, 2) << 16 | Self.number(data, offset + 26, 2)))
                    }
                    long = ""
                }
            }
            cluster = Self.number(data, table + cluster * 4, 4) & 0x0FFF_FFFF
        }
        return result
    }

    private func text(_ offset: Int, _ length: Int) -> String {
        String(decoding: data[offset..<(offset + length)], as: UTF8.self).trimmingCharacters(in: .whitespaces)
    }
}
