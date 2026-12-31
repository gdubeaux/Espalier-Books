/// What is going on with a book in the list.
public enum BookStatus: Equatable, Sendable {
    case opening, ready, converting
    case copying(Double)
    case copied
    case failed(String)

    /// What the Status column says.
    public enum Label: Equatable, Sendable {
        case nothing, edited
        /// Work that goes on, or how it ended.
        case work(BookStatus)
    }

    /// Edits show until they are copied or saved, but not in place of work that goes on or a failure.
    public func label(hasUnusedEdits: Bool) -> Label {
        switch self {
        case .ready: hasUnusedEdits ? .edited : .nothing
        case .copied where hasUnusedEdits: .edited
        case .opening, .converting, .copying, .copied, .failed: .work(self)
        }
    }
}
