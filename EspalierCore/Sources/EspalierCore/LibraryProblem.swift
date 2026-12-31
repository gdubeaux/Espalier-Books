import AppKit

/// Adding series stopped. Says what happened to the Kobo's library and what to do next.
public struct LibraryProblem: LocalizedError, Equatable, Sendable {
    let title: String
    let detail: String
    /// The backup from just before the change, if anything may have been written.
    let backup: KoboBackup?
    /// The newest backup from an earlier change, if this library is damaged. Some don't say which Kobo they are from.
    var earlier: URL?

    /// What the button for backups shows in Finder.
    private var shown: URL? { backup?.folder ?? earlier }

    public var errorDescription: String? { "\(title) \(detail)" }

    public enum Answer: Sendable { case ok, showBackups, goBack }

    /// Shows the message. If there's a backup, a second button shows it in Finder, and a third one asks how to go back to it.
    @MainActor public func show() -> Answer {
        switch alert().runModal() {
        case .alertSecondButtonReturn:
            if let shown { NSWorkspace.shared.activateFileViewerSelecting([shown]) }
            return .showBackups
        case .alertThirdButtonReturn: return .goBack
        default: return .ok
        }
    }

    @MainActor func alert() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        let ok = alert.addButton(withTitle: "OK")
        if shown != nil {
            alert.addButton(withTitle: "Show Kobo Backups in Finder")
            alert.addButton(withTitle: "How to Go Back")
        }
        // OK already has Return, and a button has only one key. So an unseen button passes Esc on to it.
        let escape = NSButton(title: "", target: ok, action: #selector(NSButton.performClick(_:)))
        escape.keyEquivalent = "\u{1B}"
        escape.frame = .zero
        escape.isTransparent = true
        escape.setAccessibilityElement(false)
        alert.layout()
        alert.window.contentView?.addSubview(escape)
        return alert
    }
}

extension LibraryProblem {
    private static let menuItem = "choose Add Series to Kobo Library in the Books menu"

    private static func isOnThisMac(_ backup: KoboBackup) -> String {
        "The backup Espalier Books made just before the change is on this Mac: “\(backup.kobo)”, \(backup.time)."
    }

    private static func plain(_ reason: Error) -> String {
        if reason is EspalierError || EspalierError.isDiskFull(reason) { return reason.plainReason }
        return reason is DriveError ? reason.plainReason : "Something went wrong, and Espalier Books can’t say what."
    }

    // MARK: Unplugged

    static let unpluggedBeforeWriting = LibraryProblem(
        title: "The Kobo was unplugged before its library was changed.",
        detail: "Nothing was written to the library. Connect the Kobo, then \(menuItem).",
        backup: nil)

    static func unpluggedWhileWriting(_ backup: KoboBackup) -> LibraryProblem {
        LibraryProblem(title: "The Kobo was unplugged while its library was being changed.", detail: """
            The series may or may not have been added. The library is probably fine, but Espalier Books can’t check it until you \
            reconnect the Kobo. \(isOnThisMac(backup))

            Look at your books on the Kobo. If they’re all there, connect it and \(menuItem). Espalier Books checks the library before \
            it changes anything. If books are missing, go back to the backup.
            """, backup: backup)
    }

    static func unpluggedBeforeCheck(_ backup: KoboBackup) -> LibraryProblem {
        LibraryProblem(title: "The Kobo was unplugged before its library was checked.", detail: """
            The series were written, but Espalier Books couldn’t read them back. \(isOnThisMac(backup))

            Look at your books on the Kobo. If they’re all there, connect it and \(menuItem) to check the series. \
            If books are missing, go back to the backup.
            """, backup: backup)
    }

    // MARK: Still connected

    /// `search` looks for this Kobo's backups on this Mac. Only a damaged library needs one.
    static func nothingChanged(_ reason: Error?, search: () -> BackupFolders.Search = { .init(newest: nil, unreadable: []) }) -> LibraryProblem {
        let title = "The series couldn’t be added.", detail = "The Kobo’s library wasn’t changed."
        guard reason as? EspalierError == .koboLibraryDamaged else {
            return LibraryProblem(title: title, detail: detail + (reason.map { " " + plain($0) } ?? ""), backup: nil)
        }
        let found = search()
        let next = if found.newest != nil {
            """
            There’s a backup of a Kobo’s library on this Mac. If it’s from this Kobo, you may be able to go back to it. To see the \
            steps, choose How to Go Back.
            """
        } else if !found.unreadable.isEmpty, case .problem(let text)? = found.notice {
            text
        } else {
            BackupFolders.Search.noneFromThisKobo
        }
        return LibraryProblem(title: title, detail: "\(detail) It looks damaged. \(next)", backup: nil, earlier: found.newest)
    }

    /// The change is there, but something went wrong after it.
    static func unfinished(_ backup: KoboBackup, _ reason: Error) -> LibraryProblem {
        LibraryProblem(title: "The series were added, but the Kobo couldn’t finish saving its library.", detail: """
            \(plain(reason)) Keep the Kobo connected, and make some room on it if it’s full. Then \(menuItem) again. \
            Espalier Books checks the library first. \(isOnThisMac(backup))
            """, backup: backup)
    }

    /// Only the check failed, for example because the Mac's disk is full.
    static func unchecked(_ reason: Error) -> LibraryProblem {
        LibraryProblem(title: "Espalier Books couldn’t check the Kobo’s library.", detail: """
            The series may have been added. \(plain(reason)) Keep the Kobo connected, and \(menuItem) again.
            """, backup: nil)
    }

    static func mismatch(_ backup: KoboBackup) -> LibraryProblem {
        LibraryProblem(title: "The Kobo’s library didn’t read back as expected.", detail: """
            Keep the Kobo connected, and go back to the backup. \(isOnThisMac(backup))
            """, backup: backup)
    }
}
