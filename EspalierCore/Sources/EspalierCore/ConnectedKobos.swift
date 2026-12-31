/// The Kobos that are connected. Espalier only writes if there is exactly one, so nothing ends up on the wrong one.
public struct ConnectedKobos: Equatable, Sendable {
    public private(set) var all: [Kobo] = []
    /// A removable drive that macOS keeps Espalier out of. Only without a Kobo, because then it may be one.
    public private(set) var blockedDrive: String?

    public init(_ findings: [Kobo.Finding] = []) {
        for finding in findings {
            switch finding {
            case .kobo(let kobo): all.append(kobo)
            case .accessDenied(let name): blockedDrive = blockedDrive ?? name
            }
        }
        if !all.isEmpty { blockedDrive = nil }
    }

    /// The Kobo to write to, or `nil` if there is none or more than one.
    public var only: Kobo? { all.count == 1 ? all[0] : nil }

    /// What to ask for while there is more than one.
    public var request: String? {
        all.count > 1 ? "More than one Kobo is connected, so Espalier Books writes to none of them. Eject all but the one you want to use." : nil
    }

    /// Its name, and the end of its serial number if another one has the same name. Many do.
    public func label(of kobo: Kobo) -> String {
        guard all.count(where: { $0.name == kobo.name }) > 1, let ending = kobo.serialEnding else { return "“\(kobo.name)”" }
        return "“\(kobo.name)” (serial number ends in \(ending))"
    }

    /// Whether there is a Kobo that wasn't there before.
    public func hasNew(since old: ConnectedKobos) -> Bool {
        all.contains { kobo in !old.all.contains { $0.volume == kobo.volume } }
    }

    public mutating func remove(_ kobo: Kobo) { all.removeAll { $0.volume == kobo.volume } }

    /// `problem` says what wasn't done because of it.
    func checkForOthers(_ problem: EspalierError) throws { guard all.count < 2 else { throw problem } }
}
