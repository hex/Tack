import AppKit
import TackCore
import TackViewer

/// What a board's window does for the comments it shows and has typed.
@MainActor
protocol CommentsWindow: AnyObject {
    /// Shows `picture` on `sheet`, selected and in view at the same zoom.
    func reveal(_ picture: PanelID, on sheet: SheetID)
    /// Opens the card at the comment `number`, whose number on the board was pressed.
    func openComment(_ number: Int64)
    /// Has a comment typed on the picture selected.
    func commentOnPicture()
    /// Has the Open comment `number` typed again.
    func editComment(_ number: Int64)
    /// Has the person point at the picture of the Open comment `number` for its pin, and then has that typed again.
    func placePin(ofComment number: Int64)
    /// Takes the Open comment `number` off the board.
    func removeComment(_ number: Int64)
    /// Sends the Open comments, of a temporary board once it is saved.
    func sendComments()
    /// Puts the batch `number` on the clipboard as text. False when it is not there after.
    func copyBatch(_ number: Int64) -> Bool
    /// Puts `text` on the clipboard. False when it is not there after.
    func copy(_ text: String) -> Bool
    /// Takes what was done where a comment is typed.
    func take(_ event: CommentsController.TypingEvent)
}

/// The comments of the board in a window: the card with the list, how many are Open on the button of the controls, their
/// numbers on the board, on their pixels or beside the labels, and the one being typed beside its picture. The first three say
/// what the window's last reading has. While the card shows it also says whether a process waits for the board, and nothing
/// looks for one while it does not.
@MainActor
final class CommentsController {
    enum TypingEvent {
        /// These are the words typed now.
        case type(String)
        /// This is the pin typed now, nil for the whole picture.
        case place(PinEntry?)
        /// The person wants to point at the picture for the pin.
        case aim
        /// The person pointed at this pixel.
        case pick(CommentPixel)
        /// The person pressed beside the picture, and is told this.
        case miss(String)
        /// The person wants to draw on the picture, or with nil is done with that.
        case draw(BoardEditing.CommentDraft.Drawing?)
        /// These are the shapes drawn there now.
        case drawn([CommentDrawing])
        /// A shape was not drawn, and why. With nil that is not to be said any more.
        case notDrawn(String?)
        case apply
        case giveUp
    }

    private let canvas: CanvasView
    private let content: NSView
    private let overlay: BoardOverlay
    private let controls: BoardControls
    private weak var window: (any CommentsWindow)?
    /// The part of the canvas where nothing lies over the board.
    private let clearArea: () -> ViewRect
    /// Holds the card and what is typed; nil until one of them first shows.
    private var place: CommentsPlace?
    private lazy var card = CommentsCard { [weak self] in
        self?.close()
    } onFirst: { [weak self] in
        self?.window?.commentOnPicture()
    } onReveal: { [weak self] row in
        if let sheet = row.revealSheet { self?.window?.reveal(row.item.panel, on: sheet) }
    } onEdit: { [weak self] row in
        self?.window?.editComment(row.item.number)
    } onPlacePin: { [weak self] row in
        self?.window?.placePin(ofComment: row.item.number)
    } onRemove: { [weak self] row in
        self?.window?.removeComment(row.item.number)
    } onSend: { [weak self] in
        self?.window?.sendComments()
    } onCopy: { [weak self] in
        self?.window?.copyBatch($0) ?? false
    } onEscape: { [weak self] in
        self?.leave()
    } onChoose: { [weak self] in
        self?.overlay.chosenComment = $0
        self?.showDrawings()
    }

    private var list = CommentList.empty
    private var send = CommentSend()
    /// What `list` is of; nil until the window read its board.
    private var read: (folder: FileID, revision: Revision)?
    private var sheet: BoardSheet?
    /// The numbers on the board, and the sheet they were put on.
    private var numbered: (sheet: BoardSheet, groups: [PanelID: CommentList.Badges])?
    /// Whether the person has the card open, also while something covers the board.
    private(set) var isOpen = false
    /// The look for a process that waits for the board, while the card can be seen, and what it found.
    private var watch: (board: FileID, waiters: WaiterWatch)?
    private var waiter: CommentWaiter?
    /// Whether the window is in the Dock.
    var isMinimized = false {
        didSet { followWaiters() }
    }
    /// Whether one picture is selected, for the first comment.
    var hasPicture = false {
        didSet { if hasPicture != oldValue, isVisible { card.allowFirst(hasPicture) } }
    }

