/// The panel a view is at, as the controls over the board say it.
public struct PanelPlace: Equatable, Sendable {
    /// The panel's label, or "Panel 2" for a panel with none.
    public let name: String
    /// "2 of 6", or "of 6" when the name says the number.
    public let count: String
    public let hasPrevious: Bool
    public let hasNext: Bool

    /// The panel labelled `label` at `position`, from 0 in board order, of a board with `total` panels.
    public init(label: String?, position: Int, total: Int) {
        name = label ?? "Panel \(position + 1)"
        count = label == nil ? "of \(total)" : "\(position + 1) of \(total)"
        hasPrevious = position > 0
        hasNext = position + 1 < total
    }
}
