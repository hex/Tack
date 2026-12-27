import AppKit
import TackCore
import TackViewer

/// Has the pictures selected placed on the sheet, and one scaled or cropped: with the handles of the one that leads, in numbers beside it,
/// or by a command. The canvas shows them as they would lie, and the board gets one change once that is settled.
/// What is selected belongs to `SelectionController`, which hands it in.
@MainActor
final class PictureController {
    private static let inspectorWidth = 232.0
    /// Between the inspector and the picture.
    private static let inspectorGap = 12.0
    /// And the crop being chosen, whose handles reach over it.
    private static let cropGap = 22.0

    private let canvas: CanvasView
    private let overlay: BoardOverlay
    private weak var editor: (any BoardEditor)?
    /// The part of the view where nothing lies over the board, which the inspector stays in.
    private let clearArea: () -> ViewRect
    private var held = HeldPictures()
    private var selection = BoardSelection()
    private var sheet: (shown: BoardSheet, folder: FileID)?
    /// Holds the inspector over all that floats over the board but what the window says.
    private let place = FloatingView()
    private var inspector: PictureInspector?
    private var inspectorSize = NSSize.zero
    private var drawn: DrawnBoard?
    /// What to say once the change being written is on the board; nil while none is.
    private var report: PictureReport?
    /// Whether the window says why nothing was placed.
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

    // MARK: - The board

    /// Whether the pictures lie elsewhere for now than the board has them.
    var isHolding: Bool { held.preview != nil }
    var isPressing: Bool { held.isPressing }
    var isTyping: Bool { held.isTyping }
    var isCropping: Bool { held.isCropping }

    /// Takes the sheet the window shows now, of the board in `folder`.
    func read(_ shown: BoardSheet?, in folder: FileID?) {
        sheet = shown.flatMap { shown in folder.map { (shown, $0) } }
        if shown == nil { drawn = nil }
        let wasCropping = held.isCropping
        held.read(shown, in: folder)
        if wasCropping, !held.isCropping { say(HeldPictures.changed) }
        show()
    }

    /// Takes what is selected. The one that leads has its handles while `isOffered`.
    func show(_ selection: BoardSelection, isOffered: Bool) {
        self.selection = selection
        let lead: PanelID? = if isOffered, case .picture(let picture) = selection.lead { picture } else { nil }
        overlay.show(handlesOf: lead, isAlone: selection.pictures.count == 1)
    }

    /// A frame of the board was drawn, and the inspector and the lines where edges snapped go with it.
    func follow(_ frame: DrawnBoard) {
        drawn = frame
        overlay.show(guides: held.guideLines(in: frame.layout), on: frame)
        placeInspector()
    }

    /// Shows the pictures and the numbers as they are now.
    func show() {
        // With the pictures drawn where they are, no frame comes to take the lines away or bring them.
        if !canvas.hold(held.preview), let drawn { overlay.show(guides: held.guideLines(in: drawn.layout), on: drawn) }
        if !held.isPressing { overlay.hold(nil) }
        showCrop()
        guard held.isTyping, let name = held.name else { return closeInspector() }
        inspector?.show(name, held.text)
        inspector?.update(reason: held.reason)
        if held.isCropping { placeInspector() }
    }

    private func showCrop() {
        let crop = held.crop
        canvas.show(whole: crop?.source)
        overlay.show(crop: crop.map { (whole: $0.source.frame, kept: $0.kept) })
        guard crop != nil else { return }
        for view in overlay.cropFrame.handles { view.cell?.setAccessibilityValue(held.words(for: view.handle)) }
    }

    // MARK: - The handles

    /// The button went down on `handle` at `point` of `board`, the frame on the screen.
    func press(_ handle: PictureHandle, at point: ViewPoint, in board: DrawnBoard) {
        guard let sheet else { return }
        say(nil)
        let isPressed: Bool
        switch handle {
        case .move: isPressed = held.press(at: point, in: board, on: selection, of: sheet.shown, in: sheet.folder)
        case .scale: isPressed = held.pressCorner(at: point, in: board, on: selection, of: sheet.shown, in: sheet.folder)
        case .crop(let edge): return held.press(edge, at: point, in: board)
        }
        if isPressed { overlay.hold(handle) }
    }

