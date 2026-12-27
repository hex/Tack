import AppKit
import TackCore
import TackViewer

/// Has the mouse and the keys draw on the board of a window while a tool is chosen there. It shows each stroke until the marks on the
/// screen hold it, what the next one goes on, and beside the board the numbers of one that is typed or left to review. A note it only
/// begins: the window has that typed.
/// What is selected belongs to `SelectionController`, which hands it in where a stroke takes it out of the way or gives it back.
@MainActor
final class StrokeController {
    private static let inspectorWidth = 290.0
    /// Between the inspector and the picture of its stroke.
    private static let inspectorGap = 12.0

    private let canvas: CanvasView
    private let overlay: BoardOverlay
    private weak var editor: (any BoardEditor)?
    /// The part of the view where nothing lies over the board, which the inspector stays in.
    private let clearArea: () -> ViewRect
    private var drawing = StrokeDrawing()
    private var space: StrokeDrawing.Space?
    private var sheet: BoardSheet?
    /// The mark the mouse or an arrow key moves, as it is to be.
    private var moved: Mark?
    /// The marks of the sheet that the canvas leaves out, for what shows in their places.
    private var hidden: Set<MarkID> = []
    /// Marks that are to be back there as they were, and the painting from which on they are.
    private var returning: (marks: [StrokeDrawing.Preview], generation: Int)?
    /// Whether the pointer is on the board, and so the tool's.
    private var isPointed = false
    /// Holds the inspector over all that floats over the board but what the window says.
    private let place = FloatingView()
    private var inspector: StrokeInspector?
    /// The number of the draft it shows.
    private var inspected: Int?
    private var inspectorSize = NSSize.zero
    /// The board as it was drawn last; nil before the first time.
    private var drawn: DrawnBoard?
    /// Whether the window says why there was no mark.
    private var saysWhy = false
    /// Runs when an inspector came or went.
    var onInspect: () -> Void = {}

    init(over canvas: CanvasView, overlay: BoardOverlay, editor: any BoardEditor, clearArea: @escaping () -> ViewRect) {
        self.canvas = canvas
        self.overlay = overlay
        self.editor = editor
        self.clearArea = clearArea
    }

    /// Has the inspector lie over what is in `content` by now.
    func fill(_ content: NSView) {
        place.frame = content.bounds
        place.autoresizingMask = [.width, .height]
        content.addSubview(place)
        // The commands and the keys nothing in it takes go to the canvas, as with the controls.
        place.nextResponder = canvas
    }

    /// Goes on for the window whose place this one takes.
    func goOn(after drawing: StrokeDrawing) {
        self.drawing = StrokeDrawing(after: drawing)
    }

    /// What the window that takes this one's place goes on with.
    var handedOver: StrokeDrawing { drawing }

    // MARK: - The tool

    /// What the mouse does on the board.
    var choice: DrawingMode.Choice { drawing.choice }
    var target: MarkTarget { drawing.target }
    /// Whether a press on the board belongs to the tool, until the button is up.
    var isPressing: Bool { drawing.isPressing }

    func action(for command: DrawingMode.Command, holder: BoardFocus.Holder, isRowOpen: Bool) -> DrawingMode.Action {
        drawing.action(for: command, holder: holder, isRowOpen: isRowOpen)
    }

    func choose(_ choice: DrawingMode.Choice, selection: inout BoardSelection) {
        say(nil)
        drawing.choose(choice, selection: &selection)
        show()
    }

    func choose(_ target: MarkTarget) {
        say(nil)
        drawing.choose(target)
        show()
    }

    // MARK: - The board

    /// Takes the sheet the window shows now, and the board it is of. `isInDoubt` until a reading tells what came of the last write. On
    /// an empty sheet the window says why the tool is gone.
    func read(_ sheet: BoardSheet?, of board: BoardSnapshot?, isInDoubt: Bool, selection: inout BoardSelection) {
        let choice = choice
        if sheet?.id != self.sheet?.id {
            say(nil)
            returning = nil
        }
        self.sheet = sheet
        drawing.read(sheet, of: board, isInDoubt: isInDoubt, selection: &selection)
        if choice != .select, self.choice == .select, let sheet, BoardLayout(sheet).isEmpty { say(MarkRefusal.emptySheet.message) }
        show()
    }

    /// A frame of the board was drawn, and the overlay follows it.
    func follow(_ frame: DrawnBoard) {
        drawn = frame
        placeInspector()
    }

    /// A frame reached the screen. The stroke under the pointer goes by it.
    func present(_ frame: PresentedFrame, selection: inout BoardSelection) {
        let isBack = returning.map { frame.generation ?? 0 >= $0.generation } ?? false
        if isBack { returning = nil }
        if drawing.present(frame, selection: &selection) || isBack { showPreviews() }
    }

    /// Shows the strokes and the inspector as they are now.
    func show() {
        overlay.hasToolPointer = choice != .select
        if choice == .select { point(at: nil) }
        showPreviews()
        showInspector()
    }

