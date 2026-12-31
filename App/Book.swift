import AppKit
import EspalierCore
import Observation

/// One row in the list.
@Observable final class Book: Identifiable {
    let id = UUID()
    /// The file you opened. Espalier only ever reads it.
    let original: URL
    private(set) var epub: EPUB?
    private(set) var thumbnail: NSImage?
    var status = BookStatus.opening

    var edit = MetadataEdit() {
        didSet {
            guard edit != oldValue else { return }
            if epub != nil { status = .ready }
            if edit.cover != oldValue.cover { updateThumbnail() }
        }
    }
    /// The edit that was last copied or saved.
    var usedEdit = MetadataEdit()

    init(original: URL) { self.original = original }

    var hasUnusedEdits: Bool { edit.isUnused(after: usedEdit) }

    /// The metadata with your edits.
    var metadata: BookMetadata { epub.map { edit.applied(to: $0.metadata) } ?? BookMetadata() }

    /// To show. What is written, looked up or put in a file's name comes from `metadata`.
    var title: String { metadata.title.isEmpty ? FileNaming.title(from: original.lastPathComponent) : metadata.title }

    var problem: String? { epub.flatMap { edit.problem(for: $0.metadata) } }

    /// Text fields also report the value they already had, which isn't an edit.
    func set(_ field: WritableKeyPath<MetadataEdit, String?>, _ value: KeyPath<BookMetadata, String>, to new: String) {
        guard let original = epub?.metadata, new != edit[keyPath: field] ?? metadata[keyPath: value] else { return }
        // With other authors, even the old sort name is a choice of its own.
        let isOriginal = new == original[keyPath: value] && !(field == \.authorSort && edit.authors != nil)
        edit[keyPath: field] = isOriginal ? nil : new
    }

    /// Brings in details from a lookup, on top of the edits already made.
    func merge(_ found: MetadataEdit) {
        var new = edit
        if let title = found.title { new.title = title }
        if let authors = found.authors { new.authors = authors }
        if let sort = found.authorSort { new.authorSort = sort }
        if let series = found.series { new.series = series }
        if let number = found.seriesNumber { new.seriesNumber = number }
        if let description = found.description { new.description = description }
        if let cover = found.cover { new.cover = cover }
        edit = new
    }

    func finishOpening(_ epub: EPUB) {
        self.epub = epub
        status = .ready
        updateThumbnail()
    }

    private func updateThumbnail() {
        guard let data = edit.cover ?? epub?.cover else { return thumbnail = nil }
        Task {
            let image = await Self.makeThumbnail(data)
            guard data == edit.cover ?? epub?.cover else { return }
            thumbnail = image.map { NSImage(cgImage: $0, size: .zero) }
        }
    }

    @concurrent private static func makeThumbnail(_ data: Data) async -> CGImage? {
        CoverImage.thumbnail(from: data, maxSide: 600)
    }
}
