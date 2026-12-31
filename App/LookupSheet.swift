import EspalierCore
import SwiftUI

/// Looks books up online, one at a time, and holds what was found until you accept it.
@Observable final class Lookup: Identifiable {
    let books: [Book]
    var list: LookupList

    init(_ books: [Book]) {
        self.books = books
        list = LookupList(books.map(\.metadata))
    }

    func search() async {
        let online = OnlineLookup(app: AppInfo(.main))
        for index in books.indices {
            // Wikidata is free, so Espalier doesn't rush it.
            if index > 0 { try? await Task.sleep(for: .seconds(0.7)) }
            if Task.isCancelled { return }
            list.start(index)
            let result = await Self.find(list.entries[index].book, with: online)
            if Task.isCancelled { return }
            guard list.finish(index, result) else { break }
        }
        list.end()
        AccessibilityNotification.Announcement(list.spokenResult).post()
    }

    @concurrent private static func find(_ book: BookMetadata, with online: OnlineLookup) async -> Result<BookMatch?, any Error> {
        do { return .success(try await online.match(for: book)) } catch { return .failure(error) }
    }

    /// Returns how many books changed.
    func apply() -> Int {
        let ticked = list.ticked
        for index in ticked { books[index].merge(list.edit(for: index)) }
        return ticked.count
    }
}

struct LookupSheet: View {
    let library: Library
    @Bindable var lookup: Lookup
    @FocusState private var focusedRow: Int?

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Look Up Series Online").font(.headline).accessibilityAddTraits(.isHeader)
                Text("To find a book, Espalier Books sends its title, its language and sometimes the first author’s last name to Wikidata. Nothing changes until you add the details.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            Divider()
            rows.frame(minHeight: 80)
            Divider()
            footer.padding(16)
        }
        .frame(minWidth: 620, idealWidth: 700, idealHeight: LookupList.height(for: lookup.books.count))
        .presentationBackground(Color(.sheet))
        .task { await lookup.search() }
    }

    /// Not a `List`: there, Tab doesn't reach the checkboxes. And not a lazy stack, where it would end at the last row on the screen.
    private var rows: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(lookup.books.indices, id: \.self) { index in
                        LookupRow(lookup: lookup, index: index)
                            .padding(.vertical, 4)
                            .overlay(alignment: .top) { if index > 0 { Divider().padding(.leading, LookupRow.textStart) } }
                            .focused($focusedRow, equals: index)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
            }
            .onChange(of: focusedRow) { _, row in if let row { proxy.scrollTo(row) } }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let notice = lookup.list.notice {
                Label(notice, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 16) {
                Text("Add:")
                toggle("Series", .series)
                toggle("Title", .title).help("Replace the title with the one found")
                Spacer()
                Toggle("Replace existing details", isOn: $lookup.list.replaces)
                    .help("Otherwise, a book that already has a series keeps it")
            }
            HStack {
                if lookup.list.isSearching {
                    ProgressView().controlSize(.small)
                    Text("Looked up \(lookup.list.doneCount) of \(lookup.books.count)…").foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .cancel) { library.finishLookup(applying: 0) }
                    .keyboardShortcut(.cancelAction)
                Button(lookup.list.button) { library.finishLookup(applying: lookup.apply()) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(lookup.list.isSearching || lookup.list.ticked.isEmpty)
            }
        }
    }

    private func toggle(_ label: String, _ field: BookMatch.Field) -> some View {
        Toggle(label, isOn: Binding { lookup.list.fields.contains(field) } set: {
            if $0 { lookup.list.fields.insert(field) } else { lookup.list.fields.remove(field) }
        })
    }
}

private struct LookupRow: View {
    /// After the checkbox and the cover.
    static let textStart = 76.0

    let lookup: Lookup
    let index: Int

    private var book: Book { lookup.books[index] }
    private var entry: LookupList.Entry { lookup.list.entries[index] }

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("Add details to \(book.title)", isOn: Binding { lookup.list.isTicked(index) } set: { lookup.list.tick($0, index) })
                .labelsHidden()
                .disabled(!lookup.list.canAdd(index))
            CoverThumbnail(image: book.thumbnail).frame(width: 40, height: 58)
            VStack(alignment: .leading, spacing: 3) {
                Text(book.title).lineLimit(2)
                result
            }
            Spacer(minLength: 0)
            if let summary = lookup.list.summary(for: index) {
                note(summary).multilineTextAlignment(.trailing).frame(maxWidth: 200, alignment: .trailing)
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private var result: some View {
        if let question = entry.match?.question {
            Label(question, systemImage: "questionmark.circle").font(.callout)
        }
        if let text = entry.note { note(text) }
        if let series = entry.match?.series, series.count > 1 {
            Picker("Series", selection: Binding { entry.series } set: { lookup.list.pick($0, for: index) }) {
                ForEach(series, id: \.self) { Text($0.label).tag(Optional($0)) }
            }
            .fixedSize().controlSize(.small)
        } else if let option = entry.match?.series.first {
            note("Series: \(option.label)")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
