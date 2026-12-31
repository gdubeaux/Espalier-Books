import EspalierCore
import SwiftUI
import UniformTypeIdentifiers

struct InspectorView: View {
    let library: Library

    var body: some View {
        let selected = library.selectedBooks
        let books = selected.filter { $0.epub != nil }
        Group {
            if books.isEmpty {
                if let book = selected.first, case .failed(let reason) = book.status {
                    ContentUnavailableView("Can’t Open This Book", systemImage: "exclamationmark.triangle",
                                           description: Text(reason))
                } else {
                    ContentUnavailableView("No Selection", systemImage: "sidebar.trailing",
                                           description: Text("Select a book to edit it, or several with ⌘-click or ⌘A to edit them together."))
                }
            } else {
                let warning = warning(about: books)
                Form {
                    if books.count == 1 {
                        SingleBookFields(library: library, book: books[0])
                    } else {
                        SeveralBooksFields(library: library, books: books)
                    }
                }
                .formStyle(.grouped)
                .scrollContentBackground(.hidden)
                .contentMargins([.horizontal, .top], -10, for: .scrollContent)
                // Fields must not carry typed text over to another selection.
                .id(books.map(\.id))
                .disabled(library.activity != nil)
                .safeAreaInset(edge: .top, spacing: 0) {
                    WarningPlace(text: warning)
                        .background(warning == nil ? Color.clear : Color(.paper))
                        .allowsHitTesting(warning != nil)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.paper))
    }

    private func warning(about books: [Book]) -> String? {
        if let problem = books.lazy.compactMap(\.problem).first { return problem }
        if books.count == 1, case .failed(let reason) = books[0].status { return reason }
        return nil
    }
}

/// The line between the list and the fields. Dragging it makes the fields wider or narrower.
struct InspectorEdge: View {
    @Binding var width: InspectorWidth
    let window: CGFloat
    /// The width when dragging began.
    @State private var start: CGFloat?
    /// macOS sets it back, also if it cancels the drag.
    @GestureState private var isDragging = false

    var body: some View {
        Divider()
            .ignoresSafeArea()
            .overlay {
                Color.clear.frame(width: 9).contentShape(.rect)
                    .pointerStyle(.columnResize)
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .updating($isDragging) { _, isDragging, _ in isDragging = true }
                        .onChanged { drag in
                            let from = start ?? width.shown(in: window)
                            start = from
                            width.set(from - drag.translation.width, in: window)
                        })
                    .onChange(of: isDragging) { if !isDragging { start = nil } }
                    .accessibilityElement()
                    .accessibilityLabel(Labels.Spoken.inspectorWidth)
                    .accessibilityValue(Labels.Spoken.points(Int(width.shown(in: window))))
                    .accessibilityAdjustableAction { width.step(wider: $0 == .increment, in: window) }
            }
            // Above both neighbors, or they would take half of the place to grab it.
            .zIndex(1)
    }
}

/// As small and as gray as macOS shows titles in an inspector.
private struct SectionTitle: View {
    let text: String
    var isFirst = false

    var body: some View { Text(text).font(.subheadline.bold()).foregroundStyle(.secondary).padding(.top, isFirst ? -4 : -14) }
}

/// Always there, above the fields and not between them. If a warning comes or goes inside the form, the form makes its rows again,
/// and the field you are typing in loses the cursor. It's as high as three lines, and only a longer warning makes it higher.
/// Without a warning, the fields scroll through it.
private struct WarningPlace: View {
    let text: String?

    var body: some View {
        ZStack(alignment: .topLeading) {
            Text(verbatim: " \n \n ")
                .frame(maxWidth: .infinity)
                .hidden()
            if let text {
                Label {
                    Text(text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } icon: {
                    // Only the mark is red. Red text is hard to read.
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(.redMark)).accessibilityHidden(true)
                }
            }
        }
        .font(.callout)
        .padding(.horizontal, 20)
        .padding(.top, 10)
    }
}

private struct SingleBookFields: View {
    let library: Library
    let book: Book

    var body: some View {
        Section { CoverWell(book: book) }
        Section {
            field("Title", \.title, \.title)
            field("Authors", \.authors, \.authors, prompt: "First Author & Second Author")
            field("Author Sort", \.authorSort, \.authorSort, prompt: "Last, First")
            CleanUpAuthorsButton(library: library)
        }
        Section {
            field("Series", \.series, \.series)
            field("Number", \.seriesNumber, \.seriesNumber)
            if !book.metadata.seriesNumber.isEmpty { SeriesInTitleToggle() }
        }
        Section {
            field("Language", \.language, \.language, prompt: "en")
            field("Publisher", \.publisher, \.publisher)
        }
        Section {
            TextEditor(text: binding(\.description, \.description))
                .font(.body)
                .scrollContentBackground(.hidden)
                .frame(height: 130)
                .accessibilityLabel("Description")
        } header: {
            SectionTitle(text: "Description")
        }
        if !book.edit.isEmpty {
            Section { Button("Discard Edits") { library.discardEdits(of: [book]) } }
        }
    }

    private func field(_ label: String, _ edit: WritableKeyPath<MetadataEdit, String?>,
                       _ value: KeyPath<BookMetadata, String>, prompt: String = "None") -> some View {
        TextField(label, text: binding(edit, value), prompt: Text(prompt))
    }

    private func binding(_ edit: WritableKeyPath<MetadataEdit, String?>,
                         _ value: KeyPath<BookMetadata, String>) -> Binding<String> {
        Binding {
            book.edit[keyPath: edit] ?? book.metadata[keyPath: value]
        } set: { new in
            book.set(edit, value, to: new)
        }
    }
}

