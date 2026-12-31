import EspalierCore
import SwiftUI

struct MainView: View {
    @Bindable var library: Library
    @State private var isDropTarget = false
    @State private var inspectorWidth = InspectorWidth()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Columns(width: inspectorWidth, showsFields: showsInspector) {
            Group {
                if library.books.isEmpty {
                    ContentUnavailableView {
                        VStack(spacing: 16) {
                            FrameDrawing()
                            Text("Drop EPUB books here.")
                                .font(.title.bold()).foregroundStyle(.primary)
                                .accessibilityAddTraits(.isHeader)
                        }
                    } description: {
                        Text("Edit their titles, authors, series and covers, then copy them to your Kobo. You can connect it later.")
                    } actions: {
                        Button("Open…") { library.showOpenPanel() }
                    }
                } else {
                    BookTable(library: library)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 320, maxHeight: .infinity)
            .overlay {
                if isDropTarget {
                    RoundedRectangle(cornerRadius: 8).strokeBorder(.tint, lineWidth: 3).padding(4).allowsHitTesting(false)
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                library.add(urls)
                return !urls.isEmpty
            } isTargeted: { isDropTarget = $0 }
            .safeAreaInset(edge: .bottom, spacing: 0) { MessageBar(library: library) }
        } edge: { window in
            InspectorEdge(width: $inspectorWidth, window: window)
        } fields: {
            InspectorView(library: library)
        }
        .containerBackground(Color(.paper), for: .window)
        // The paper goes on behind the toolbar. The list scrolls under it.
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .sheet(item: $library.lookup) { LookupSheet(library: library, lookup: $0) }
        .toolbar { toolbar }
        .navigationSubtitle(subtitle)
        .closingQuits()
        .onChange(of: library.standingMessage) { _, text in
            if let text { AccessibilityNotification.Announcement(text).post() }
        }
        .onChange(of: library.helpRequest) { openWindow(id: HelpView.window) }
    }

    private var subtitle: Text {
        func count(spoken: Bool) -> String {
            Labels.count(selected: library.selectedBooks.count, of: library.books.count, spoken: spoken) ?? ""
        }
        return Text(count(spoken: false)).accessibilityLabel(count(spoken: true))
    }

    /// Without books, the inspector would only be a second empty view.
    private var showsInspector: Bool { library.showsInspector && !library.books.isEmpty }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Open", systemImage: "plus") { library.showOpenPanel() }
                .help("Open EPUB books (⌘O)")
        }
        ToolbarItem { KoboStatus(library: library).padding(.horizontal, 8) }
        if library.kobo != nil {
            ToolbarItem {
                Button("Eject", systemImage: "eject") { library.eject() }
                    .disabled(!library.canEject)
                    .help("Eject the Kobo (⌘E)")
            }
        }
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button { library.startLookup() } label: {
                Label("Look Up", systemImage: "magnifyingglass").labelStyle(.titleAndIcon)
            }
            .disabled(!library.canLookUp)
            .help("Find series online (⌘L)")
        }
        ToolbarItem {
            Menu("Save a Copy", systemImage: "square.and.arrow.down") {
                Button("As EPUB…") { library.saveCopies(as: .epub) }
                Button("As KEPUB…") { library.saveCopies(as: .kepub) }
            }
            .disabled(!library.canSave)
            .help("Save a copy with your edits")
        }
        ToolbarItem {
            Button { library.copyToKobo() } label: {
                Label("Copy to Kobo", systemImage: "paperplane").labelStyle(.titleAndIcon)
            }
            .buttonStyle(CopyButtonStyle())
            .disabled(!library.canCopy)
            .help(Labels.copy(library.targets.count, hasKobo: library.kobo != nil, hasSeveralKobos: library.connected.request != nil))
        }
        // It has a shape of its own.
        .sharedBackgroundVisibility(.hidden)
        // If there's no room for all of them, another button goes into the menu.
        .visibilityPriority(.high)
        ToolbarSpacer(.fixed)
        ToolbarItem {
            Button("Inspector", systemImage: "sidebar.trailing") { library.showsInspector.toggle() }
                .disabled(library.books.isEmpty)
                .help("Show or hide the inspector (⌥⌘I)")
        }
    }
}

