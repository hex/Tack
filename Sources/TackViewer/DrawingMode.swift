import TackCore

/// The drawing tool in one window and who owns the press on its board.
public struct DrawingMode: Sendable {
    /// What the mouse does on the board.
    public enum Choice: Hashable, Sendable {
        case select, note
        case stroke(MarkTool)
    }

    private struct Armed: Sendable {
        /// Nil for a note.
        let tool: MarkTool?
        var target: MarkTarget = .picture
        var kept: BoardSelection.Kept?
    }

    /// A cancelled press still owns the mouse until the button comes up.
    public enum Press: Sendable {
        case free, held, cancelled
    }

    private var armed: Armed?
    public private(set) var pressState: Press = .free

    public init() {}

    public var choice: Choice {
        guard let armed else { return .select }
        return armed.tool.map(Choice.stroke) ?? .note
    }
    /// What draws a stroke; nil for Select and for a note.
    public var tool: MarkTool? { armed?.tool }
    public var target: MarkTarget { armed?.target ?? .picture }

    /// Select gives back the selection on this sheet. Pointing for a pin also starts in Select.
    public mutating func choose(_ tool: MarkTool?, selection: inout BoardSelection) {
        guard pressState == .free, !selection.isPressing else { return }
        guard let tool else {
            if let kept = armed?.kept { selection.restore(kept) }
            armed = nil
            return
        }
        arm(tool, selection: &selection)
    }

    /// Has the next press begin a note.
    public mutating func chooseNote(selection: inout BoardSelection) {
        guard pressState == .free, !selection.isPressing else { return }
        arm(nil, selection: &selection)
    }

    private mutating func arm(_ tool: MarkTool?, selection: inout BoardSelection) {
        armed = Armed(tool: tool, target: target, kept: armed?.kept)
        beginAttempt(selection: &selection)
    }

    public mutating func chooseTarget(_ target: MarkTarget) {
        guard pressState == .free else { return }
        armed?.target = target
    }

    /// Holds the selection out of the way for a stroke or exact entry, including another try after Escape.
    public mutating func beginAttempt(selection: inout BoardSelection) {
        guard armed != nil, pressState == .free, !selection.isPressing, !selection.isEmpty else { return }
        armed?.kept = selection.kept
        selection.clear()
    }

    /// Takes the press before checking where it landed. Even a miss belongs to the tool.
    public mutating func press(clicks: Int, selection: inout BoardSelection) {
        guard armed != nil, pressState == .free, !selection.isPressing else { return }
        guard clicks == 1 else {
            pressState = .cancelled
            return
        }
        beginAttempt(selection: &selection)
        pressState = .held
    }

    /// Gives up the stroke on Escape, loss of focus, a change of placement, a switch request or a cover.
    public mutating func cancelPress(selection: inout BoardSelection) {
        guard pressState == .held else { return }
        pressState = .cancelled
        if let kept = armed?.kept {
            selection.restore(kept)
            armed?.kept = nil
        }
    }

    /// A change of where the pictures lie interrupts the stroke even when its own picture stayed put.
    public mutating func read(_ layout: BoardLayout, replacing previous: BoardLayout, selection: inout BoardSelection) {
        guard pressState == .held else { return }
        if !previous.places(layout) { cancelPress(selection: &selection) }
    }

    /// Only a held press can finish a stroke. A free press belongs to ordinary selection.
    public mutating func release() -> Press {
        defer { pressState = .free }
        return pressState
    }

    /// A stroke written on this sheet leaves the tool ready and the prior selection forgotten.
    public mutating func written() {
        armed?.kept = nil
    }

    /// Another sheet or board starts in Select. A release from the sheet just left still belongs to the tool.
    public mutating func leaveSheet() {
        armed = nil
        if pressState == .held { pressState = .cancelled }
    }

    public enum Command: Equatable, Sendable {
        case key(BoardKey), tab, comments, hidePins
        /// Place Pin for a draft or an Open row. The picture command is key(.placePin).
        case placePinForComment
    }

    public enum Action: Equatable, Sendable {
        /// Leave the command to its usual owner, including its checks for whether it is available.
        case pass
        case ignore, cancelPress, disarm, exact, flip(FlipDirection)
    }

    /// What the drawing tool takes before the board handles a key or the window offers a command.
    public func action(for command: Command, holder: BoardFocus.Holder, isRowOpen: Bool) -> Action {
        if pressState != .free {
            return pressState == .held && command == .key(.escape) ? .cancelPress : .ignore
        }
        guard armed != nil, holder != .text, case .key(let key) = command else { return .pass }
        switch key {
        case .undo, .redo: return .pass
        case .escape: return holder == .canvas && !isRowOpen ? .disarm : .pass
        case .return:
            if case .chip = holder { return .ignore }
            return holder == .canvas ? .exact : .pass
        case .arrow(let direction, _):
            if case .chip = holder { return .ignore }
            return holder == .canvas ? .flip(direction) : .pass
        default: return .ignore
        }
    }
}

extension BoardLayout {
    /// Whether the same pictures lie in the same places in `other` and show the same part the same way round. Their labels do not count.
    func places(_ other: BoardLayout) -> Bool {
        placements.elementsEqual(other.placements) {
            $0.panel.id == $1.panel.id && $0.panel.image == $1.panel.image && $0.roundID == $1.roundID && $0.imageFrame == $1.imageFrame
                && $0.labelFrame == $1.labelFrame && $0.panel.transform == $1.panel.transform
        }
    }
}