    private func showPreviews() {
        hide()
        let moved = moved.map { [StrokeDrawing.Preview($0)] } ?? []
        overlay.show((returning?.marks ?? []) + drawing.previews + moved)
        overlay.show(noteBox: drawing.noteBox)
    }

    /// Has the canvas leave out the marks that show as they are to be. One that is given back as it was shows over the board until the
    /// canvas has it again.
    private func hide() {
        let hidden = drawing.replaced.union([moved?.id, editor?.typedNote].compactMap { $0 })
        guard hidden != self.hidden else { return }
        let back = self.hidden.subtracting(hidden).subtracting(drawing.previewed)
        self.hidden = hidden
        canvas.hide(hidden)
        let marks = sheet?.marks.filter { back.contains($0.id) } ?? []
        if !marks.isEmpty { returning = (marks.map(StrokeDrawing.Preview.init), canvas.expectedMarks ?? 0) }
    }

    // MARK: - Marks of the board

    /// The sheet as the change being written leaves it; nil while two wait.
    var sheetToChange: BoardSheet? { drawing.sheetToChange }
    var isWriting: Bool { drawing.isWriting }

    /// Shows `mark`, one of the sheet that the person moves, as it is to be, or none.
    func show(_ mark: Mark?) {
        guard mark != moved else { return }
        moved = mark
        showPreviews()
    }

    /// Has `change` of a mark of the board in `folder` written, or says why it is not.
    func make(_ change: MarkChange, in folder: FileID) {
        say(nil)
        drawing.send(change)
        if let reason = editor?.make(change, in: folder) {
            drawing.refused(change, because: reason)
            // Of a stroke that is left to review its numbers say why.
            if drawing.draft?.reason != reason { say(reason) }
        }
        show()
    }

    /// Has the numbers of `mark`, a stroke of the sheet shown, typed. One left to review is to be done with first.
    func edit(_ mark: MarkID) {
        guard drawing.edit(mark) else { return askToReview() }
        show()
    }

    // MARK: - The mouse

    func press(at point: ViewPoint, clicks: Int, selection: inout BoardSelection) {
        say(drawing.press(at: point, clicks: clicks, selection: &selection)?.message)
    }

    func drag(to point: ViewPoint, selection: inout BoardSelection) {
        drawing.drag(to: point, selection: &selection)
        showPreviews()
    }

    /// The button came up. What is left to do is for `finish`.
    func release(at point: ViewPoint, selection: inout BoardSelection) -> StrokeDrawing.Outcome {
        drawing.release(at: point, selection: &selection)
    }

    func cancel(selection: inout BoardSelection) {
        drawing.cancel(selection: &selection)
        showPreviews()
    }

    /// Has the window say `why` there is no mark, or that no longer with nil.
    func say(_ why: String?) {
        guard why != nil || saysWhy else { return }
        saysWhy = why != nil
        editor?.say(why)
    }

    /// Has the stroke of `outcome` written or its note typed, or says why there is no mark. What was said of a press where none can begin
    /// stays.
    func finish(_ outcome: StrokeDrawing.Outcome) {
        switch outcome {
        case .nothing: break
        case .note(let spot):
            say(nil)
            editor?.type(spot, in: drawing.noteStyle, isExact: false)
        case .refused(let error): say(error.message)
        case .write(let change, let folder):
            say(nil)
            if let reason = editor?.make(change, in: folder) { drawing.refused(change, because: reason) }
        }
        show()
    }

    /// Outlines what a stroke begun at `point` of the board goes on, names it, and has the pointer say whether one can begin there. Nil
    /// while the pointer is not on the board.
    func point(at point: ViewPoint?) {
        let next = point.flatMap(drawing.space)
        if next != space {
            space = next
            overlay.show(target: next?.frame, named: next.map(drawing.name) ?? "")
        }
        defer { isPointed = point != nil }
        if point != nil {
            (next == nil ? NSCursor.operationNotAllowed : choice == .note ? .iBeam : .crosshair).set()
        } else if isPointed {
            // What lies over the board shows the one there was.
            NSCursor.arrow.set()
        }
    }

    // MARK: - The numbers

    /// Whether a stroke is typed from the start.
    var isTyping: Bool { drawing.isTyping }

    /// Whether the numbers of a stroke show that did not get onto the board, for `reason` when one is given.
    func reviews(_ reason: String? = nil) -> Bool {
        guard inspector != nil, let why = drawing.draft?.reason else { return false }
        return reason == nil || reason == why
    }

    /// Whether a stroke of any sheet is left to review, and the sheet the next of them is on when another one shows.
    var hasReviews: Bool { drawing.hasReviews }
    var sheetToReview: SheetID? { drawing.sheetToReview }

    /// Whether `press` is in the inspector.
    func isInInspector(_ press: NSEvent) -> Bool {
        inspector.map { $0.bounds.contains($0.convert(press.locationInWindow, from: nil)) } ?? false
    }

