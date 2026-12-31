import EspalierCore
import SwiftUI

/// The guide in the Help menu. It's part of the app, so it also works without a connection.
struct HelpView: View {
    static let window = "help"

    let library: Library
    private let guide = Guide(backups: Library.backups.path)

    var body: some View {
        VStack(spacing: 0) {
            // Keeps the text from scrolling on behind the title bar, where it would run over the title.
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        // The space above is part of each section, so it's also there after going to one.
                        ForEach(guide.sections) { section($0).padding(.top, 24).id($0.id) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding([.horizontal, .bottom], 24)
                }
                .onChange(of: library.helpRequest, initial: true) {
                    guard let request = library.helpRequest else { return }
                    // The window may only just be opening.
                    Task { reader.scrollTo(request.section, anchor: .top) }
                }
                .scrollsWithKeys()
            }
        }
        .textSelection(.enabled)
        .frame(minWidth: 420, idealWidth: 560, minHeight: 320, idealHeight: 640)
        .containerBackground(Color(.paper), for: .window)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .closingLeavesOthers()
    }

    private func section(_ section: Guide.Section) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(section.title).font(.title2.bold()).accessibilityAddTraits(.isHeader)
            if let text = section.before { paragraph(text) }
            ForEach(Array(section.steps.enumerated()), id: \.offset) { index, step in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1).").monospacedDigit().frame(minWidth: 18, alignment: .trailing)
                    paragraph(step)
                }
                .accessibilityElement(children: .combine)
            }
            if let text = section.after { paragraph(text) }
        }
    }

    private func paragraph(_ text: String) -> some View {
        Text(LocalizedStringKey(text)).fixedSize(horizontal: false, vertical: true)
    }
}