    /// The comment being typed, where, and what had the keyboard before.
    private var draft: BoardEditing.CommentDraft?
    private var editor: CommentEditor?
    private weak var before: NSResponder?
    /// Where the picture of that comment is on the sheet shown; nil when it is not on it.
    private var picture: SceneRect?
    /// The pixel what is typed lies beside: where the pin was as that began, or as the person placed it last. While the pixel
    /// is typed in it, it stays where it is.
    private var anchor: CommentPixel?
    /// Shows the pin of that comment, and has the person point at the picture for it.
    private var aimView: AimView?
    /// What had the keyboard where the comment is typed, as the person began to point or to draw.
    private var part: CommentEditor.Part?
    /// The person draws on that picture; nil while they do not.
    private var session: CommentDrawingSession?
    private var bar: DrawingBar?
    private var inspector: StrokeInspector?
    /// Where the pointer is while it draws a shape.
    private var pointer: ViewPoint?
    /// Whether the window says why a shape was not drawn.
    private var saysWhy = false
    /// Gives the board as it is on the screen; nil before it is.
    var presented: () -> DrawnBoard? = { nil }

    /// Shows the comments over `canvas` in `content`: their numbers in `overlay`, and the card right above `controls`.
    init(
        over canvas: CanvasView, in content: NSView, overlay: BoardOverlay, controls: BoardControls, window: any CommentsWindow,
        clearArea: @escaping () -> ViewRect
    ) {
        self.canvas = canvas
        self.content = content
        self.overlay = overlay
        self.controls = controls
        self.window = window
        self.clearArea = clearArea
    }

    // MARK: - The board

    /// Takes the board the window shows and the sheet of it, after each reading of the one and each choice of the other.
    func read(_ shown: BoardSnapshot, sheet: BoardSheet?) {
        self.sheet = sheet
        if read?.folder != shown.folderID || read?.revision != shown.board.revision {
            let next = CommentList(of: shown.board)
            // One read while the person is elsewhere is on the badge of the Dock icon.
            if read?.folder == shown.folderID, content.window?.isKeyWindow == true, let answers = next.answers(since: list) {
                announce(answers)
            }
            list = next
            read = (shown.folderID, shown.board.revision)
        }
        findPicture()
        showNumbers()
        showDrawings()
        showCard()
    }

    /// Whether a comment is on a pixel of a picture of the board or has something drawn on it, and whether the person has that away.
    var hasPinsOrDrawings: Bool { list.hasPins || list.hasDrawings }
    var hidesPins: Bool {
        get { overlay.hidesPins }
        set {
            overlay.hidesPins = newValue
            showDrawings()
        }
    }

    /// How the pictures lay when the parts of theirs that show were worked out for that.
    private var drawingsLayout: BoardLayout?

    /// Shows what is drawn on the picture of the comment typed, or else of the one chosen on the card while the person has that open.
    private func showDrawings() {
        let (layout, isCovered) = (canvas.drawnLayout, canvas.cover != nil)
        drawingsLayout = layout
        let drawings: CommentProjection? = if let session {
            CommentProjection(session, in: layout)
        } else if let draft {
            CommentProjection(draft, in: layout, hidesPins: hidesPins, allSheets: isCovered)
        } else if isOpen, let row = overlay.chosenComment.flatMap(list.row) {
            CommentProjection(row, in: layout, hidesPins: hidesPins, allSheets: isCovered)
        } else {
            nil
        }
        overlay.show(comment: drawings)
    }

