import AppKit
import TackCore
import TackViewer

/// What a board's window does of the labels and the comments typed on the board, and of what is deleted and undone there.
@MainActor
protocol BoardEditor: AnyObject {
    /// Whether an edit of the board starts now.
    var editsBoard: Bool { get }
    /// Whether there is an edit to undo, or to make again, now.
    func hasStep(_ step: HistoryStep) -> Bool
    /// Has the label of `object` typed, one on the sheet shown.
    func edit(_ object: BoardObject)
    /// Has a comment on `picture` typed, one on the sheet shown, after a question where it is the board's first.
    func comment(on picture: PanelID)
    /// The same with the person pointing at a pixel of `picture` first.
    func placePin(on picture: PanelID)
    /// Whether the person points at a picture for the pin of a comment, or draws on it for one. Meanwhile nothing on the board is
    /// selected or edited.
    var isAiming: Bool { get }
    /// Does what `key` does then: Return and Escape end it. False for any other.
    func takeWhileAiming(_ key: BoardKey) -> Bool
    func step(_ step: HistoryStep)
    /// Whether something on the clipboard is pasted on the board now.
    var pastes: Bool { get }
    /// Adds what is on the clipboard to the sheet shown.
    func paste()
    /// Deletes what `selection` has selected, after a question where one is worth it.
    func delete(_ selection: BoardSelection)
    /// Whether pictures and rounds are put elsewhere on the board now.
    var arrangesBoard: Bool { get }
    /// The other sheets of the board to move what `selection` has selected to; nil when there are none.
    func sheets(for selection: BoardSelection) -> MoveChoices?
    /// Has `move` made. False when it is refused at once, which the window says.
    func make(_ move: BoardEditing.Move) -> Bool
    /// Has `repack` made.
    func make(_ repack: BoardEditing.Repack)
    /// The tab or the cell of a sheet at `point` of the window, as somewhere to let go of what the mouse moves; nil where no
    /// tab, cell or button of the sheets is.
    func spot(overSheetsAt point: NSPoint) -> BoardSelection.MoveSpot?
    /// The mouse moves nothing any more: no sheet is offered to it.
    func leaveSheets()
    /// Takes what was done in the field of the label.
    func take(_ event: LabelField.Event)
    /// Has `change` of a mark written on the board in `folder`. Gives the reason when it is refused at once.
    func make(_ change: MarkChange, in folder: FileID) -> String?
    /// The same for `change` of pictures.
    func make(_ change: PictureChange, in folder: FileID) -> String?
    /// Has a note typed at `spot` of the sheet shown, from its numbers on when `isExact`.
    func type(_ spot: NoteSpot, in style: NoteStyle, isExact: Bool)
    /// Has `note`, one on the sheet shown, typed again.
    func edit(note: MarkID)
    /// The note typed; nil without one, and for one that is not on the board yet.
    var typedNote: MarkID? { get }
    /// Whether a note is typed. It has the keys and the pointer until that ends.
    var isTypingNote: Bool { get }
    /// Gives up the note typed.
    func discardNote()
    /// Says why there was no mark, or that no longer with nil.
    func say(_ advice: String?)
    /// What is in the list of the marks that has the keyboard, and what that is at; nil while it does not have it.
    var objects: (list: ObjectList, focus: SheetObject?)? { get }
    /// Has the list go to `object`.
    func focus(on object: SheetObject)
    /// The person goes from the list to the board, or to what is typed there. Where both have no room the list closes.
    func leaveObjects()
}

/// Has the mouse and the keys select pictures and rounds on the board of a window, and shows what is selected over it. What
/// the person points at is found in the frame on the screen, and what is shown moves with each one. While a drawing tool is chosen the
/// mouse and the keys are first of all its own.
@MainActor
final class SelectionController {
    let overlay: BoardOverlay
    private let canvas: CanvasView
    private weak var editor: (any BoardEditor)?
    /// Whether the row of sheets is open, and what shuts it.
    private let isRowOpen: () -> Bool
    private let shutRow: () -> Void
    /// The part of the view where nothing lies over the board, for what an arrow key selects to come to.
    private let clearArea: () -> ViewRect
    private var selection = BoardSelection()
    private let strokes: StrokeController
    private let pictures: PictureController
    /// The sheet shown, and the folder of its board.
    private var sheet: (shown: BoardSheet, folder: FileID)?
    /// The marks of it that are on the screen.
    private var ink = PresentedInk()
    /// What the person holds of the mark selected.
    private var held = HeldMark()
    /// Whether the pointer is the hand for a mark.
    private var hasHand = false
    /// Whether the last frame had pictures lie elsewhere than the board has them.
    private var isHeldDrawn = false
    /// The last frame of that sheet; nil until there is one.
    private(set) var drawn: DrawnBoard?
    /// Where the pointer is in the window; nil while it is out of it.
    private var pointer: NSPoint?
    /// Where the pointer is on the board as the mouse moves pictures or a round, and what goes along with it; nil while it moves
    /// none.
    private var carrying: (point: ViewPoint, stack: MoveStack)?
    /// Runs after each frame of the sheet shown, and after what is selected may have changed.
    var onDraw: (DrawnBoard) -> Void = { _ in }
    var onSelect: () -> Void = {}