    func drag(to point: ViewPoint, in board: DrawnBoard, snapping: Bool) {
        held.drag(to: point, in: board, snapping: snapping)
        show()
    }

    /// Has the edges snap from now on, or no longer, with the pointer where it is.
    func snap(_ isSnapping: Bool, in board: DrawnBoard) {
        held.snap(isSnapping, in: board)
        show()
    }

    /// The frame on the screen is `board` now.
    func followPress(on board: DrawnBoard) {
        held.follow(board)
        show()
    }

    /// The button came up at `point` of `board`, or without a frame of the sheet shown.
    func release(at point: ViewPoint, in board: DrawnBoard?, snapping: Bool, onBoard: Bool) {
        guard held.isPressing else { return }
        overlay.hold(nil)
        guard let board else { return cancelPress() }
        finish(held.release(at: point, in: board, snapping: snapping, onBoard: onBoard))
    }

    /// Gives up a press of a handle under way, which goes back with the picture. A crop goes on with what it was at the press.
    func cancelPress() {
        guard held.isPressing else { return }
        held.cancelPress()
        show()
    }

    // MARK: - The numbers and the commands

    /// Has the place of the picture that leads typed.
    func type() {
        guard let sheet, held.type(selection, of: sheet.shown, in: sheet.folder) else { return }
        say(nil)
        openInspector()
    }

    /// Has the scale of the picture selected alone typed.
    func typeScale() {
        guard let sheet, held.typeScale(selection, of: sheet.shown, in: sheet.folder) else { return }
        say(nil)
        openInspector()
    }

    /// Has the part of the picture selected alone chosen that shows.
    func crop() {
        guard let sheet, held.crop(selection, of: sheet.shown, in: sheet.folder) else { return }
        say(nil)
        show()
        openInspector()
    }

    /// Has the edge typed that `handle` of the crop is on.
    func type(_ handle: CropDrag.Handle) {
        if let field = held.field(for: handle) { inspector?.takeKeyboard(at: field) }
    }

    /// Moves what `handle` of the crop is on by a pixel of the image, and says where it is then.
    func nudge(_ direction: FlipDirection, _ handle: CropDrag.Handle) {
        let before = held.words(for: handle)
        finish(held.nudge(direction, handle))
        if let words = held.words(for: handle), words != before { announce(words) }
    }

    /// Has the inspector say that the crop is to be applied or given up before anything else.
    func askToFinishCrop() { inspector?.refuse(HeldPictures.cropFirst, at: nil) }

    func returnToGrid() {
        guard let sheet else { return }
        say(nil)
        finish(held.returnToGrid(selection, of: sheet.shown, in: sheet.folder))
    }

    func arrange(_ arrangement: PictureArrangement) {
        guard let sheet else { return }
        say(nil)
        finish(held.arrange(arrangement, selection, of: sheet.shown, in: sheet.folder))
    }

    func adjust(_ adjustment: PictureAdjustment) {
        guard let sheet else { return }
        say(nil)
        finish(held.adjust(adjustment, selection, of: sheet.shown, in: sheet.folder))
    }

    /// Gives up the numbers typed.
    func discard() {
        held.cancel()
        show()
    }

    /// Applies the numbers typed, when there are some, before something else is done. False when they are refused, which the inspector says:
    /// they are typed on then. A crop is applied by itself alone: one that would change something stays, and asks for that.
    func commit() -> Bool {
        guard held.isCropping else { return apply() }
        guard held.isTouched else {
            discard()
            return true
        }
        askToFinishCrop()
        return false
    }

    /// Applies the numbers typed or the crop chosen. False when that is refused.
    @discardableResult
    func apply() -> Bool {
        guard held.isTyping else { return true }
        guard !held.isTouched || editor?.arrangesBoard == true else {
            let deed = held.isCropping ? "crop" : held.fields == [.scale] ? "scale" : "move"
            inspector?.refuse("Couldn’t \(deed) the picture now. Try again in a moment.", at: nil)
            return false
        }
        return finish(held.apply())
    }