private struct SeveralBooksFields: View {
    let library: Library
    let books: [Book]

    var body: some View {
        Section {
            field("Authors", \.authors, \.authors)
            CleanUpAuthorsButton(library: library)
            field("Series", \.series, \.series)
            field("Language", \.language, \.language)
            field("Publisher", \.publisher, \.publisher)
        } header: {
            SectionTitle(text: "Edit \(books.count) Books Together", isFirst: true)
        } footer: {
            Text("Only the fields you change are written.").foregroundStyle(.secondary)
        }
        seriesOrder
        if books.contains(where: { !$0.edit.isEmpty }) {
            Section { Button("Discard Edits") { library.discardEdits(of: books) } }
        }
    }

    private var seriesOrder: some View {
        Section {
            let haveSeries = books.allSatisfy { !$0.metadata.series.isEmpty }
            ForEach(books) { book in
                TextField(book.title, text: Binding {
                    book.edit.seriesNumber ?? book.metadata.seriesNumber
                } set: {
                    book.set(\.seriesNumber, \.seriesNumber, to: $0)
                }, prompt: Text("No."))
                .accessibilityLabel(Labels.Spoken.seriesNumber(of: book.title))
            }
            .disabled(!haveSeries)
            HStack {
                Button("Number 1–\(books.count)") { library.number(books) }
                    .help("Number the books in the order of the list")
                    // Counting on across two series would spoil both.
                    .disabled(Set(books.map(\.metadata.series)).count > 1)
                Button("Sort List") { library.order = [ListOrder(.series)] }
                    .help("Sort the list by series and number")
            }
            .disabled(!haveSeries)
            SeriesInTitleToggle()
        } header: {
            SectionTitle(text: "Series Order")
        } footer: {
            if books.contains(where: \.metadata.series.isEmpty) {
                Text("Give the books a series above to number them, or use Look Up.").foregroundStyle(.secondary)
            }
        }
    }

    private func field(_ label: String, _ edit: WritableKeyPath<MetadataEdit, String?>,
                       _ value: KeyPath<BookMetadata, String>) -> some View {
        let shared = shared(edit, value)
        return TextField(label, text: Binding {
            shared ?? ""
        } set: { new in
            guard new != shared ?? "" else { return }
            let originals = Set(books.compactMap { $0.epub?.metadata[keyPath: value] })
            for book in books {
                // Emptying a field that started with different values gives each book its own value back.
                let isUntouched = new == book.epub?.metadata[keyPath: value] || (new.isEmpty && originals.count > 1)
                book.edit[keyPath: edit] = isUntouched ? nil : new
            }
        }, prompt: Text(shared == nil ? "Multiple Values" : "None"))
    }

    /// The value all books have in common, or `nil` if they differ.
    private func shared(_ edit: WritableKeyPath<MetadataEdit, String?>, _ value: KeyPath<BookMetadata, String>) -> String? {
        let values = Set(books.map { $0.edit[keyPath: edit] ?? $0.metadata[keyPath: value] })
        return values.count == 1 ? values.first : nil
    }
}

private struct CleanUpAuthorsButton: View {
    let library: Library

    var body: some View {
        Button("Clean Up Authors") { library.cleanUpAuthors() }
            .help("Write names as “Dan Simmons”, with one spelling for each author (⇧⌘L)")
    }
}

/// For a Kobo that ignores the series of sideloaded books and can only sort them by title.
struct SeriesInTitleToggle: View {
    @AppStorage(Library.seriesInTitleKey) private var isOn = false

    var body: some View {
        Toggle(isOn: $isOn) {
            Text("Start titles with the series on the Kobo")
            Text("Such as “Oz 01 – The Wonderful Wizard of Oz”, so sorting by title keeps the order. Not needed if you add the series to the Kobo’s library.")
        }
    }
}

private struct CoverWell: View {
    let book: Book
    @State private var isDropTarget = false
    @State private var isChoosing = false
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 8) {
            CoverThumbnail(image: book.thumbnail)
                .frame(height: 170)
                .overlay {
                    if isDropTarget { RoundedRectangle(cornerRadius: 3).strokeBorder(.tint, lineWidth: 3) }
                }
                .accessibilityElement()
                .accessibilityLabel(Labels.Spoken.cover(of: book.title, isThere: book.thumbnail != nil))
            if let problem {
                Label {
                    Text(problem)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(.redMark)).accessibilityHidden(true)
                }
                .font(.caption)
            }
            Button(book.thumbnail == nil ? "Add Cover…" : "Replace Cover…") { isChoosing = true }
                .controlSize(.small)
                .help("Or drop an image on the cover")
        }
        .frame(maxWidth: .infinity)
        .contentShape(.rect)
        .dropDestination(for: DroppedImage.self) { images, _ in
            guard let image = images.first else { return false }
            return use(image.data)
        } isTargeted: { isDropTarget = $0 }
        .fileImporter(isPresented: $isChoosing, allowedContentTypes: [.jpeg, .png, .heic, .webP, .tiff]) { result in
            if case .success(let url) = result { _ = use(try? Data(contentsOf: url)) }
        }
    }

    private func use(_ data: Data?) -> Bool {
        guard let data, CoverImage.thumbnail(from: data, maxSide: 16) != nil else {
            problem = "That isn’t an image Espalier Books can read."
            return false
        }
        problem = nil
        book.edit.cover = data
        return true
    }
}

/// An image dropped as a file or as picture data.
private struct DroppedImage: Transferable {
    let data: Data?

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .image) { DroppedImage(data: $0) }
        ProxyRepresentation { (url: URL) in DroppedImage(data: url.isFileURL ? try? Data(contentsOf: url) : nil) }
    }
}