    /// Puts the numbers on the board, only where they are others than before or the pictures lie elsewhere.
    private func showNumbers() {
        let groups = sheet.map { list.badges(on: $0.id) } ?? [:]
        guard groups != numbered?.groups ?? [:] || !groups.isEmpty && sheet != numbered?.sheet else { return }
        numbered = sheet.map { ($0, groups) }
        overlay.showComments(groups) { [weak self] in self?.window?.openComment($0) }
    }

    // MARK: - The card

    /// Whether the card can be seen in its window. Where it and what is typed have no room side by side it is away meanwhile, and
    /// so it is while the person points at a picture or draws on it.
    private var isVisible: Bool {
        isOpen && read != nil && canvas.cover == nil && draft?.aim == nil && draft?.drawing == nil
            && (draft == nil || canvas.bounds.width - room.left >= CommentsPlace.roomForBoth)
    }

    func open() {
        isOpen = true
        showDrawings()
        showCard(fading: true)
    }

    /// Opens the card with the comment `number` chosen, which gets the keyboard.
    func open(at number: Int64) {
        open()
        if isVisible { card.takeKeyboard(at: number) }
    }

    /// Chooses the comment `number` on the card, when that is there.
    func choose(_ number: Int64) {
        if isVisible { card.choose(number) }
    }

    func close() {
        leave()
        isOpen = false
        send.forget()
        showDrawings()
        showCard(fading: true)
    }

    /// Something covers the canvas, or no longer does: the card goes with the rest of what lies over the board, and is back
    /// with it.
    func followCover() {
        showDrawings()
        showCard()
    }

    /// Shows the comments as they are now, on the card when it can be seen. `fading` when it is the person who opens or closes
    /// that.
    private func showCard(fading: Bool = false) {
        controls.showComments(open: list.open.count, cardShown: isOpen || draft != nil, opening: draft?.drawing == nil)
        followWaiters()
        let isVisible = isVisible
        if isVisible {
            card.show(list, sheet: sheet?.id, waiter: waiter, message: send.message(in: list), pending: send.isPending)
            card.allowFirst(hasPicture)
            placeOfComments().card = card
        }
        guard place?.card != nil, card.fade.isShown != isVisible else { return }
        // It comes in at its own size, and what is typed goes where there is room then.
        place?.needsLayout = true
        content.layoutSubtreeIfNeeded()
        if fading { card.fade.show(isVisible) } else { card.fade.jump(to: isVisible) }
    }

    private func placeOfComments() -> CommentsPlace {
        if let place { return place }
        let place = CommentsPlace(over: canvas, clearArea: clearArea)
        place.fill(content, above: controls)
        place.room = room
        self.place = place
        return place
    }

    /// Gives the keyboard to the board when the card has it.
    private func leave() {
        if hasKeyboard { card.window?.makeFirstResponder(canvas) }
    }

    /// Whether the card has the keyboard.
    var hasKeyboard: Bool { place?.card != nil && card.hasKeyboard }

    /// The Open comment chosen on the card; nil when none is.
    var chosenOpen: Int64? { place?.card == nil ? nil : card.chosenOpen }

    /// The Open comments are being sent.
    func sends() {
        _ = send.begin(list)
        showCard()
    }

    /// Takes what came of that: the batch is copied for the chat when no agent takes it at once.
    func sent(_ outcome: Result<SentBoard, EditRefusal>) {
        if let copy = send.ended(outcome) { send.copied(window?.copy(copy.message) ?? false, batch: copy.batch) }
        showCard()
    }

    /// Looks for a process that waits for the board shown while the card can be seen.
    private func followWaiters() {
        let board = isVisible && !isMinimized ? read?.folder : nil
        guard watch?.board != board else { return }
        watch?.waiters.stop()
        waiter = nil
        watch = board.map { board in
            (board, WaiterWatch(board) { [weak self] in
                self?.waiter = $0
                self?.showCard()
            })
        }
    }

    /// The window closes.
    func stop() {
        isOpen = false
        followWaiters()
        show(nil)
    }

    // MARK: - The comment being typed