    /// Whether `press` is in the inspector.
    func isInInspector(_ press: NSEvent) -> Bool {
        inspector.map { $0.bounds.contains($0.convert(press.locationInWindow, from: nil)) } ?? false
    }

    private func openInspector() {
        guard let name = held.name else { return }
        closeInspector()
        let inspector = PictureInspector(for: held.fields) { [weak self] text, field in
            self?.held.setText(text, for: field)
            self?.show()
        } onApply: { [weak self] in
            self?.apply()
        } onCancel: { [weak self] in
            self?.discard()
        }
        self.inspector = inspector
        inspector.onResize = { [weak self] in self?.fitInspector() }
        inspector.show(name, held.text)
        place.addSubview(inspector)
        fitInspector()
        inspector.fade.show(true)
        inspector.takeKeyboard()
        onInspect()
    }

    private func closeInspector() {
        guard let inspector else { return }
        self.inspector = nil
        if inspector.hasKeyboard { canvas.window?.makeFirstResponder(canvas) }
        inspector.fade.show(false) { inspector.removeFromSuperview() }
        onInspect()
    }

    private func fitInspector() {
        guard let inspector else { return }
        let width = min(Self.inspectorWidth, clearArea().width)
        inspectorSize = NSSize(width: width, height: inspector.fit(width: width))
        placeInspector()
    }

    /// Puts the inspector beside where the board has the picture, so that it stays while the numbers move that.
    private func placeInspector() {
        // It does not get out of the way of a handle before the mouse let go of that.
        guard let inspector, !(held.isCropping && held.isPressing) else { return }
        let area = clearArea(), size = ViewSize(width: inspectorSize.width, height: inspectorSize.height)
        let frame: ViewRect
        if let drawn, let crop = held.crop {
            frame = area.place(size, clearOfCrop: drawn.viewRect(of: crop.kept), of: drawn.viewRect(of: crop.source.frame), gap: Self.cropGap)
        } else {
            let picture = drawn.flatMap { drawn in selection.leadFrame.map(drawn.viewRect) }
            frame = area.place(size, beside: picture ?? area, gap: Self.inspectorGap)
        }
        let next = place.backingAlignedRect(place.convert(NSRect(frame), from: canvas), options: .alignAllEdgesNearest)
        if inspector.frame != next { inspector.frame = next }
    }

    // MARK: - What comes of it

    /// Does what `outcome` says. False when it is refused.
    @discardableResult
    private func finish(_ outcome: HeldPictures.Outcome) -> Bool {
        var isDone = true
        switch outcome {
        case .nothing: break
        case .type:
            type()
            return true
        case .typeScale:
            typeScale()
            return true
        case .typeEdge(let field):
            show()
            inspector?.takeKeyboard(at: field)
            return true
        case .refused(let reason, let field):
            // Shown after the numbers as they are by now, which the reason need not be about.
            show()
            if held.isTyping { inspector?.refuse(reason, at: field) } else { say(reason) }
            return false
        case .change(let change, let report):
            guard let sheet else { preconditionFailure("a change of pictures is of a sheet shown") }
            self.report = report
            if let reason = editor?.make(change, in: sheet.folder) {
                isDone = false
                self.report = nil
                held.ended(isMade: false)
                say(reason)
            }
        }
        show()
        return isDone
    }

    /// Takes what came of `edit`, which the window asked for.
    func ended(_ edit: BoardEdit, _ outcome: Result<WrittenBoard, EditRefusal>) {
        // An edit undone or made again says where the picture lies once that shows.
        guard case .picture = edit.change, edit.selects == nil, let report else { return }
        self.report = nil
        if case .success(let written) = outcome {
            held.ended(isMade: true)
            if let words = report.words(on: written) { announce(words) }
        } else {
            held.ended(isMade: false)
        }
        show()
    }

    /// Has the window say `why` nothing was placed, or that no longer with nil.
    private func say(_ why: String?) {
        guard why != nil || saysWhy else { return }
        saysWhy = why != nil
        editor?.say(why)
    }
}
