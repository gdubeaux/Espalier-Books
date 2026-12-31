import EspalierCore
import SwiftUI

@main
struct EspalierApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("Espalier Books", id: "main") {
            MainView(library: delegate.library)
        }
        .defaultSize(width: 980, height: 600)
        .commands { EspalierCommands(library: delegate.library) }

        Window("Espalier Books Help", id: HelpView.window) {
            HelpView(library: delegate.library)
        }
        .defaultSize(width: 560, height: 640)
        .opensOnlyWhenAsked()

        Window("About Espalier Books", id: AboutView.window) {
            AboutView()
        }
        .windowResizability(.contentSize)
        .opensOnlyWhenAsked()
    }
}

private extension Scene {
    /// For the windows beside the main one. They open only from the menus, and never for a book opened from Finder.
    func opensOnlyWhenAsked() -> some Scene {
        defaultLaunchBehavior(.suppressed)
            .handlesExternalEvents(matching: [])
            .restorationBehavior(.disabled)
            .commandsRemoved()
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let library = Library()

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // For screenshots: open "Espalier Books.app" --args -EspalierDark YES
        if UserDefaults.standard.bool(forKey: "EspalierDark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        #endif
        Task { await Library.removeLeftovers() }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        library.add(urls)
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let edited = library.books.count { $0.hasUnusedEdits }
        let question = Question.quitting(unusedEdits: edited, canStop: library.activity?.canStop)
        // Lets the current copy clean up after itself first, or adding series finish.
        return Quitting.reply(to: question, ask: { $0.ask() }, running: { library.work }, stop: { library.stop() }) { [library] end, quits in
            sender.reply(toApplicationShouldTerminate: quits)
            // Asked again, because macOS may not open a window while the app waits to quit.
            if case .asksForHelp = end { library.showHelp(.goingBack) }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        Workspace.removeAll()
    }
}

struct EspalierCommands: Commands {
    let library: Library
    @AppStorage(Library.seriesInTitleKey) private var seriesInTitle = false
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About Espalier Books") { openWindow(id: AboutView.window) }
        }
        CommandGroup(replacing: .newItem) {
            Button("Open…") { library.showOpenPanel() }
                .keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close") { CloseGuard.close(NSApp.keyWindow ?? NSApp.mainWindow) }
                .keyboardShortcut("w")
            Divider()
            Button("Save a Copy as EPUB…") { library.saveCopies(as: .epub) }
                .keyboardShortcut("s")
                .disabled(!library.canSave)
            Button("Save a Copy as KEPUB…") { library.saveCopies(as: .kepub) }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!library.canSave)
        }
        CommandMenu("Books") {
            Button("Copy to Kobo") { library.copyToKobo() }
                .keyboardShortcut(.return)
                .disabled(!library.canCopy)
            Button("Stop") { library.stop() }
                .keyboardShortcut(".")
                .disabled(library.activity?.canStop != true)
            Divider()
            Button("Look Up Series Online…") { library.startLookup() }
                .keyboardShortcut("l")
                .disabled(!library.canLookUp)
            Button("Clean Up Authors") { library.cleanUpAuthors() }
                .keyboardShortcut("l", modifiers: [.command, .shift])
                .disabled(!library.canLookUp)
            Toggle("Start Titles with the Series on the Kobo", isOn: $seriesInTitle)
            Divider()
            Button("Discard Edits") { library.discardEdits() }
                .disabled(!library.selectedBooks.contains { !$0.edit.isEmpty } || library.activity != nil)
            Button("Remove from List") { library.removeFromMenu() }
                .keyboardShortcut(.delete)
                .disabled(library.selection.isEmpty || !library.canRemove)
            Divider()
            Button("Add Series to Kobo Library") { library.addSeriesToKobo() }
                .disabled(!library.canEject)
            Button("Show Kobo Backups in Finder") { library.showBackups() }
            if library.connected.all.count > 1 {
                EjectMenu(library: library, title: "Eject Kobo")
            } else {
                Button("Eject Kobo") { library.eject() }
                    .keyboardShortcut("e")
                    .disabled(!library.canEject)
            }
        }
        CommandGroup(before: .sidebar) {
            Button(library.showsInspector ? "Hide Inspector" : "Show Inspector") { library.showsInspector.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("Espalier Books Help") { library.showHelp(.copying) }
                .keyboardShortcut("?")
        }
    }
}