    /// Has it on `canvas`, with what it shows over that in `content`, and `editor` do what changes the board.
    init(
        over canvas: CanvasView, in content: NSView, editor: any BoardEditor, isRowOpen: @escaping () -> Bool,
        shutRow: @escaping () -> Void, clearArea: @escaping () -> ViewRect
    ) {
        self.canvas = canvas
        self.editor = editor
        self.isRowOpen = isRowOpen
        self.shutRow = shutRow
        self.clearArea = clearArea
        overlay = BoardOverlay(over: canvas, in: content)
        strokes = StrokeController(over: canvas, overlay: overlay, editor: editor, clearArea: clearArea)
        pictures = PictureController(over: canvas, overlay: overlay, editor: editor, clearArea: clearArea)
        overlay.onPress = { [weak self] in
            guard let self, self.editor?.isAiming != true, choice == .select, !isCropping else { return }
            perform(.select($0))
        }
        overlay.onMouse = { [weak self] in self?.take($0, onChipOf: $1) }
        overlay.onEdit = { [weak self] in if self?.choice == .select { self?.edit(.round($0)) } }
        overlay.onCommand = { [weak self] in self?.take($1, ofChipOf: $0) ?? false }
        overlay.onFocus = { [weak self] in self?.reveal(chipOf: $0) }
        overlay.onPointer = { [weak self] in self?.point(at: $0) }
        overlay.moveHandle.onMouse = { [weak self] in self?.take($0, on: .move) }
        overlay.moveHandle.onType = { [weak self] in _ = self?.take(.movePicture, onBoard: true) }
        overlay.scaleHandle.onMouse = { [weak self] in self?.take($0, on: .scale) }
        overlay.scaleHandle.onType = { [weak self] in _ = self?.take(.scalePicture, onBoard: true) }
        for view in overlay.cropFrame.handles {
            let handle = view.handle
            view.onMouse = { [weak self] in self?.take($0, on: .crop(handle)) }
            view.onType = { [weak self] in self?.pictures.type(handle) }
            view.onNudge = { [weak self] in self?.pictures.nudge($0, handle) }
            view.onApply = { [weak self] in self?.pictures.apply() }
        }
        canvas.selecting = self
        canvas.onDraw = { [weak self] in self?.follow($0) }
        canvas.setAccessibilityElement(true)
        canvas.setAccessibilityRole(.group)
        canvas.setAccessibilityLabel("Board")
        canvas.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Rename Label") { [weak self] in self?.take(.renameLabel) ?? false },
            NSAccessibilityCustomAction(name: "Select Round") { [weak self] in self?.take(.selectRound) ?? false },
            NSAccessibilityCustomAction(name: "Repack Round") { [weak self] in self?.take(.repackRound) ?? false },
            NSAccessibilityCustomAction(name: "New Round from Selection") { [weak self] in self?.take(.roundFromSelection) ?? false },
            NSAccessibilityCustomAction(name: "Comment on Picture") { [weak self] in self?.take(.commentOnPicture, onBoard: true) ?? false },
            NSAccessibilityCustomAction(name: "Place Pin") { [weak self] in self?.take(.placePin, onBoard: true) ?? false },
            NSAccessibilityCustomAction(name: "Edit Mark") { [weak self] in self?.take(.editMark) ?? false },
            NSAccessibilityCustomAction(name: "Move Before…") { [weak self] in self?.take(.moveBefore) ?? false },
            NSAccessibilityCustomAction(name: "Move to Sheet…") { [weak self] in self?.take(.moveToSheet) ?? false },
            NSAccessibilityCustomAction(name: "Move") { [weak self] in self?.take(.movePicture, onBoard: true) ?? false },
            NSAccessibilityCustomAction(name: "Return to Grid") { [weak self] in self?.take(.returnToGrid, onBoard: true) ?? false },
            NSAccessibilityCustomAction(name: "Scale") { [weak self] in self?.take(.scalePicture, onBoard: true) ?? false },
            NSAccessibilityCustomAction(name: "Crop") { [weak self] in self?.take(.cropPicture, onBoard: true) ?? false },
            NSAccessibilityCustomAction(name: "Delete") { [weak self] in self?.take(.delete, onBoard: true) ?? false },
        ] + PictureArrangement.inMenu.map { arrangement in
            NSAccessibilityCustomAction(name: arrangement.name) { [weak self] in self?.take(.arrange(arrangement), onBoard: true) ?? false }
        } + PictureAdjustment.inMenu.map { adjustment in
            NSAccessibilityCustomAction(name: adjustment.name) { [weak self] in self?.take(.adjust(adjustment), onBoard: true) ?? false }
        })
        show()
    }

    // MARK: - The board

    private var left: [SheetID: BoardSelection.Kept] = [:]

    /// Keep a selection when new pictures take the window to another sheet.
    func keepSelection() {
        if let sheet { left[sheet.shown.id] = selection.kept }
    }

    /// Whether the person is in the middle of something with what is on the sheet: the window stays there until that is done.
    var isBusy: Bool { isPressing || pictures.isPressing || held.isNudging || isTypingNumbers }

    /// Takes the sheet the window shows now, and the board it is of. `isInDoubt` until a reading tells what came of the last write.
    func read(_ shown: BoardSheet?, of board: BoardSnapshot?, isInDoubt: Bool) {
        let folder = board?.folderID, before = selection.summary
        if folder != sheet?.folder { left = [:] }
        if shown?.id != sheet?.shown.id || folder != sheet?.folder { drawn = nil }
        sheet = shown.flatMap { shown in folder.map { (shown, $0) } }
        var next = selection
        next.read(shown, in: folder, objects: editor?.objects != nil)
        if let shown, let kept = left.removeValue(forKey: shown.id) { next.restore(kept) }
        strokes.read(shown, of: board, isInDoubt: isInDoubt, selection: &next)
        selection = next
        // A mark being moved can have been changed already, by a write that is not read yet.
        held.read(strokes.sheetToChange ?? shown, in: folder)
        pictures.read(shown, in: folder)
        strokes.show(held.preview)
        show()
        // It moved, or another one took its place.
        if selection.mark != nil, selection.summary != before { NSAccessibility.post(element: canvas, notification: .valueChanged) }
    }

    /// A frame was drawn.
    private func follow(_ frame: DrawnBoard) {
        // What is around the pictures goes with those the mouse or a number moves, and back.
        let isFirst = drawn == nil, isHeld = pictures.isHolding, isTurn = isHeld != isHeldDrawn
        drawn = frame
        isHeldDrawn = isHeld
        overlay.isHidden = false
        // The board can have moved under what the mouse moves too.
        carry(to: carrying?.point)
        if isFirst || isTurn || isHeld && !selection.isLaidOut(by: frame.layout) {
            overlay.show(selection, on: frame, in: heldLayout)
        } else if isHeld {
            overlay.follow(frame, around: selection.outlines(in: frame.layout))
        } else {
            overlay.follow(frame)
        }
        overlay.wait(at: canvas.coming.layouts.filter { selection.isLaidOut(by: $0.layout) }.map { ($0.end, selection.outlines(in: $0.layout)) })
        if isFirst { showMark() }
        placeField(on: frame)
        strokes.follow(frame)
        pictures.follow(frame)
        onDraw(frame)
        // The board can have moved under a pointer that did not.
        point(at: pointer)
    }

    /// A frame reached the screen.
    func present(_ frame: PresentedFrame) {
        ink.present(frame)
        if pictures.isPressing { pictures.followPress(on: frame.board) }
        if held.isPressing {
            held.follow(frame.board)
            strokes.show(held.preview)
            showMark()
        }
        // Only a stroke under way that ends with it gives back what was selected.
        guard isDrawing else { return strokes.present(frame, selection: &selection) }
        draw { $0.present(frame, selection: &$1) }
    }

    /// Does `change`, which can take what is selected out of the way of a stroke, or give it back.
    private func draw<Result>(_ change: (StrokeController, inout BoardSelection) -> Result) -> Result {
        var next = selection
        let result = change(strokes, &next)
        if next.kept != selection.kept { select { $0 = next } }
        return result
    }

    /// Something covers the canvas, or no longer does. What is selected stays, out of sight and of reach.
    func followCover() {
        cancelPress()
        canvas.setAccessibilityElement(canvas.cover == nil)
        strokes.show()
        show()
    }

    /// How the canvas drew the pictures last, while they lie elsewhere than the board has them.
    private var heldLayout: BoardLayout? { pictures.isHolding ? drawn?.layout : nil }

    /// The canvas shows another layout of the sheet: the pictures moved stay where they are.
    func showHeldPictures() { pictures.show() }

    /// Shows what is selected as it is now.
    private func show() {
        canvas.setAccessibilityValue(selection.summary)
        // A field stays in sight, and keeps the keyboard, while another sheet takes the place of the one it is for.
        overlay.isHidden = canvas.cover != nil || drawn == nil && overlay.field == nil
        onSelect()
        carry(to: carrying?.point)
        offerHandles()
        guard let drawn else { return }
        overlay.show(selection, on: drawn, in: heldLayout)
        showMark()
        placeField(on: drawn)
    }

    /// Has the picture that leads get its handles, while nothing else is under way there.
    func offerHandles() {
        pictures.show(
            selection, isOffered: choice == .select && canvas.cover == nil && editor?.isAiming != true && editor?.isTypingNote != true
                && !strokes.isTyping && overlay.field == nil && !selection.isCarrying && !isCropping)
    }

    /// Has the line and the handles of the mark selected where it shows now, and none while it is typed.
    private func showMark() {
        guard let drawn else { return }
        let sheet = strokes.sheetToChange ?? sheet?.shown
        let isTyped = strokes.isTyping || editor?.isTypingNote == true || canvas.cover != nil
        let mark = isTyped ? nil : held.preview ?? selection.mark.flatMap { id in sheet?.marks.first { $0.id == id } }
        overlay.show(mark: mark.flatMap { try? MarkReshape($0, in: drawn.layout) }, holding: held.handle)
    }

    private func placeField(on frame: DrawnBoard) {
        guard let field = overlay.field else { return }
        overlay.placeField(over: selection.band(of: field.object), on: frame, in: clearArea())
    }

    /// Does `change` to what is selected, shows it and tells assistive technology.
    private func select(_ change: (inout BoardSelection) -> Void) {
        let before = selection.summary
        change(&selection)
        show()
        if selection.summary != before { NSAccessibility.post(element: canvas, notification: .valueChanged) }
    }

    // MARK: - The field of a label

    /// Has the label of `object` typed, when an edit starts now.
    private func edit(_ object: BoardObject) {
        guard drawn != nil, let editor, editor.editsBoard else { return }
        editor.edit(object)
    }

    /// Shows the field of the label `edit` types, or none. As it opens what it is for is selected, and it gets the keyboard.
    func show(_ edit: BoardEditing.LabelEdit?) {
        guard let edit else {
            guard overlay.field != nil else { return }
            overlay.closeField()
            return show()
        }
        guard overlay.field == nil else {
            overlay.field?.isFrozen = edit.isWriting
            return
        }
        let round = selection.rounds.first { edit.object == .round($0.id) }
        let field = LabelField(
            edit.object, label: edit.text, placeholder: round?.place ?? "Label", name: "Label of \(round?.place ?? "picture")"
        ) { [weak self] in self?.editor?.take($0) }
        overlay.open(field)
        select { $0.select(edit.object) }
        field.takeKeyboard()
    }

    /// Whether `press` is on the field of a label.
    func isInField(_ press: NSEvent) -> Bool {
        overlay.field.map { $0.bounds.contains($0.convert(press.locationInWindow, from: nil)) } ?? false
    }

    /// Selects what `kept` has selected, on the sheet shown, and has what leads there in view at the same zoom. While a drawing tool is
    /// chosen nothing is selected.
    func reveal(_ kept: BoardSelection.Kept) {
        var selection = selection
        selection.restore(kept)
        if choice == .select { select { $0 = selection } }
        // Of a round what it is called: all of it can be larger than the view.
        let frame = selection.round.map(BoardObject.round).flatMap(selection.band) ?? selection.leadFrame
        if let frame { canvas.reveal(frame, in: clearArea()) }
    }

    /// Selects `picture`, on the sheet shown, and has it fill the view, as a double-click on it does. A press under way is given up. While
    /// a drawing tool is chosen nothing is selected, and no key goes back.
    func fill(with picture: PanelID) {
        cancelPress()
        var next = selection
        canvas.jump { next.fill(with: picture, from: $0, in: $1) }
        guard choice == .select else { return }
        select { $0 = next }
        // Space goes back from the board alone. Words being typed and the comments keep the keyboard.
        if ![.text, .comments].contains(holder(onBoard: false)) { focusCanvas() }
    }

    /// Whether one picture is selected alone, to write a comment on.
    var hasPicture: Bool { if case .picture = selection.single { true } else { false } }

    /// Whether the mouse button is down on the board.
    var isPressing: Bool { selection.isPressing || isDrawing }

    /// The pictures of what is selected on the sheet that `status` shows, as `BoardSelection` gives them; nil while a drawing tool is chosen.
    func picturesForExport(in status: BoardStatus) -> [PanelID]? {
        choice == .select ? selection.picturesForExport(in: status) : nil
    }

    /// What is selected now.
    var kept: BoardSelection.Kept { selection.kept }

    /// Whether what is selected is `kept`, but for what is no longer on the sheet.
    func isStill(_ kept: BoardSelection.Kept) -> Bool { selection.isStill(kept) }

    // MARK: - The drawing tool

    /// What the mouse does on the board.
    var choice: DrawingMode.Choice { strokes.choice }
    var target: MarkTarget { strokes.target }
    /// Whether a press of the drawing tool, or one on a mark or the handle of a picture, is under way, which has the keys too: that of
    /// the tool or on a mark until the button is up, also once it is given up.
    var isDrawing: Bool { strokes.isPressing || held.isPressing || pictures.isPressing }

    /// In Select what was selected before is again.
    func choose(_ choice: DrawingMode.Choice) {
        endNudge()
        draw { $0.choose(choice, selection: &$1) }
        point(at: pointer)
        onSelect()
    }

    func choose(_ target: MarkTarget) {
        strokes.choose(target)
        point(at: pointer)
        onSelect()
    }

    /// Whether the drawing tool leaves `command` to its usual owner.
    func leaves(_ command: DrawingMode.Command) -> Bool {
        canvas.cover != nil || strokes.action(for: command, holder: holder(onBoard: false), isRowOpen: isRowOpen()) == .pass
    }

    /// Has a mark of the tool typed as numbers, on the picture under the pointer or else on the one the controls name.
    private func typeMark() {
        let point = pointer.flatMap(pointOnCanvas)
        draw { $0.type(at: point, selection: &$1) }
        strokes.show()
        strokes.takeKeyboard()
    }

    /// Has the inspectors of a stroke and of a picture lie over what is in `content` by now. `onInspect` runs when one came or went.
    func fillInspectors(of content: NSView, onInspect: @escaping () -> Void) {
        strokes.fill(content)
        pictures.fill(content)
        pictures.onInspect = { [weak self] in
            self?.offerHandles()
            onInspect()
        }
        strokes.onInspect = { [weak self] in
            self?.showMark()
            self?.offerHandles()
            onInspect()
        }
    }

    /// A note is typed, or no longer: what lies over the board of it goes, or is back.
    func followTyping() {
        strokes.show()
        showMark()
        offerHandles()
    }

    /// The marks of the sheet shown and the pictures covered there, with what is selected; nil without a sheet.
    var objects: ObjectList? { sheet.map { ObjectList($0.shown, in: BoardLayout($0.shown), selection: selection) } }

    /// Goes on drawing for the window whose place this one takes.
    func goOn(after drawing: StrokeDrawing) { strokes.goOn(after: drawing) }
    var drawing: StrokeDrawing { strokes.handedOver }

    /// Whether the numbers of a stroke or of a picture are typed.
    var isTypingNumbers: Bool { strokes.isTyping || pictures.isTyping }
    /// Whether a crop is being chosen: until that is applied or given up nothing else is done on the board.
    var isCropping: Bool { pictures.isCropping }
    func askToFinishCrop() { pictures.askToFinishCrop() }
    /// Applies them. False when they are refused.
    func commitNumbers() -> Bool { strokes.commit() && pictures.commit() }
    func isInInspector(_ press: NSEvent) -> Bool { strokes.isInInspector(press) || pictures.isInInspector(press) }
    func reviewsStroke(because reason: String) -> Bool { strokes.reviews(reason) }
    var hasStrokesToReview: Bool { strokes.hasReviews }
    func askToReviewStrokes() { strokes.askToReview() }
    var sheetToReview: SheetID? { strokes.sheetToReview }
    func ended(_ edit: BoardEdit, _ outcome: Result<WrittenBoard, EditRefusal>) {
        strokes.ended(edit, outcome)
        pictures.ended(edit, outcome)
    }

    /// Tells assistive technology how the picture that leads lies.
    func tellPlace() {
        guard case .picture(let picture) = selection.lead, let sheet, let words = BoardLayout(sheet.shown).telling(of: picture) else { return }
        announce(words)
    }

    // MARK: - The keys

    private var focus: BoardFocus { focus(onBoard: false) }

    private func focus(onBoard: Bool) -> BoardFocus {
        BoardFocus(holder: holder(onBoard: onBoard), isCovered: canvas.cover != nil, isRowOpen: isRowOpen())
    }

    /// Who has the keyboard. `onBoard` is for what is asked of the board itself, wherever the keyboard is but in text or where
    /// comments are.
    private func holder(onBoard: Bool) -> BoardFocus.Holder {
        switch overlay.window?.firstResponder {
        case _ where overlay.window?.isTyping == true: .text
        // Its words are no text to change while they are written, and Tab can take the keyboard from the numbers of a picture to the board.
        case _ where editor?.isTypingNote == true || pictures.isTyping: .text
        case let view as NSView where CommentSurface.around(view) != nil:
            CommentSurface.around(view) is CommentsCard || CommentSurface.around(view) is ObjectsCard ? .comments : .text
        case _ where onBoard: .canvas
        case let chip as RoundChip: .chip(chip.round.id)
        case let view where view === canvas || view is BoardHandle: .canvas
        default: .other
        }
    }

    /// What `key` does on the board now; nil when that is nothing.
    private func action(for key: BoardKey, onBoard: Bool = false) -> BoardAction? { action(for: key, on: selection, onBoard: onBoard) }

    /// What `key` does on the board while `selection` is selected there. Nothing while the person points at a picture, and while the
    /// drawing tool has the key.
    private func action(for key: BoardKey, on selection: BoardSelection, onBoard: Bool = false) -> BoardAction? {
        guard editor?.isAiming != true, leaves(.key(key)), let action = focus(onBoard: onBoard).action(for: key, on: selection) else { return nil }
        return switch action {
        case .edit where drawn == nil || editor?.editsBoard != true: nil
        case .comment where drawn == nil || editor?.editsBoard != true: nil
        case .placePin where drawn == nil || editor?.editsBoard != true: nil
        case .paste where editor?.pastes != true: nil
        case .delete where editor?.editsBoard != true: nil
        case .repack where editor?.arrangesBoard != true: nil
        case .makeRound where editor?.arrangesBoard != true: nil
        case .typePlace where drawn == nil || editor?.arrangesBoard != true: nil
        case .typeScale where drawn == nil || editor?.arrangesBoard != true: nil
        case .crop where drawn == nil || editor?.arrangesBoard != true: nil
        case .returnToGrid where editor?.arrangesBoard != true: nil
        case .arrange where editor?.arrangesBoard != true: nil
        case .adjust where editor?.arrangesBoard != true: nil
        case .offerPlaces where editor?.arrangesBoard != true: nil
        case .offerSheets where editor?.arrangesBoard != true || editor?.sheets(for: selection) == nil: nil
        case .step(let step) where editor?.hasStep(step) != true: nil
        default: action
        }
    }

    /// Whether `key` does something on the board, and does not go elsewhere.
    func takes(_ key: BoardKey) -> Bool {
        if let action = listAction(for: key) { return does(action) }
        if let action = markAction(for: key) { return does(action) }
        return action(for: key) != nil
    }

    /// Whether Escape shuts the row of sheets now.
    var escapeShutsRow: Bool { focus.action(for: .escape, on: selection) == .shutRow }

    /// Does what `key` does on the board. False when that is nothing. `onBoard` when it is asked of the board itself, as assistive
    /// technology does with the keyboard elsewhere.
    func take(_ key: BoardKey, onBoard: Bool = false) -> Bool {
        // Escape gives up all of a crop, also in the middle of a drag.
        if held.isPressing || pictures.isPressing && !(isCropping && key == .escape) || held.isNudging && key == .escape {
            if key == .escape { cancelPress() }
            return true
        }
        // Whatever comes next finds the mark where the arrow keys have it.
        if case .arrow(let direction, _) = key, !held.isNudging(otherThan: direction) {} else { endNudge() }
        if let editor, editor.isAiming { return !onBoard && editor.takeWhileAiming(key) }
        if editor?.isTypingNote == true || pictures.isTyping { return takeWhileTyping(key, onBoard: onBoard) }
        if let isTaken = takeWhileDrawing(key, onBoard: onBoard) { return isTaken }
        if let action = listAction(for: key, onBoard: onBoard) { return take(action) }
        if let action = markAction(for: key, onBoard: onBoard) { return take(action) }
        guard let action = action(for: key, onBoard: onBoard) else { return false }
        perform(action)
        return true
    }

    /// Escape gives up the note, the place or the crop also with the keyboard on the board, where Tab can take that, and Return applies the
    /// crop. Any other key does nothing there.
    private func takeWhileTyping(_ key: BoardKey, onBoard: Bool) -> Bool {
        if isCropping, key == .return, !onBoard {
            pictures.apply()
            return true
        }
        guard key == .escape, !onBoard else { return false }
        if pictures.isTyping { pictures.discard() } else { editor?.discardNote() }
        return true
    }

    // MARK: - The mark selected

    /// Whether the mark selected, or the list of the marks, can have `key` now.
    private func marksTake(_ key: BoardKey) -> Bool {
        editor?.isAiming != true && editor?.isTypingNote != true && !pictures.isTyping && !isPressing && canvas.cover == nil
            && (key != .escape || !isRowOpen())
    }

    /// What `key` does in the list of the marks while that has the keyboard; nil when it does not, or does there what it does with a mark.
    private func listAction(for key: BoardKey, onBoard: Bool = false) -> ObjectList.Action? {
        guard !onBoard, marksTake(key), let objects = editor?.objects else { return nil }
        let action = objects.list.action(for: key, focus: objects.focus)
        if case .mark = action { return nil }
        return action
    }

    private func does(_ action: ObjectList.Action) -> Bool {
        switch action {
        case .mark(let action): does(action)
        case .focus, .select: true
        case .rename, .delete: editor?.editsBoard == true
        }
    }

    /// Does `action`. True also when it is to do nothing, and the key goes nowhere else.
    private func take(_ action: ObjectList.Action) -> Bool {
        guard does(action) else { return true }
        switch action {
        case .mark(let action): return take(action)
        case .focus(let object): editor?.focus(on: object)
        case .select(let picture):
            choose(SheetObject.picture(picture))
            if let row = objects?.pictures.first(where: { $0.id == picture }) { announce(row.accessibilityLabel) }
        case .rename(let picture): edit(SheetObject.picture(picture))
        case .delete: editor?.delete(selection)
        }
        return true
    }

    /// What `key` does with the mark selected, or in the list of the marks while that has the keyboard; nil when that is none of its keys.
    private func markAction(for key: BoardKey, onBoard: Bool = false) -> MarkKeys.Action? {
        guard marksTake(key) else { return nil }
        let action: MarkKeys.Action
        if !onBoard, let objects = editor?.objects {
            guard case .mark(let next) = objects.list.action(for: key, focus: objects.focus) else { return nil }
            action = next
        } else {
            guard let mark = selection.mark, leaves(.key(key)) else { return nil }
            action = MarkKeys.action(for: key, holder: .board(holder(onBoard: onBoard)), selected: mark)
        }
        return action == .pass ? nil : action
    }

    /// Whether `action` does something now.
    private func does(_ action: MarkKeys.Action) -> Bool {
        switch action {
        case .clear, .focus, .select, .returnToCanvas: true
        case .edit: editor?.editsBoard == true
        case .delete, .nudge: changesMarks
        case .pass, .ignore: false
        }
    }

    /// Whether a mark can be changed now: also while the change before it is still being written, but with no other one after that.
    private var changesMarks: Bool {
        strokes.sheetToChange != nil && !strokes.isTyping && (editor?.editsBoard == true || strokes.isWriting && editor?.isTypingNote != true)
    }

    /// Does `action`. True also when it is to do nothing, and the key goes nowhere else.
    private func take(_ action: MarkKeys.Action) -> Bool {
        guard does(action) else { return true }
        switch action {
        case .clear: perform(.clear)
        case .edit(let mark): edit(mark)
        case .delete(let mark): delete(mark)
        case .nudge(let mark, let direction): nudge(mark, direction)
        case .focus(let mark): editor?.focus(on: .mark(mark))
        case .select(let mark):
            choose(mark)
            if let row = objects?.marks.rows.first(where: { $0.id == mark }) { announce(row.accessibilityLabel) }
        case .returnToCanvas:
            focusCanvas()
            editor?.leaveObjects()
        case .pass, .ignore: break
        }
        return true
    }

    /// Selects `object`, of the list, and has it in view at the same zoom. A picture that others cover stays under them.
    func choose(_ object: SheetObject) {
        switch object {
        case .mark(let mark): choose(mark)
        case .picture(let picture):
            guard sheet != nil, !isPressing else { return }
            choose(.select)
            reveal(BoardSelection.Kept(.picture(picture)))
        }
    }

    /// Has `object`, of the list, typed: the words or the numbers of a mark, the label of a picture.
    func edit(_ object: SheetObject) {
        switch object {
        case .mark(let mark): edit(mark)
        case .picture(let picture):
            guard editor?.editsBoard == true else { return }
            choose(object)
            editor?.leaveObjects()
            edit(BoardObject.picture(picture))
        }
    }

    /// Selects `mark`, of the list, and has it in view at the same zoom.
    func choose(_ mark: MarkID) {
        guard let sheet, !isPressing else { return }
        choose(.select)
        reveal(BoardSelection.Kept(mark: mark, on: sheet.shown.id, in: sheet.folder))
    }

    /// Has the words of `mark` typed, or the numbers of a stroke.
    func edit(_ mark: MarkID) {
        guard let record = sheet?.shown.marks.first(where: { $0.id == mark }), editor?.editsBoard == true else { return }
        choose(mark)
        editor?.leaveObjects()
        if case .note = record.shape { return editor?.edit(note: mark) ?? () }
        shutRow()
        strokes.edit(mark)
    }

    private func delete(_ mark: MarkID) {
        guard let sheet, let shown = strokes.sheetToChange, let record = shown.marks.first(where: { $0.id == mark }),
              let change = MarkChange(from: record, to: nil, on: shown) else { return }
        strokes.make(change, in: sheet.folder)
    }

    private func nudge(_ mark: MarkID, _ direction: FlipDirection) {
        guard let sheet, let shown = strokes.sheetToChange else { return }
        held.nudge(mark, direction, on: shown, in: sheet.folder)
        strokes.show(held.preview)
        showMark()
    }

    /// The arrow key of `direction` came up. False when it moves no mark.
    func release(_ direction: FlipDirection) -> Bool {
        guard held.isNudging, !held.isNudging(otherThan: direction) else { return false }
        endNudge()
        return true
    }

    /// Has written what an arrow key moved, when one is held, or says why it is not.
    func endNudge() {
        guard held.isNudging else { return }
        switch held.endNudge() {
        case .change(let change): if let sheet { strokes.make(change, in: sheet.folder) }
        case .refused(let reason): strokes.say(reason)
        case .edit, .nothing: break
        }
        strokes.show(held.preview)
        showMark()
    }

    func cancelNudge() {
        guard held.isNudging else { return }
        held.cancel()
        strokes.show(held.preview)
        showMark()
    }

    /// Does what `key` does with a drawing tool, or with a stroke left to review: Escape gives that one up first. Nil when that is none of
    /// theirs, and otherwise whether it did something, or is to do nothing.
    private func takeWhileDrawing(_ key: BoardKey, onBoard: Bool) -> Bool? {
        guard canvas.cover == nil else { return nil }
        let holder = holder(onBoard: onBoard)
        if key == .escape, holder == .canvas, !isRowOpen(), strokes.reviews() {
            strokes.discard()
            return true
        }
        switch strokes.action(for: .key(key), holder: holder, isRowOpen: isRowOpen()) {
        case .pass: return nil
        case .ignore: return !onBoard
        case .cancelPress: cancelPress()
        case .disarm: choose(.select)
        case .exact: typeMark()
        case .flip(let direction): canvas.flip(direction)
        }
        return true
    }

    /// Does what the command `key` of the chip of `round` does, with that round selected. False when that is nothing: what is
    /// selected then stays.
    private func take(_ key: BoardKey, ofChipOf round: RoundID) -> Bool {
        guard let next = selection.selecting(round), action(for: key, on: next) != nil else { return false }
        perform(.select(round))
        return take(key)
    }

    private func perform(_ action: BoardAction) {
        switch action {
        case .cancelPress: cancelPress()
        case .shutRow: shutRow()
        case .clear:
            select { $0.clear() }
            focusCanvas()
        case .toggleFit: canvas.jump { selection.toggleFit(from: $0, in: $1) }
        case .move(let direction, let extending, let round):
            select {
                if let round, $0.round == nil { $0.select(round) }
                $0.move(direction, extending: extending)
            }
            focusCanvas()
            if let frame = selection.leadFrame { canvas.reveal(frame, in: clearArea()) }
        case .flip(let direction): canvas.flip(direction)
        case .select(let round):
            select { $0.select(round) }
            focusCanvas()
        case .selectAll: select { $0.selectAll() }
        case .selectRound: select { $0.selectRound() }
        case .repack: if let repack = selection.repack(in: canvas.viewport) { editor?.make(repack) }
        case .makeRound: if let move = selection.roundOfPictures(in: canvas.viewport) { _ = editor?.make(move) }
        case .edit(let object): edit(object)
        case .comment(let picture): editor?.comment(on: picture)
        case .placePin(let picture): editor?.placePin(on: picture)
        case .paste: editor?.paste()
        case .delete: editor?.delete(selection)
        case .offerPlaces: offer(.moveBefore)
        case .offerSheets: offer(.moveToSheet)
        case .typePlace:
            shutRow()
            pictures.type()
        case .typeScale:
            shutRow()
            pictures.typeScale()
        case .crop:
            shutRow()
            pictures.crop()
        case .returnToGrid: pictures.returnToGrid()
        case .arrange(let arrangement): pictures.arrange(arrangement)
        case .adjust(let adjustment): pictures.adjust(adjustment)
        case .step(let step): editor?.step(step)
        }
    }

    // MARK: - Moving by a menu

    /// The places `key` offers for what is selected now; nil when it does nothing on the board.
    func choices(for key: BoardKey) -> MoveChoices? {
        switch action(for: key) {
        case .offerPlaces: selection.places
        case .offerSheets: editor?.sheets(for: selection)
        default: nil
        }
    }

    /// Makes `move`, which was chosen among the places `key` offers, unless that offers none by now.
    func move(_ move: BoardEditing.Move, by key: BoardKey) {
        guard takes(key) else { return }
        _ = editor?.make(move)
    }

    /// Opens the menu of the places `key` offers where what leads is, as assistive technology asks for it.
    private func offer(_ key: BoardKey) {
        guard let drawn, let frame = selection.leadFrame else { return }
        let (place, area) = (drawn.viewRect(of: frame), clearArea())
        let point = NSPoint(x: min(max(place.x, area.x), area.maxX), y: min(max(place.y, area.y), area.maxY))
        let choices = MoveMenu { [weak self] in self?.choices(for: key) } pick: { [weak self] in self?.move($0, by: key) }
        // The menu keeps its delegate for nobody, and runs until it is left: what asked for it is to hear first.
        DispatchQueue.main.async { [canvas] in
            let menu = NSMenu()
            menu.delegate = choices
            menu.popUp(positioning: nil, at: point, in: canvas)
            withExtendedLifetime(choices) {}
        }
    }

    private func focusCanvas() {
        if overlay.window?.firstResponder !== canvas { overlay.window?.makeFirstResponder(canvas) }
    }

    /// The view was moved or zoomed: what leads no longer goes back from filling it.
    func viewMoved() {
        selection.viewMoved()
    }

    /// Has the chip of `round` in view, which the keyboard came to.
    private func reveal(chipOf round: RoundID) {
        guard let band = selection.rounds.first(where: { $0.id == round })?.band else { return }
        canvas.reveal(band, in: clearArea())
    }

    // MARK: - The mouse

    /// A mark goes by the frame on the screen, which can be of another place than the one drawn last.
    func press(at point: ViewPoint, holding key: PressKey, clicks: Int) {
        endNudge()
        guard choice == .select else { return draw { $0.press(at: point, clicks: clicks, selection: &$1) } }
        guard let drawn, let board = presented, let press = whatLies(at: point) else { return }
        strokes.say(nil)
        switch press {
        case .wait: break
        case .mark(let mark):
            held.press(on: mark, handle: nil, at: point, in: board, clicks: clicks)
            select { $0.select(mark: mark) }
        case .handle(let mark, let handle):
            held.press(on: mark, handle: handle, at: point, in: board, clicks: clicks)
            announce(handle.name)
        case .place: select { $0.press(at: point, in: drawn, holding: key, clicks: clicks) }
        // What else floats over the board takes its own presses.
        case .control, .field, .comment, .chip: preconditionFailure("the board was pressed, and not \(press)")
        }
    }

    /// The board as the frame on the screen has it, or else as it was drawn last.
    var presented: DrawnBoard? {
        sheet.flatMap { ink.board(folder: $0.folder, sheet: $0.shown.id) } ?? drawn
    }

    /// What a press at `point` of the board takes in Select; nil before the first frame.
    private func whatLies(at point: ViewPoint) -> MarkPress? {
        guard let sheet, let board = presented else { return nil }
        return MarkPress.resolve(
            at: point, in: board, sheet: strokes.sheetToChange ?? sheet.shown, folder: sheet.folder, generation: canvas.expectedMarks,
            ink: ink, isInkComing: canvas.isInkComing, selected: selection.mark)
    }

    /// Gives how far the board moves with the pointer.
    func drag(to point: ViewPoint) -> ViewVector? {
        guard !strokes.isPressing else {
            draw { $0.drag(to: point, selection: &$1) }
            return nil
        }
        if held.isPressing {
            if let sheet, let board = presented { held.drag(to: point, in: board, on: sheetToChange, in: sheet.folder) }
            strokes.show(held.preview)
            showMark()
            return nil
        }
        guard let drawn else { return nil }
        var next = selection
        let distance = next.drag(to: point, in: drawn)
        // Only the rectangle selects. What lies over a board that is moved goes with its frames.
        if next.rectangle == selection.rectangle { selection = next } else { select { $0 = next } }
        carry(to: point)
        return distance
    }

    func release(at point: ViewPoint) {
        guard !strokes.isPressing else {
            strokes.finish(draw { $0.release(at: point, selection: &$1) })
            // The pointer says nothing of where it is while the button is down.
            return self.point(at: canvas.convert(NSPoint(x: point.x, y: point.y), to: nil))
        }
        if held.isPressing { return letGo(at: point) }
        guard let drawn, !drop(at: point, on: drawn) else { return }
        var doubleClicked: BoardPlace?
        select { doubleClicked = $0.release(at: point, in: drawn) }
        switch doubleClicked {
        case .image: perform(.toggleFit)
        case .band(let picture): edit(BoardObject.picture(picture))
        case .ground, nil: break
        }
        if selection.goesBack { canvas.jump { selection.goBack(in: $1) } }
    }

    /// The sheet to change a mark of; nil while none is changed.
    private var sheetToChange: BoardSheet? { changesMarks ? strokes.sheetToChange : nil }

    /// Lets go of the mark at `point`, and has written what came of that.
    private func letGo(at point: ViewPoint) {
        guard let sheet, let board = presented else { return held = HeldMark() }
        let outcome = held.release(at: point, in: board, on: sheetToChange, in: sheet.folder)
        switch outcome {
        case .change(let change): strokes.make(change, in: sheet.folder)
        case .refused(let reason): strokes.say(reason)
        case .edit, .nothing: break
        }
        strokes.show(held.preview)
        // The controls wait for the button, and the mark can be gone since.
        show()
        if case .edit(let mark) = outcome, selection.mark == mark { _ = take(.editMark) }
        self.point(at: canvas.convert(NSPoint(x: point.x, y: point.y), to: nil))
    }

    /// Lets go at `point` of the pictures or the round the mouse moves. False when it moves none, and when they go nowhere from
    /// there.
    private func drop(at point: ViewPoint, on drawn: DrawnBoard) -> Bool {
        guard let editor, editor.arrangesBoard else { return false }
        let held = selection
        var next = held
        _ = next.drag(to: point, in: drawn)
        guard next.isCarrying, let move = next.drop(at: point, in: drawn, over: spot(at: point)) else { return false }
        select { $0 = next }
        guard editor.make(move) else {
            select { $0 = held }
            return false
        }
        return true
    }

    /// What the mouse does on the chip of `round`: what it does on a picture, and a double-click has the label of the round
    /// typed.
    private func take(_ event: NSEvent, onChipOf round: RoundID) {
        // A stroke does not begin on one.
        guard choice == .select else { return }
        let place = canvas.convert(event.locationInWindow, from: nil)
        let point = ViewPoint(x: place.x, y: place.y)
        switch event.type {
        case .leftMouseDown:
            guard let drawn, canvas.cover == nil else { return }
            focusCanvas()
            select { $0.press(on: round, at: point, in: drawn, clicks: event.clickCount) }
        case .leftMouseDragged:
            _ = drag(to: point)
        default:
            let isDoubleClick = event.clickCount == 2 && selection.isClick(at: point)
            release(at: point)
            if isDoubleClick { edit(.round(round)) }
        }
    }

    /// Option went down or came up: with it, the edges of what the handle moves snap to those of the pictures around.
    func snap(_ isSnapping: Bool) {
        if pictures.isPressing, let board = presented { pictures.snap(isSnapping, in: board) }
    }

    /// What the mouse does on `handle` of the picture that leads: a drag moves the pictures selected, scales the one or moves an edge of its
    /// crop, and a click has the place, the scale or that edge typed.
    private func take(_ event: NSEvent, on handle: PictureHandle) {
        let place = canvas.convert(event.locationInWindow, from: nil)
        let point = ViewPoint(x: place.x, y: place.y)
        switch event.type {
        case .leftMouseDown:
            endNudge()
            if case .crop = handle {
                if canvas.cover == nil, let board = presented { pictures.press(handle, at: point, in: board) }
                return
            }
            // The second press of a double-click leaves the numbers that the first click opened.
            guard choice == .select, canvas.cover == nil, !pictures.isTyping, editor?.isAiming != true, editor?.arrangesBoard == true,
                  let board = presented
            else { return }
            focusCanvas()
            pictures.press(handle, at: point, in: board)
        case .leftMouseDragged:
            if let board = presented { pictures.drag(to: point, in: board, snapping: event.modifierFlags.contains(.option)) }
        default:
            guard pictures.isPressing else { return }
            pictures.release(at: point, in: presented, snapping: event.modifierFlags.contains(.option), onBoard: isOnBoard(point))
            show()
        }
    }

    /// Shows what the mouse moves with the pointer at `point` of the board, and where it would go; nothing once it moves nothing.
    private func carry(to point: ViewPoint?) {
        guard let drawn, selection.isCarrying, let point, let content = overlay.superview else {
            guard let carrying else { return }
            self.carrying = nil
            carrying.stack.removeFromSuperview()
            overlay.carry([])
            editor?.leaveSheets()
            offerHandles()
            return
        }
        let stack = carrying?.stack ?? pickUp(in: content)
        carrying = (point, stack)
        let spot = spot(at: point)
        overlay.show(gap: selection.gapBar(at: point, in: drawn, over: spot))
        let caption: String? = if case .sheet(_, let name) = spot { "Move to \(name)" } else { nil }
        stack.show(caption: caption, at: content.convert(NSPoint(x: point.x, y: point.y), from: canvas))
    }

    /// Has a shade over what the mouse begins to move, and gives what goes along with it, in `content`.
    private func pickUp(in content: NSView) -> MoveStack {
        let images = selection.carriedImages
        overlay.carry(images)
        let stack = MoveStack(of: images.count)
        content.addSubview(stack)
        offerHandles()
        return stack
    }

    /// The sheets scrolled under a pointer that did not move.
    func followSheets() {
        carry(to: carrying?.point)
    }

    /// What is under `point` of the board as somewhere to let go of what the mouse moves. The title row, and what is beside the
    /// sheets at the window's left, are no part of the board, also where they leave it to be seen.
    private func spot(at point: ViewPoint) -> BoardSelection.MoveSpot {
        let place = canvas.convert(NSPoint(x: point.x, y: point.y), to: nil)
        if let spot = editor?.spot(overSheetsAt: place) { return spot }
        return isOnBoard(point) ? .board : .elsewhere
    }

    /// Whether `point` of the board is in view, with nothing else over it.
    private func isOnBoard(_ point: ViewPoint) -> Bool {
        let hit = canvas.window?.view(at: canvas.convert(NSPoint(x: point.x, y: point.y), to: nil))
        return point.x >= canvas.viewport.coveredLeft && point.y >= canvas.viewport.coveredTop && (hit === canvas || overlay.isOnBoard(hit))
    }

    /// Gives up a press under way: what was selected before it is again.
    func cancelPress() {
        pictures.cancelPress()
        held.cancel()
        strokes.show(held.preview)
        select { $0.cancelPress() }
        draw { $0.cancel(selection: &$1) }
    }

    private func point(at point: NSPoint?) {
        pointer = point
        overlay.pointAt(choice == .select && !isCropping ? point.flatMap(round) : nil)
        strokes.point(at: choice == .select || editor?.isTypingNote == true ? nil : point.flatMap(pointOnCanvas))
        pointAtMark(at: point)
    }

    /// Has the pointer be a hand over a mark that a press there selects or changes, and the point of a path under it show.
    private func pointAtMark(at point: NSPoint?) {
        var isOnMark = false
        if choice == .select, !held.isPressing, sheet?.shown.marks.isEmpty == false, canvas.cover == nil, editor?.isAiming != true,
           editor?.isTypingNote != true, !strokes.isTyping, !isCropping {
            let place = point.flatMap(pointOnCanvas)
            overlay.point(at: place)
            switch place.flatMap(whatLies) {
            case .mark, .handle: isOnMark = true
            default: break
            }
        }
        // The cursor of a tool is the tool's, and that of a handle comes with it.
        if isOnMark {
            NSCursor.openHand.set()
        } else if hasHand, choice == .select {
            let handle = point.flatMap { overlay.window?.view(at: $0) } as? ScaleHandle
            (handle?.cursor ?? .arrow).set()
        }
        hasHand = isOnMark
    }

    /// Where `point` of the window is on the board; nil where something lies over that.
    private func pointOnCanvas(_ point: NSPoint) -> ViewPoint? {
        guard overlay.window?.view(at: point) === canvas else { return nil }
        let place = canvas.convert(point, from: nil)
        return ViewPoint(x: place.x, y: place.y)
    }

    /// The round whose first label band, or chip, is at `point` of the window, with nothing over it there.
    private func round(at point: NSPoint) -> RoundID? {
        guard let drawn, !overlay.isHidden, let hit = overlay.window?.view(at: point) else { return nil }
        if let chip = hit as? RoundChip { return chip.round.id }
        guard hit === canvas || hit is BoardHandle else { return nil }
        let place = canvas.convert(point, from: nil)
        return overlay.round(at: drawn.scenePoint(at: ViewPoint(x: place.x, y: place.y)))
    }
}