    /// Shows `next`, the comment being typed, beside its pin or its picture, or none. As it opens it gets the keyboard. That goes,
    /// when it still has it at the end, to the row of the comment `number` when this was written, or else back to what had it
    /// before. While the person points at the picture or draws on it what is typed is out of the way, and it is back as it was after.
    func show(_ next: BoardEditing.CommentDraft?, written number: Int64? = nil) {
        let last = draft
        if last == nil, next != nil { before = content.window?.firstResponder }
        draft = next
        defer { showDrawings() }
        guard let next else { return end(written: number) }
        showPin(of: next)
        let wasAway = last?.aim != nil || last?.drawing != nil
        guard next.aim == nil, next.drawing == nil else {
            if !wasAway { leaveWords() }
            if next.aim != nil, !wasAway {
                announce("Click a pixel of \(name(of: next)). Press Return to type it, or Escape to cancel.")
            }
            if next.drawing != last?.drawing { followDrawing(of: next) }
            return
        }
        if last?.drawing != nil { endDrawing() }
        if last == nil || last?.aim != nil { anchor = try? next.pixel() }
        guard let editor else { return begin(next) }
        editor.show(next)
        if wasAway { goOn(in: editor) }
        if next.isWriting != last?.isWriting { editor.show(writing: next.isWriting) }
    }

    private func name(of draft: BoardEditing.CommentDraft) -> String { sheet?.name(of: draft.picture) ?? "Picture" }

    private func showPin(of draft: BoardEditing.CommentDraft) {
        // One written while it was not known yet can have got another number.
        if aimView?.number != draft.number {
            aimView?.removeFromSuperview()
            let view = AimView(for: draft.number, on: draft.picture, over: canvas) { [weak self] in
                self?.window?.take(.pick($0))
            } onMiss: { [weak self] in
                self?.window?.take(.miss($0))
            } onStroke: { [weak self] in
                self?.draw($0)
            }
            view.fill(content, above: overlay)
            aimView = view
            overlay.typedComment = draft.number
        }
        aimView?.show((try? draft.pixel()) ?? nil, for: draft.aim != nil ? .point : draft.drawing != nil ? .draw : nil)
    }

    /// Has the board alone there for the person to point at or to draw on. The board gets the keyboard, whose Return and Escape the
    /// window takes.
    private func leaveWords() {
        part = editor?.part
        content.window?.makeFirstResponder(canvas)
        editor?.takeBackRefusal()
        editor?.fade.show(false)
        showCard(fading: true)
    }

    /// The person pointed or drew, or gave that up: what is typed is back.
    private func goOn(in editor: CommentEditor) {
        showCard(fading: true)
        place?.needsLayout = true
        content.layoutSubtreeIfNeeded()
        editor.fade.show(true)
        editor.takeKeyboard(at: part ?? .words)
    }

    /// Has the keyboard go to `part` of what is typed.
    func takeKeyboard(at part: CommentEditor.Part) {
        editor?.takeKeyboard(at: part)
    }

    /// Gives up a press on the picture the person points at or draws on.
    func cancelPress() {
        aimView?.cancelPress()
        change { $0.cancelPress() }
    }

    private func begin(_ draft: BoardEditing.CommentDraft) {
        let editor = CommentEditor(picture: name(of: draft), draft: draft) { [weak self] in
            self?.window?.take(.type($0))
        } onPlace: { [weak self] in
            self?.window?.take(.place($0))
        } onAim: { [weak self] in
            self?.window?.take(.aim)
        } onDraw: { [weak self] in
            self?.window?.take(.draw($0))
        } onRemove: { [weak self] in
            self?.removeShape(at: $0)
        } onApply: { [weak self] _ in
            self?.window?.take(.apply)
        } onCancel: { [weak self] in
            self?.window?.take(.giveUp)
        }
        self.editor = editor
        findPicture()
        let place = placeOfComments()
        place.editor = editor
        // The card goes where it leaves no room.
        showCard(fading: true)
        content.layoutSubtreeIfNeeded()
        editor.fade.show(true)
        editor.takeKeyboard()
    }

