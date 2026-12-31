import EspalierCore
import SwiftUI

struct BookTable: View {
    @Bindable var library: Library
    @FocusState private var isFocused: Bool

    var body: some View {
        ScrollViewReader { proxy in
            table.focused($isFocused).onChange(of: library.revealed, initial: true) { _, id in
                guard let id else { return }
                // So that ⌘A, ⌫ and the arrow keys work right after adding books.
                isFocused = true
                proxy.scrollTo(id, anchor: .center)
                library.revealed = nil
            }
        }
    }

    private var table: some View {
        Table(library.books, selection: $library.selection, sortOrder: $library.order) {
            TableColumn("Title", sortUsing: ListOrder(.title)) { book in
                HStack(spacing: 10) {
                    CoverThumbnail(image: book.thumbnail).frame(width: 30, height: 44)
                    Text(book.title).lineLimit(2)
                }
                .padding(.vertical, 2)
            }
            .width(.title)
            TableColumn("Author", sortUsing: ListOrder(.author)) { book in
                Text(book.metadata.authors).lineLimit(2).foregroundStyle(.secondary)
            }
            .width(.author)
            TableColumn("Series", sortUsing: ListOrder(.series)) { book in
                let details = book.metadata
                Text(details.seriesNumber.isEmpty ? details.series : "\(details.series)\u{00A0}·\u{00A0}\(details.seriesNumber)")
                    .lineLimit(2).foregroundStyle(.secondary)
                    .accessibilityLabel(Labels.Spoken.series(details.series, details.seriesNumber))
            }
            .width(.series)
            TableColumn("Status") { StatusCell(shows: $0.status.label(hasUnusedEdits: $0.hasUnusedEdits)) }
                .width(.status)
        }
        .alternatingRowBackgrounds(.disabled)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: Book.ID.self) { ids in
            if !ids.isEmpty {
                Button("Look Up Series Online…") {
                    library.selection = ids
                    library.startLookup()
                }
                .disabled(!library.canLookUp)
                Button("Clean Up Authors") {
                    library.selection = ids
                    library.cleanUpAuthors()
                }
                .disabled(!library.canLookUp)
                Button("Show Original in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting(library.books.filter { ids.contains($0.id) }.map(\.original))
                }
                Button("Remove from List") { library.remove(ids) }
                    .disabled(!library.canRemove)
            }
        }
        .onDeleteCommand { library.remove(library.selection) }
    }
}

struct CoverThumbnail: View {
    let image: NSImage?

    var body: some View {
        if let image {
            Image(nsImage: image)
                .resizable()
                .scaledToFit()
                .clipShape(.rect(cornerRadius: 3))
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 3)
                .fill(.quaternary)
                .overlay { Image(systemName: "book.closed").foregroundStyle(.secondary) }
                .aspectRatio(2 / 3, contentMode: .fit)
                .accessibilityHidden(true)
        }
    }
}

private struct StatusCell: View {
    let shows: BookStatus.Label
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        switch shows {
        case .nothing: EmptyView()
        case .edited: label("Edited", "pencil", .secondary)
        case .work(let status): work(status)
        }
    }

    @ViewBuilder private func work(_ status: BookStatus) -> some View {
        switch status {
        case .opening: Text("Opening…").foregroundStyle(.secondary)
        case .ready: EmptyView()
        case .converting: Text("Converting…")
        case .copying(let fraction):
            ProgressView(value: min(fraction, 1)) { Text("Copying…").font(.callout) }
                // The system's blue can't be seen on the blue of a selected row.
                .tint(prominence == .increased ? Color.white : nil)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Labels.Spoken.copying(fraction))
        case .copied: label("Copied", "checkmark.circle.fill", .green)
        case .failed(let reason):
            VStack(alignment: .leading, spacing: 1) {
                label("Failed", "exclamationmark.triangle.fill", Color(.redMark))
                Text(reason).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            .help(reason)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Labels.Spoken.failed(reason))
        }
    }

    /// Only the symbol has a color, so the text stays readable. On the blue of a selected row, the symbol has the color of the text.
    private func label(_ text: String, _ symbol: String, _ color: Color) -> some View {
        Label {
            Text(text)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(prominence == .increased ? AnyShapeStyle(.primary) : AnyShapeStyle(color))
                .accessibilityHidden(true)
        }
    }
}
