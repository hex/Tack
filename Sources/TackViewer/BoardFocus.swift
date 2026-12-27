import TackCore

/// A key pressed, or a command of the Edit or the Picture menu given, in a board's window.
public enum BoardKey: Hashable, Sendable {
    case escape, `return`, space
    /// `extending` with Shift held.
    case arrow(FlipDirection, extending: Bool)
    case selectAll, paste, delete, undo, redo
    /// Of the Picture menu.
    case renameLabel, selectRound, repackRound, roundFromSelection, commentOnPicture, editMark, placePin, moveBefore, moveToSheet
    case movePicture, returnToGrid, scalePicture, cropPicture
    case arrange(PictureArrangement)
    case adjust(PictureAdjustment)
}

/// How several pictures are lined up or spaced.
public enum PictureArrangement: Hashable, Sendable {
    /// An edge of each image goes to that of the picture that leads.
    case align(PictureFrame.Edge)
    /// The outer two stay, and the gaps between are made alike.
    case distribute(PlaceArrange.Axis)

    /// How many pictures it takes.
    var least: Int {
        switch self {
        case .align: 2
        case .distribute: 3
        }
    }
}

/// What a key or a command does in a board's window.
public enum BoardAction: Hashable, Sendable {
    /// Gives up the press of the button under way.
    case cancelPress
    /// Shuts the open row of sheets.
    case shutRow
    /// Selects nothing, and gives the keyboard to the board.
    case clear
    /// Fills the view with what leads, or goes back.
    case toggleFit
    /// Selects the picture or the round beside the one that leads, or beside `from` when no round is selected.
    case move(FlipDirection, extending: Bool, from: RoundID?)
    /// Moves the view to the cell beside the one in its middle.
    case flip(FlipDirection)
    /// Selects this round, and gives the keyboard to the board.
    case select(RoundID)
    case selectAll
    /// Adds what is on the clipboard to the sheet shown.
    case paste
    /// Selects the round of the picture that leads.
    case selectRound
    /// Gives the round selected, or that of the picture that leads, the columns it is largest with in the window.
    case repack
    /// Has the pictures selected make a round of their own.
    case makeRound
    /// Has the label of this picture or round typed.
    case edit(BoardObject)
    /// Has a comment on this picture typed.
    case comment(PanelID)
    /// Has the person point at a pixel of this picture, and type a comment on that.
    case placePin(PanelID)
    /// Deletes what is selected.
    case delete
    /// Offers the other places of the sheet to move what is selected to.
    case offerPlaces
    /// Offers the other sheets of the board for that.
    case offerSheets
    /// Has the place on the sheet of the picture that leads typed, and the others selected go with it.
    case typePlace
    /// Has the pictures selected lie in their cells again.
    case returnToGrid
    /// Has the scale of the one picture selected typed.
    case typeScale
    /// Has the part of the one picture selected chosen that shows.
    case crop
    /// Lines the pictures selected up, or spaces them.
    case arrange(PictureArrangement)
    /// Has the pictures selected show another way.
    case adjust(PictureAdjustment)
    /// Takes back the last edit, or makes the one taken back last again.
    case step(HistoryStep)
}

/// Who has the keyboard in a board's window, and what lies over its board: what decides whether a key or a command is the
/// board's, and what it does there. Keys come to the board from other controls too, which hand on those they do not take:
/// of these the board has only the arrows that move the view.
public struct BoardFocus: Sendable {
    public enum Holder: Hashable, Sendable {
        /// The board itself.
        case canvas
        /// The chip of this round.
        case chip(RoundID)
        /// Text that is being typed. Every key and every command of the Edit menu is its own, also one it has no use for.
        case text
        /// The card with the board's comments, whose keys go through these and never change or move the board.
        case comments
        /// A tab, a button or words that can be selected.
        case other
    }

    private let holder: Holder
    /// Whether all the sheets at once lie over the board, which then does nothing at all.
    private let isCovered: Bool
    /// Whether the row of sheets at the window's bottom edge is open.
    private let isRowOpen: Bool

    public init(holder: Holder, isCovered: Bool, isRowOpen: Bool) {
        self.holder = holder
        self.isCovered = isCovered
        self.isRowOpen = isRowOpen
    }

    /// What `key` does in a window where `selection` is selected; nil when it is not the board's, or does nothing there. While
    /// the button is down on the board, Escape gives that up and nothing else does anything.
    public func action(for key: BoardKey, on selection: BoardSelection) -> BoardAction? {
        guard !isCovered, holder != .text else { return nil }
        guard !selection.isPressing else { return key == .escape ? .cancelPress : nil }
        if key == .escape, isRowOpen { return .shutRow }
        if holder == .comments, ![.undo, .redo, .commentOnPicture].contains(key) { return nil }
        switch (holder, key) {
        case (.canvas, .escape), (.canvas, .space), (.canvas, .arrow):
            guard !selection.isEmpty else {
                if case .arrow(let direction, _) = key { return .flip(direction) }
                return nil
            }
            return switch key {
            case .escape: .clear
            case .arrow(let direction, let extending): .move(direction, extending: extending, from: nil)
            default: .toggleFit
            }
        case (.chip, .escape): return .clear
        case (.chip(let round), .space): return .select(round)
        case (.chip(let round), .arrow(let direction, _)): return .move(direction, extending: false, from: round)
        case (.canvas, .selectAll), (.chip, .selectAll): return .selectAll
        // What has the keyboard besides, a chip among them, does not take what is pasted.
        case (.canvas, .paste): return .paste
        case (.chip, .paste): return nil
        case (.other, .arrow(let direction, _)): return .flip(direction)
        case (_, .selectRound): return selection.pictures.isEmpty ? nil : .selectRound
        case (_, .repackRound): return selection.isEmpty ? nil : .repack
        case (_, .roundFromSelection): return selection.pictures.isEmpty ? nil : .makeRound
        case (_, .commentOnPicture): if case .picture(let picture) = selection.single { return .comment(picture) } else { return nil }
        case (_, .placePin): if case .picture(let picture) = selection.single { return .placePin(picture) } else { return nil }
        // `MarkKeys` has it with a mark selected.
        case (_, .editMark): return nil
        case (_, .moveBefore): return selection.hasOtherPlaces ? .offerPlaces : nil
        case (_, .moveToSheet): return selection.isEmpty ? nil : .offerSheets
        case (_, .movePicture): return selection.pictures.isEmpty ? nil : .typePlace
        case (_, .returnToGrid): return selection.hasPlaced ? .returnToGrid : nil
        case (_, .scalePicture): return selection.pictures.count == 1 ? .typeScale : nil
        case (_, .cropPicture): return selection.pictures.count == 1 ? .crop : nil
        case (_, .arrange(let arrangement)): return selection.pictures.count >= arrangement.least ? .arrange(arrangement) : nil
        case (_, .adjust(.reset)): return selection.hasTransformed ? .adjust(.reset) : nil
        case (_, .adjust(let adjustment)): return selection.pictures.count >= adjustment.least ? .adjust(adjustment) : nil
        case (.chip(let round), .return): return .edit(.round(round))
        case (.canvas, .return), (_, .renameLabel): return selection.single.map(BoardAction.edit)
        case (.canvas, .delete): return selection.isEmpty ? nil : .delete
        // Something else can be selected than the round whose chip has the keyboard.
        case (.chip(let round), .delete): return selection.round == round ? .delete : nil
        case (_, .undo): return .step(.undo)
        case (_, .redo): return .step(.redo)
        case (.other, _), (.comments, _), (.text, _): return nil
        }
    }
}