    private func end(written number: Int64?) {
        guard let aimView else { return }
        endDrawing()
        let hadKeyboard = aimView.task != nil ? content.window?.firstResponder === canvas : editor?.hasKeyboard == true
        aimView.show(nil, for: nil)
        aimView.removeFromSuperview()
        self.aimView = nil
        overlay.typedComment = nil
        let editor = editor
        self.editor = nil
        place?.editor = nil
        if let editor, editor.fade.isShown {
            editor.fade.show(false) { editor.removeFromSuperview() }
        } else {
            // One already away while the person pointed has no fade to end.
            editor?.removeFromSuperview()
        }
        showCard(fading: true)
        guard hadKeyboard else { return }
        if let number { return open(at: number) }
        let isThere = (before as? NSView).map { $0.window != nil && !$0.isHiddenOrHasHiddenAncestor } ?? false
        content.window?.makeFirstResponder(isThere ? before : canvas)
    }

    // MARK: - Drawing on its picture

    /// Has the person draw as `next` says.
    private func followDrawing(of next: BoardEditing.CommentDraft) {
        session = CommentDrawingSession(next)
        guard let session else { preconditionFailure("comment \(next.number) is not drawn on") }
        let place = placeOfComments()
        if session.tool != nil, bar == nil {
            announce("\(session.ink.title). Drag on \(name(of: next)). Press Return to type the numbers, or Escape when you are done.")
        }
        if bar == nil {
            let bar = DrawingBar(session.ink.title) { [weak self] in
                self?.choose($0)
            } onDone: { [weak self] in
                self?.finishDrawing()
            }
            self.bar = bar
            place.bar = bar
        }
        showBar()
        place.needsLayout = true
        content.layoutSubtreeIfNeeded()
        bar?.fade.show(true)
        showInspector()
    }

    private func endDrawing() {
        session = nil
        pointer = nil
        say(nil)
        showInspector()
        place?.bar = nil
        if let bar { bar.fade.show(false) { bar.removeFromSuperview() } }
        bar = nil
    }

    private func showBar() {
        guard let session else { return }
        bar?.show(session.tool, canAdd: session.ink.canAdd || session.ink.isCapturing)
    }

    private func say(_ why: String?) {
        guard why != nil || saysWhy else { return }
        saysWhy = why != nil
        window?.take(.notDrawn(why))
    }

    /// Does `change` to what the person draws, and gives the shapes there are then to the comment. False when it was refused, which is
    /// said, beside the numbers when these are typed.
    @discardableResult
    private func change(_ change: (inout CommentDrawingSession) throws(MarkFormError) -> Void) -> Bool {
        guard var next = session else { return true }
        var refusal: MarkFormError?
        do throws(MarkFormError) { try change(&next) } catch { refusal = error }
        session = next
        if next.ink.drawings != draft?.drawings { window?.take(.drawn(next.ink.drawings)) }
        showBar()
        showInspector()
        showDrawings()
        guard let refusal else { return true }
        if let inspector { inspector.refuse(refusal.message, at: refusal.field) } else { say(refusal.message) }
        return false
    }

    /// Draws with the mouse, by the board as the screen has it.
    private func draw(_ stroke: AimView.Stroke) {
        guard let board = presented() else { return }
        switch stroke {
        case .press(let point):
            pointer = point
            say(nil)
            change { session throws(MarkFormError) in try session.press(at: point, in: board) }
        case .drag(let point):
            pointer = point
            change { session throws(MarkFormError) in try session.move(to: point, in: board) }
        case .release(let point):
            pointer = nil
            change { session throws(MarkFormError) in try session.release(at: point, in: board) }
        }
    }

    /// Has the numbers of the next shape typed.
    func typeShape() {
        say(nil)
        change { session throws(MarkFormError) in try session.type() }
    }

    /// Escape gives up the shape under the pointer, or the numbers typed, and else ends drawing.
    func giveUpShape() {
        var isDone = false
        change { isDone = $0.giveUp() }
        if isDone { window?.take(.draw(nil)) }
    }

    private func applyShape() {
        var isDone = false
        let isApplied = change { session throws(MarkFormError) in isDone = try session.apply() }
        if isApplied, isDone { window?.take(.draw(nil)) }
    }

