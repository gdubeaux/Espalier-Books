import EspalierCore
import Foundation

/// The temporary folder that holds Espalier's working copies.
nonisolated enum Workspace {
    private static let root = Library.workFolders.books

    private static let kepubify = Kepubify(executable: Bundle.main.bundleURL.appending(path: "Contents/Helpers/kepubify"))

    private static func newFolder() throws -> URL {
        let folder = root.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Copies the original and opens the copy.
    @concurrent static func open(_ original: URL) async throws -> EPUB {
        let folder = try newFolder()
        do {
            let copy = folder.appending(path: "book.epub")
            var isFolder: ObjCBool = false
            guard FileManager.default.fileExists(atPath: original.path, isDirectory: &isFolder) else {
                throw EspalierError.fileProblem("The file is no longer there.")
            }
            guard !isFolder.boolValue else { throw EspalierError.notAnEPUB }
            try FileManager.default.copyItem(at: original.resolvingSymlinksInPath(), to: copy)
            return try EPUB(url: copy)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw EspalierError.whileAdding(error)
        }
    }

    /// Applies the edit, converts if needed, and returns the finished file in its own folder.
    @concurrent static func prepare(_ epub: EPUB, edit: MetadataEdit, format: BookFormat) async throws -> URL {
        let folder = try newFolder()
        do {
            let edited = folder.appending(path: "edited.epub")
            try epub.write(applying: edit, to: edited)
            guard format == .kepub else { return edited }
            let converted = folder.appending(path: "converted.kepub.epub")
            try kepubify.convert(EPUB(url: edited), to: converted)
            try FileManager.default.removeItem(at: edited)
            return converted
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    /// Removes the folder of a working copy or finished file.
    static func remove(_ file: URL) {
        try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
    }

    static func removeAll() { try? FileManager.default.removeItem(at: root) }
}