    /// Has a mark of the tool typed, on the picture at `point` or else on the one the controls name. The keyboard goes to its first
    /// field, or to those of a stroke left to review.
    func type(at point: ViewPoint?, selection: inout BoardSelection) {
        let picture = target == .background ? nil : point.flatMap(drawing.space)?.panel ?? canvas.middlePicture
        guard target == .background || picture != nil else { return }
        guard choice == .note else { return drawing.type(on: picture, selection: &selection) }
        if let spot = drawing.beginNote(on: picture, selection: &selection) { editor?.type(spot, in: drawing.noteStyle, isExact: true) }
    }

    func takeKeyboard() {
        inspector?.takeKeyboard()
    }

    /// Applies the stroke typed, when there is one, and one that nothing was typed of goes. False when it is refused, which the inspector
    /// says: it is typed on then.
    func commit() -> Bool {
        guard drawing.isTyping else { return true }
        guard drawing.draft?.isTouched == true else {
            discard()
            return true
        }
        return apply()
    }

    @discardableResult
    private func apply() -> Bool {
        let outcome = drawing.apply()
        if case .refused(let error) = outcome {
            inspector?.refuse(error.message, at: error.field)
            return false
        }
        finish(outcome)
        return true
    }

    /// Gives up the stroke whose numbers show.
    func discard() {
        say(nil)
        drawing.discard()
        show()
    }

    /// Has the window say that a stroke is left to review, until one is applied or given up.
    func askToReview() {
        say("A stroke isn’t on the board. Apply or discard it first.")
    }

    /// Shows the inspector of the draft there is now, or none. A draft keeps the one it has, with all that is typed there.
    private func showInspector() {
        let draft = canvas.cover == nil ? drawing.draft : nil
        if let inspector, inspected != draft?.number {
            self.inspector = nil
            if inspector.hasKeyboard { canvas.window?.makeFirstResponder(canvas) }
            inspector.fade.show(false) { inspector.removeFromSuperview() }
            if draft == nil { onInspect() }
        }
        guard let draft else { return }
        if inspector == nil { open(draft) }
        inspector?.allowApply(drawing.canApply)
    }

    private func open(_ draft: StrokeDrawing.Draft) {
        let inspector = StrokeInspector(StrokeNumbers(draft)) { [weak self] text, field in
            self?.change { $0.setText(text, for: field) }
        } onAddPoint: { [weak self] in
            self?.change { $0.addPoint() }
        } places: { [weak self] in
            self?.sheet?.markPlaces ?? []
        } onRetarget: { [weak self] in
            self?.retarget(to: $0)
        } onApply: { [weak self] in
            self?.apply()
        } onCancel: { [weak self] in
            self?.discard()
        }
        self.inspector = inspector
        inspected = draft.number
        inspector.onResize = { [weak self] in self?.fitInspector() }
        place.addSubview(inspector)
        fitInspector()
        inspector.fade.show(true)
        if draft.reason == nil { inspector.takeKeyboard() }
        announce("\(draft.form.tool.name) on \(draft.place). \(draft.reason ?? "")")
        onInspect()
    }

    /// Does `change` to the stroke whose numbers show.
    private func change(_ change: (inout StrokeDrawing) -> Void) {
        change(&drawing)
        if let draft = drawing.draft { inspector?.show(StrokeNumbers(draft)) }
        showPreviews()
    }

    /// Has the stroke whose numbers show go onto `picture`, or onto the background with nil, and says what is to be corrected there.
    private func retarget(to picture: PanelID?) {
        var refusal: MarkFormError?
        change { drawing in
            do throws(MarkFormError) { try drawing.retarget(to: picture) } catch { refusal = error }
        }
        placeInspector()
        guard let draft = drawing.draft else { return }
        if let refusal {
            inspector?.refuse(refusal.message, at: refusal.field)
        } else if let field = draft.misplaced {
            inspector?.refuse("\(field.name) is outside the target. Correct it before applying.", at: field)
        } else {
            announce("\(draft.form.tool.name) on \(draft.place)")
        }
    }

    private func fitInspector() {
        guard let inspector else { return }
        let area = clearArea()
        let width = min(Self.inspectorWidth, area.width)
        inspectorSize = NSSize(width: width, height: inspector.fit(width: width, in: area.height))
        placeInspector()
    }

    /// Puts the inspector beside the picture of its stroke as that is now, or in the middle for the background and for a picture gone.
    private func placeInspector() {
        guard let inspector, let draft = drawing.draft else { return }
        let area = clearArea()
        let picture = drawn.flatMap { drawn in
            drawn.layout.placements.first { $0.panel.id == draft.form.panel }.map { drawn.viewRect(of: $0.imageFrame) }
        }
        let frame = area.place(
            ViewSize(width: inspectorSize.width, height: inspectorSize.height), beside: picture ?? area, gap: Self.inspectorGap)
        let next = place.backingAlignedRect(place.convert(NSRect(frame), from: canvas), options: .alignAllEdgesNearest)
        if inspector.frame != next { inspector.frame = next }
    }

    /// Takes what came of `edit`, which the window asked for.
    func ended(_ edit: BoardEdit, _ outcome: Result<WrittenBoard, EditRefusal>) {
        drawing.ended(edit, outcome)
        show()
    }
}