    /// Applies the numbers of a shape before the person goes on to something else. False when they are refused, and typed on.
    func settleDrawing() -> Bool {
        change { session throws(MarkFormError) in try session.settle() }
    }

    private func finishDrawing() {
        if settleDrawing() { window?.take(.draw(nil)) }
    }

    /// Has the next shape be of `tool`.
    private func choose(_ tool: CommentDrawingDraft.Tool) {
        if settleDrawing() { window?.take(.draw(.adding(tool))) } else { showBar() }
        // Numbers that are wrong keep the keyboard.
        if inspector == nil { content.window?.makeFirstResponder(canvas) }
    }

    private func removeShape(at index: Int) {
        guard var ink = draft.map(CommentDrawingDraft.init) else { return }
        ink.remove(at: index)
        window?.take(.drawn(ink.drawings))
    }

    /// Shows the numbers being typed, beside the picture, or none.
    private func showInspector() {
        guard let session, let typed = session.typed, let draft else {
            guard let inspector else { return }
            self.inspector = nil
            place?.inspector = nil
            if inspector.hasKeyboard { content.window?.makeFirstResponder(canvas) }
            inspector.fade.show(false) { inspector.removeFromSuperview() }
            return
        }
        let numbers = StrokeNumbers(name: typed.name, place: name(of: draft), form: typed.form)
        if let inspector { return inspector.show(numbers) }
        let inspector = StrokeInspector(numbers) { [weak self] text, field in
            self?.change { $0.setText(text, for: field) }
        } onApply: { [weak self] in
            self?.applyShape()
        } onCancel: { [weak self] in
            self?.giveUpShape()
        }
        self.inspector = inspector
        let place = placeOfComments()
        place.inspector = inspector
        content.layoutSubtreeIfNeeded()
        inspector.fade.show(true)
        inspector.takeKeyboard()
        announce("\(numbers.name) on \(numbers.place)")
    }

    // MARK: - What is typed

    /// Says beside what is typed why it was not written. The words get the keyboard again, or else the `part` to correct.
    func refuse(_ reason: String, at part: CommentEditor.Part = .words) {
        editor?.show(writing: false, refusal: reason, at: part)
    }

    /// Has what an input method composes be part of what is typed, before that is committed.
    func endComposition() {
        editor?.endComposition()
    }

    /// Whether `press` is where the comment is typed.
    func isInEditor(_ press: NSEvent) -> Bool {
        guard let editor else { return false }
        return editor.bounds.contains(editor.convert(press.locationInWindow, from: nil))
    }

    /// A picture that is gone leaves what is typed where it is.
    private func findPicture() {
        guard let draft, let found = canvas.layout.placements.first(where: { $0.panel.id == draft.picture }) else { return }
        picture = found.imageFrame
    }

    /// A frame of the sheet shown was drawn: what is typed goes with its pin or its picture.
    func follow(_ drawn: DrawnBoard) {
        aimView?.follow(drawn)
        // The pictures can be held elsewhere, or not any more.
        if drawingsLayout?.sharesGeometry(with: drawn.layout) == false { showDrawings() }
        // The board can have moved under the pointer.
        if session?.ink.isCapturing == true, let pointer { draw(.drag(pointer)) }
        guard editor != nil, let draft, let picture else { return }
        place?.pin = anchor.flatMap { drawn.pinRoom(at: $0, on: draft.picture) }
        place?.picture = drawn.viewRect(of: picture)
    }

    // MARK: - The room

    /// How far from the window's left and bottom edges the card keeps, for what lies there.
    var room = (left: 0.0, bottom: 0.0) {
        didSet {
            place?.room = room
            // The window can have got too narrow for both, or wide enough.
            if draft != nil { showCard() }
        }
    }

    /// How far from the window's right edge the card reaches, with the room beside it; nil while it cannot be seen.
    var reach: Double? { isVisible ? place?.reach : nil }
    /// How far down from the title row reaches what says that the person draws.
    var barReach: Double { place?.barReach ?? 0 }
}
