/// What the bar at the bottom of the window says. It stays until you dismiss it or start something else.
public enum Notice: Equatable, Sendable {
    case info(String)
    case problem(String)

    /// What's still to say once `done` no longer matters, because what it was about is done or undone. A problem stays.
    public static func after(_ done: Notice?, showing notice: Notice?) -> Notice? {
        if case .info = notice, notice == done { nil } else { notice }
    }

    /// What's still to say when a Kobo has just been connected. `settled` is what was said last about ejecting one or connecting it
    /// again: that's done now, and it would hide the offer to add the series. A problem stays, unless it's `request`, which only
    /// asked for this. With two Kobos, the request to eject one comes first.
    public static func afterConnecting(_ notice: Notice?, settled: Notice?, request: Notice? = nil, to kobos: ConnectedKobos) -> Notice? {
        kobos.request != nil || notice == request ? nil : after(settled, showing: notice)
    }
}