/// The one orange thing in the app. Its text is dark in every appearance, because white on orange is hard to read, and the system's
/// own prominent button chooses the color of its text by itself.
private struct CopyButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(.medium)
            .foregroundStyle(isEnabled ? AnyShapeStyle(Color(.copyInk)) : AnyShapeStyle(.secondary))
            .padding(.horizontal, 14)
            // As high as the buttons beside it.
            .frame(minHeight: 36)
            .background(isEnabled ? AnyShapeStyle(Color(.copyFill)) : AnyShapeStyle(.quaternary), in: .capsule)
            .brightness(configuration.isPressed ? -0.08 : 0)
            .contentShape([.interaction, .focusEffect], .capsule)
    }
}

private struct KoboStatus: View {
    let library: Library

    var body: some View {
        if let kobo = library.ejecting {
            Text("Ejecting…")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Labels.Spoken.ejecting(kobo.name))
        } else if let kobo = library.kobo {
            let space = kobo.freeSpace.formatted(.byteCount(style: .file))
            HStack(spacing: 6) {
                Image(systemName: "cable.connector")
                VStack(alignment: .leading, spacing: 0) {
                    Text(kobo.name).font(.callout).lineLimit(1)
                    Text("\(space) free").font(.caption).foregroundStyle(.secondary)
                }
            }
            .help(kobo.firmware.map { "Kobo software \($0)" } ?? "Kobo connected")
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Labels.Spoken.kobo(kobo.name, space: space))
        } else if let request = library.connected.request {
            Text("\(library.connected.all.count) Kobos")
                .foregroundStyle(.secondary)
                .help(request)
                .accessibilityLabel(Labels.Spoken.kobos(library.connected.all.count))
        } else if let drive = library.connected.blockedDrive {
            Text("Can’t read “\(drive)”")
                .foregroundStyle(.secondary)
                .accessibilityLabel(Labels.Spoken.blocked(drive))
        } else {
            Label("No Kobo", systemImage: "cable.connector.slash").labelStyle(.titleAndIcon)
                .foregroundStyle(.secondary)
                .help("Connect your Kobo over USB and tap Connect on its screen")
                .accessibilityLabel(Labels.Spoken.noKobo)
        }
    }
}

/// One item for each Kobo, when there is more than one.
struct EjectMenu: View {
    let library: Library
    let title: String

    var body: some View {
        Menu(title) {
            ForEach(library.connected.all) { kobo in
                Button(library.connected.label(of: kobo)) { library.eject(kobo) }
            }
        }
        .disabled(library.ejecting != nil || library.activity != nil)
    }
}

/// Progress, results and problems, at the bottom of the window. Hidden when there's nothing to say.
private struct MessageBar: View {
    let library: Library

    var body: some View {
        if let activity = library.activity {
            bar {
                ProgressView().controlSize(.small)
                Text(activity.text)
                Spacer()
                if activity.canStop { Button("Stop") { library.stop() }.controlSize(.small) }
            }
        } else if let drive = library.connected.blockedDrive {
            bar {
                Image(systemName: "lock.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(Labels.blocked(drive))
                Spacer()
                Button("Open Settings") { library.openPrivacySettings() }.controlSize(.small)
            }
        } else if let notice = library.notice {
            bar {
                switch notice {
                case .info(let text):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green).accessibilityHidden(true)
                    Text(text)
                case .problem(let text):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(.redMark)).accessibilityHidden(true)
                    Text(text)
                }
                Spacer()
                Button("Dismiss", systemImage: "xmark") { library.notice = nil }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
        } else if let request = library.connected.request {
            bar {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(.redMark)).accessibilityHidden(true)
                Text(request)
                Spacer()
                EjectMenu(library: library, title: "Eject").controlSize(.small).fixedSize()
            }
        } else if library.renamedCount > 0, library.kobo != nil {
            bar {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Color(.redMark)).accessibilityHidden(true)
                Text(Labels.renamed(library.renamedCount))
                Spacer()
                Button("Fix") { library.addSeriesToKobo() }.controlSize(.small)
                    .help("Gives the books their names back, and adds any missing series to the Kobo’s library")
            }
        } else if library.offersSeries {
            bar {
                Image(systemName: "books.vertical.fill").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(Labels.seriesOffer)
                Spacer()
                Button("Add Series") { library.addSeriesToKobo() }.controlSize(.small)
                    .help("Backs up the Kobo’s library first, then fills in only the series")
            }
        }
    }

    private func bar(@ViewBuilder content: () -> some View) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8, content: content)
                .font(.callout)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
        }
        .background(Color(.paper))
    }
}
