import TackCore

/// A mark or a picture of the sheet shown, as Show Objects lists it.
public enum SheetObject: Hashable, Sendable {
    case mark(MarkID)
    case picture(PanelID)
}

/// Show Objects on one sheet: its marks, and under them the pictures that others cover all or in part, which a press on the board may
/// not reach. Both begin with the frontmost.
public struct ObjectList: Sendable {
    public struct Picture: Equatable, Sendable {
        public let id: PanelID
        /// Its place in reading order, and its label.
        public let name: String
        /// How much of it shows.
        public let detail: String
        public let selected: Bool

        public var accessibilityLabel: String { "\(name), \(detail)" + (selected ? ", selected" : "") }
    }

    /// What a key does in the list.
    public enum Action: Equatable, Sendable {
        /// What it does for the row of a mark, or for no row.
        case mark(MarkKeys.Action)
        case focus(SheetObject)
        case select(PanelID), rename(PanelID), delete(PanelID)
    }

    public let marks: MarkList
    public let pictures: [Picture]

    /// `layout` is that of `sheet`.
    public init(_ sheet: BoardSheet, in layout: BoardLayout, selection: BoardSelection) {
        marks = MarkList(sheet, selected: selection.mark)
        guard layout.hasPictureEdits else {
            pictures = []
            return
        }
        let (exposure, selected) = (layout.exposure, Set(selection.pictures))
        let names = Dictionary(uniqueKeysWithValues: layout.placements.enumerated().map { ($1.panel.id, $1.panel.spokenPlace(at: $0)) })
        pictures = layout.paintOrder.reversed().compactMap { frame in
            // The layout has a place and its regions for every picture it paints.
            guard let detail = exposure[frame.id]!.image.obscuration else { return nil }
            return Picture(id: frame.id, name: names[frame.id]!, detail: detail, selected: selected.contains(frame.id))
        }
    }

    public var rows: [SheetObject] { marks.rows.map { .mark($0.id) } + pictures.map { .picture($0.id) } }

    /// What `key` does while the keyboard is at `focus`. Up and Down go on from the marks to the pictures and stop at both ends.
    public func action(for key: BoardKey, focus: SheetObject?) -> Action {
        if case .arrow(let direction, _) = key, direction == .up || direction == .down {
            let rows = rows
            guard let index = rows.firstIndex(where: { $0 == focus }) else {
                return (direction == .up ? rows.last : rows.first).map(Action.focus) ?? .mark(.ignore)
            }
            return .focus(rows[max(0, min(index + (direction == .up ? -1 : 1), rows.count - 1))])
        }
        let selected = marks.rows.first { $0.selected }?.id
        guard case .picture(let id) = focus, let picture = pictures.first(where: { $0.id == id }) else {
            let mark: MarkID? = if case .mark(let id) = focus { id } else { nil }
            return .mark(MarkKeys.action(for: key, holder: .objects(marks, focus: mark), selected: selected))
        }
        switch key {
        case .space: return .select(id)
        case .return: return .rename(id)
        case .delete where picture.selected: return .delete(id)
        case .escape, .undo, .redo: return .mark(MarkKeys.action(for: key, holder: .objects(marks, focus: nil), selected: selected))
        default: return .mark(.ignore)
        }
    }

    /// The row of `object` in `updated`, or the one that is to take its place once it is gone.
    public func survivor(of object: SheetObject, in updated: ObjectList) -> SheetObject? {
        let rows = rows
        guard marks.sheet == updated.marks.sheet, let index = rows.firstIndex(of: object) else { return nil }
        let present = Set(updated.rows)
        return rows[index...].first(where: present.contains) ?? rows[..<index].last(where: present.contains)
    }
}

extension ExposedRegion {
    /// How much of a picture others cover, in words; nil when none does.
    var obscuration: String? {
        switch self {
        case .hidden: "obscured"
        case .pieces: "partly obscured"
        case .whole: nil
        }
    }
}
