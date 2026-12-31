/// Short texts in the main window that depend on numbers or on what's connected.
public enum Labels {
    /// Under the app's name. `nil` for an empty list.
    public static func count(selected: Int, of total: Int, spoken: Bool = false) -> String? {
        guard total > 0 else { return nil }
        return selected > 0 ? "\(selected) of \(total) \(spoken ? "books " : "")selected" : books(total)
    }

    /// The tooltip of the button that copies.
    public static func copy(_ count: Int, hasKobo: Bool, hasSeveralKobos: Bool) -> String {
        if hasSeveralKobos { return "Eject all but one Kobo first" }
        guard hasKobo else { return "Connect a Kobo first" }
        return count == 1 ? "Copy this book to the Kobo (⌘↩)" : "Copy \(count) books to the Kobo (⌘↩)"
    }

    /// Work on a list of books, or on one thing.
    public static func progress(_ verb: String, _ current: Int, of total: Int) -> String {
        total == 1 ? "\(verb)…" : "\(verb) \(current) of \(total)…"
    }

    /// Next to the button that opens System Settings.
    public static func blocked(_ drive: String) -> String {
        "macOS is keeping Espalier Books out of “\(drive)”. If that’s your Kobo, allow Removable Volumes for Espalier Books in Privacy & Security › Files & Folders."
    }

    /// Next to the button Add Series.
    public static let seriesOffer = "Add the series of the books you copied to the Kobo’s library?"

    /// Next to the button Fix.
    public static func renamed(_ count: Int) -> String {
        count == 1 ? "The Kobo renamed a book, so it doesn’t show it. Fix gives the book its name back and adds series to the Kobo’s library."
                   : "The Kobo renamed \(count) books, so it doesn’t show them. Fix gives them their names back and adds series to the Kobo’s library."
    }
}

/// What VoiceOver reads where the text on the screen is short, or leaves something to a symbol or a place.
extension Labels {
    public enum Spoken {
        public static func kobo(_ name: String, space: String) -> String { "Kobo connected: \(name), \(space) free" }
        public static func kobos(_ count: Int) -> String { "\(count) Kobos connected" }
        public static let noKobo = "No Kobo connected"
        public static func ejecting(_ name: String) -> String { "Ejecting \(name)" }
        public static func blocked(_ drive: String) -> String { "Espalier Books can’t read \(drive)" }

        public static func series(_ name: String, _ number: String) -> String { number.isEmpty ? name : "\(name), number \(number)" }
        public static func seriesNumber(of title: String) -> String { "Series number of \(title)" }
        public static func cover(of title: String, isThere: Bool) -> String { isThere ? "Cover of \(title)" : "No cover" }
        public static func copying(_ fraction: Double) -> String { "Copying, \(Int(min(max(fraction, 0), 1) * 100)) percent" }
        public static func failed(_ reason: String) -> String { "Failed. \(reason)" }
        public static let inspectorWidth = "Inspector width"
        public static func points(_ count: Int) -> String { "\(count) points" }
    }
}
