import TackCore

/// Keys in Select after a held press, an editor and the sheet row have had their turn.
public enum MarkKeys {
    public enum Holder: Sendable {
        case board(BoardFocus.Holder)
        case objects(MarkList, focus: MarkID?)
    }

    public enum Action: Equatable, Sendable {
        case pass, ignore, clear
        case edit(MarkID), delete(MarkID), nudge(MarkID, FlipDirection)
        case focus(MarkID), select(MarkID), returnToCanvas
    }

    /// Focus in Objects can move without selecting a mark or changing the board.
    public static func action(for key: BoardKey, holder: Holder, selected: MarkID?) -> Action {
        switch key {
        case .undo, .redo: return .pass
        default: break
        }
        switch holder {
        case .objects(let list, let focus):
            switch key {
            case .escape: return .returnToCanvas
            case .editMark: return selected.map(Action.edit) ?? .ignore
            case .arrow(let direction, _):
                let step: MarkList.Direction
                switch direction {
                case .up: step = .up
                case .down: step = .down
                case .left, .right: return .ignore
                }
                return list.next(from: focus, toward: step).map(Action.focus) ?? .ignore
            case .space, .return, .delete:
                guard let focus, list.rows.contains(where: { $0.id == focus }) else { return .ignore }
                if key == .delete { return focus == selected ? .delete(focus) : .ignore }
                return key == .space ? .select(focus) : .edit(focus)
            default: return .ignore
            }
        case .board(let owner):
            guard let selected, owner != .text else { return .pass }
            switch key {
            case .editMark: return .edit(selected)
            case .moveBefore, .moveToSheet, .repackRound, .roundFromSelection, .selectRound, .movePicture, .returnToGrid,
                 .scalePicture, .cropPicture, .arrange, .adjust: return .ignore
            default: break
            }
            guard owner == .canvas else { return .pass }
            switch key {
            case .escape: return .clear
            case .return: return .edit(selected)
            case .space: return .ignore
            case .delete: return .delete(selected)
            case .arrow(let direction, _): return .nudge(selected, direction)
            default: return .pass
            }
        }
    }
}
