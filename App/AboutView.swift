import EspalierCore
import SwiftUI

/// The app's About window, with every license text.
struct AboutView: View {
    static let window = "about"

    private let app = AppInfo(.main)
    @State private var shown: License?

    var body: some View {
        VStack(spacing: 16) {
            VStack(spacing: 6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().frame(width: 96, height: 96)
                    .accessibilityHidden(true)
                Text(app.name).font(.title.bold()).accessibilityAddTraits(.isHeader)
                Text(app.versionText).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("Named after fruit trees trained to grow flat, one branch at a time.")
                // Narrow enough to break after the comma.
                .frame(maxWidth: 276)
            VStack(spacing: 6) {
                Text(AppInfo.copyright)
                Button("MIT License") { shown = .own }
                Link(AppInfo.page.replacing("https://", with: ""), destination: URL(string: AppInfo.page)!)
            }
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                Text("Acknowledgments").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(License.others) { license in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        entry(license.name, license.note)
                        Button("License") { shown = license }
                            .controlSize(.small)
                            .accessibilityLabel("License of \(license.name)")
                    }
                }
                entry("Wikidata", "Its data is free for any use (CC0).")
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(24)
        .frame(width: 400)
        .containerBackground(Color(.paper), for: .window)
        .sheet(item: $shown) { LicenseSheet(license: $0) }
        .closingLeavesOthers()
    }

    private func entry(_ name: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name)
            if let note { Text(note).font(.callout).foregroundStyle(.secondary) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct LicenseSheet: View {
    let license: License
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(license.name).font(.headline).accessibilityAddTraits(.isHeader).padding(16)
            Divider()
            ScrollView {
                Text(license.text(in: .main) ?? "")
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            .scrollsWithKeys()
            Divider()
            // Return and Esc both close it.
            Button("Done") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(16)
        }
        .frame(width: 560, height: 480)
        .presentationBackground(Color(.sheet))
        .onExitCommand { dismiss() }
    }
}
