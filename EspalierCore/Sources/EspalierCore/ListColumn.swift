import SwiftUI

/// The columns of the list, and how narrow they can get. Together they fit in the narrowest list, also beside a scroll bar that's
/// always shown.
public enum ListColumn: CaseIterable, Sendable {
    case title, author, series, status

    var least: CGFloat {
        switch self {
        case .title: 150
        case .author, .series: 80
        case .status: 90
        }
    }
}

extension TableColumn {
    /// Asks for no more than the least. macOS shares out what's left, but if the columns ask for more than there is, the list opens
    /// scrolled to the right.
    public func width(_ column: ListColumn) -> TableColumn<RowValue, Sort, Content, Label> { width(min: column.least, ideal: column.least) }
}