extension PressKey {
    init(_ flags: NSEvent.ModifierFlags) {
        self = flags.contains(.shift) ? .shift : flags.contains(.command) ? .command : .none
    }
}

extension BoardKey {
    /// The key of `event`, when it is one a board takes: with Command, Option or Control held none is.
    init?(_ event: NSEvent) {
        guard event.isPlainKey else { return nil }
        let extending = event.modifierFlags.contains(.shift)
        switch (event.specialKey, event.charactersIgnoringModifiers) {
        case (.leftArrow, _): self = .arrow(.left, extending: extending)
        case (.rightArrow, _): self = .arrow(.right, extending: extending)
        case (.upArrow, _): self = .arrow(.up, extending: extending)
        case (.downArrow, _): self = .arrow(.down, extending: extending)
        case (.carriageReturn, _), (.enter, _): self = .return
        case (.delete, _), (.deleteForward, _), (.backspace, _): self = .delete
        case (_, " "): self = .space
        case (_, "\u{1b}"): self = .escape
        default: return nil
        }
    }
}

extension NSEvent {
    /// Whether the key is pressed with none of the modifiers held that make a command of it. Shift is none of them.
    var isPlainKey: Bool { modifierFlags.isDisjoint(with: [.command, .option, .control]) }
}

extension NSWindow {
    /// What is in front at `point` of the window, in its content.
    func view(at point: NSPoint) -> NSView? {
        guard let contentView, let frame = contentView.superview else { return nil }
        return contentView.hitTest(frame.convert(point, from: nil))
    }

    /// Whether text that can be changed has the keyboard. Every key and every command of the Edit menu is then its own.
    var isTyping: Bool { (firstResponder as? NSTextView)?.isEditable ?? false }
}
