import TackCore

/// Which sheet the keyboard is on in the open row of sheets at a window's bottom edge while the row has it, and not a cell of
/// the row: once the cell that had it was scrolled out of sight, or went with its sheet. The keys go on from that sheet then,
/// whichever sheet the window shows.
public struct RowFocus: Sendable {
    /// A key the row takes while it has the keyboard.
    public enum Key: Hashable, Sendable {
        /// An arrow, which goes this many cells on.
        case step(Int)
        case `return`, space
    }

    /// What a key asks for. The cell of the sheet is scrolled into view and has the keyboard first.
    public enum Request: Hashable, Sendable {
        /// That alone.
        case focus(SheetID)
        /// Shows the sheet in the window.
        case choose(SheetID)
        /// Has the name of the sheet typed.
        case edit(SheetID)
    }

    /// The sheet the row has the keyboard for; nil while a cell has it itself, and while nothing in the row does.
    public private(set) var sheet: SheetID?

    public init() {}

    /// Whether nothing of `cell` shows in `visible`. Of a row that is not laid out yet nothing is known.
    public static func isOutOfSight(_ cell: ViewRect, in visible: ViewRect) -> Bool {
        guard cell.width > 0, cell.height > 0, visible.width > 0, visible.height > 0 else { return false }
        return cell.maxX <= visible.x || cell.x >= visible.maxX || cell.maxY <= visible.y || cell.y >= visible.maxY
    }

    /// Where the row, which is `length` long and shows `visible` now, is scrolled to for `part` of it to show: no further than that
    /// takes, and from its start on when it is wider than what shows.
    public static func offset(showing part: ViewRect, visible: ViewRect, length: Double) -> Double {
        let needed = min(part.x, max(visible.x, part.maxX - visible.width))
        return min(max(0, needed), max(0, length - visible.width))
    }

    /// What shows of the row is `visible` now, and the cell of `focused`, which has the keyboard, is at `cell`. True when the row
    /// is to take the keyboard for it.
    public mutating func follow(_ focused: SheetID, at cell: ViewRect, visible: ViewRect) -> Bool {
        guard sheet == nil, Self.isOutOfSight(cell, in: visible) else { return false }
        sheet = focused
        return true
    }

    /// The row shows `tabs` from now on, and the cell of `focused` has the keyboard, or none of its cells. True when the sheet that
    /// had it is gone: the row is to have it for the one shown then.
    public mutating func read(_ tabs: [SheetTab], focused: SheetID?) -> Bool {
        guard let had = sheet ?? focused, !tabs.contains(where: { $0.id == had }), let shown = tabs.first(where: \.isShown)
        else { return false }
        sheet = shown.id
        return true
    }

    /// The keyboard went from the row to something else.
    public mutating func leave() {
        sheet = nil
    }

    /// What `key` asks for among `tabs`; nil while the row has the keyboard for none of them.
    public func request(for key: Key, in tabs: [SheetTab]) -> Request? {
        guard let index = tabs.firstIndex(where: { $0.id == sheet }) else { return nil }
        let tab = tabs[index]
        return switch key {
        case .step(let step): .focus(tabs.indices.contains(index + step) ? tabs[index + step].id : tab.id)
        case .return where tab.isShown: .edit(tab.id)
        case .return, .space: .choose(tab.id)
        }
    }

    /// What assistive technology calls the sheet the row has the keyboard for, with its place among `tabs`; nil when it has it for
    /// none of them. `isInSight` says whether something of the sheet's cell shows.
    public func words(in tabs: [SheetTab], isInSight: Bool) -> String? {
        guard let index = tabs.firstIndex(where: { $0.id == sheet }) else { return nil }
        return "\(tabs[index].name), \(index + 1) of \(tabs.count)" + (isInSight ? "" : ", offscreen")
    }
}
