import AppKit
import TackCore
import TackViewer

/// What lies over a board of what is selected on it: a line around each picture selected, or around the round, the handles of the mark,
/// those of the picture that leads, the rectangle being drawn with the mouse, the chips of the rounds and the field in which a label is
/// typed, and while the mouse moves pictures or a round, a shade over them where they are and a bar where they would go in. While a tool
/// draws, it shows the strokes that are not among the marks yet, and a line around what the next one goes on, with the name of that. It
/// goes with the board as that is moved and zoomed: what shows with each frame, and a chip that does not once the board rests, so that a
/// sheet of many rounds moves as smoothly as one of few. It is part of the window alone, and of no picture of the board.
@MainActor
final class BoardOverlay: FloatingView {
    /// How thick the line around what is selected is, in points.
    static let lineWidth = 2.0
    /// And the one around what a stroke goes on.
    private static let targetWidth = 1.0
    /// How far above and below the view a chip still is in its place, in points.
    private static let reach = 200.0
    /// How far above or below it one waits that is further away.
    private static let waitingDistance = 100_000.0

    private let canvas: CanvasView
    private let outline = CAShapeLayer()
    private let handles = CAShapeLayer()
    private static let handleRadius = 4.0
    /// How near to a point of a path the pointer is for that to have a handle, in points.
    private static let pathReach = 24.0
    private let rectangle = CAShapeLayer()
    private let shade = CAShapeLayer()
    private let bar = CAShapeLayer()
    /// How thick the bar is, in points.
    private static let barWidth = 4.0
    private let target = CAShapeLayer()
    /// Where edges of the pictures the mouse moves snapped to those of others.
    private let guides = CAShapeLayer()
    private static let guideWidth = 1.0
    private let caption = TargetCaption()
    /// What the next stroke goes on; nil while there is nothing for one.
    private var space: SceneRect?
    private var strokes: [StrokeDrawing.Preview] = []
    private var strokeLayers: [StrokeLayer] = []
    /// What is drawn on the picture of a comment. It shows no further than that reaches.
    private var commentDrawings: CommentProjection?
    private let commentArea = CALayer()
    private var commentLayers: [StrokeLayer] = []
    /// The note being typed, which lies there also while the words are typed elsewhere in the view.
    private var typedNote: StrokeDrawing.Preview?
    private var noteLayers: [NoteLayer] = []
    /// The box a note gets as the mouse draws that, and its fill.
    private var noteBox: (frame: SceneRect, fill: MarkColor)?
    private let box = CALayer()
    /// While a tool draws, this tells how the pointer is to look.
    private var cursorArea: NSTrackingArea?
    /// Moves the picture that leads. It is hidden while there is none to move, and where its label band does not show.
    let moveHandle = MoveHandle()
    private var handled: PanelID?
    /// How far from the upper left of that band it lies while the mouse holds it, in points.
    private var grip: NSPoint?
    /// Scales the picture selected alone. It is hidden where its corner does not show.
    let scaleHandle = ScaleHandle()
    private var scaled: PanelID?
    /// The one of the two that the mouse holds. The other one is away meanwhile.
    private var heldPictureHandle: PictureHandle?
    /// The crop being chosen, in place of the line around the picture selected.
    let cropFrame = CropFrame()
    /// In the order of the rounds.
    private var chips: [RoundChip] = []
    private var badges: CommentBadges?
    /// Whether the pins of the comments are away. The numbers beside the labels stay.
    var hidesPins = false {
        didSet {
            guard hidesPins != oldValue, let badges else { return }
            if hidesPins { leaveFocus(in: badges.pins) }
            badges.pins.isHidden = hidesPins
        }
    }
    /// The comment whose pin lies over the others.
    var chosenComment: Int64? {
        didSet { badges?.pins.chosen = chosenComment }
    }
    /// The comment being typed, whose pin `AimView` shows.
    var typedComment: Int64? {
        didSet {
            guard typedComment != oldValue, let badges else { return }
            badges.pins.typed = typedComment
            withoutActions { if let drawn { badges.follow(drawn) } }
        }
    }
    /// The board as it was drawn last; nil before the first time.
    private var drawn: DrawnBoard?
    /// How that has the pictures while they lie elsewhere for now than `show(_:on:in:)` was told: the chips go along.
    private var moved: BoardLayout.Placements?
    /// The things on the board that have a line around them, and the rectangle being drawn there.
    private var selected: [SceneRect] = []
    private var selecting: SceneRect?
    /// The mark selected as it shows now, the box around one that has an outline, and the handle the mouse holds of it.
    private var mark: MarkReshape?
    private var markBox: SceneRect?
    private var heldHandle: MarkHandle.Kind?
    /// Where the pointer is on the canvas in Select.
    private var pointer: ViewPoint?
    /// The images the mouse moves, and the line where they would go in.
    private var carried: [SceneRect] = []
    private var gap: SceneRect?
    /// Runs while the board moves, until it rests.
    private var resting: Timer?
    /// Whether the board moved since that was started.
    private var hasMoved = false
    /// The field a label is typed in; nil while none is.
    private(set) var field: LabelField?
    /// Runs when assistive technology presses a chip.
    var onPress: (RoundID) -> Void = { _ in }
    /// Runs with what the mouse does on the chip of this round, until the button is up.
    var onMouse: (NSEvent, RoundID) -> Void = { _, _ in }
    /// Runs when the label of a chip's round is to be typed.
    var onEdit: (RoundID) -> Void = { _ in }
    /// Runs when a command that changes the board is given for the round of a chip, and gives whether that does something.
    var onCommand: (RoundID, BoardKey) -> Bool = { _, _ in false }
    /// Runs when the keyboard comes to a chip.
    var onFocus: (RoundID) -> Void = { _ in }
    /// Runs with where the pointer is in the window, and with nil once it is out of it.
    var onPointer: (NSPoint?) -> Void = { _ in }

    /// Puts it right over `canvas` in `content`, where both lie, as large as that.
    init(over canvas: CanvasView, in content: NSView) {
        self.canvas = canvas
        super.init(frame: canvas.frame)
        autoresizingMask = [.width, .height]
        wantsLayer = true
        box.zPosition = -1
        box.isHidden = true
        layer?.addSublayer(box)
        for shape in [shade, outline, rectangle, bar, target, guides] {
            shape.fillColor = nil
            // Under the chips.
            shape.zPosition = -1
            layer?.addSublayer(shape)
        }
        outline.lineWidth = Self.lineWidth
        // Over the previews, and under the chips.
        handles.zPosition = -0.5
        handles.fillColor = .white
        handles.lineWidth = 1.5
        layer?.addSublayer(handles)
        // Over the previews too, and under the handles and the numbers.
        commentArea.zPosition = -0.75
        commentArea.masksToBounds = true
        commentArea.isHidden = true
        layer?.addSublayer(commentArea)
        rectangle.lineWidth = 1
        shade.fillColor = canvasColor.copy(alpha: 0.6)
        bar.lineWidth = Self.barWidth
        bar.lineCap = .round
        target.lineWidth = Self.targetWidth
        guides.lineWidth = Self.guideWidth
        guides.strokeColor = NSColor.systemPink.inDarkWindow
        addSubview(caption)
        addSubview(moveHandle)
        addSubview(scaleHandle)
        cropFrame.frame = bounds
        cropFrame.autoresizingMask = [.width, .height]
        cropFrame.onHide = { [weak self] in self?.leaveFocus(in: $0) }
        addSubview(cropFrame)
        content.addSubview(self, positioned: .above, relativeTo: canvas)
        // What the chips do not take goes to the canvas, as with the controls.
        nextResponder = canvas
        canvas.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes what lies over the board itself")
    }

    /// As the canvas has it.
    override var isFlipped: Bool { true }

    /// The comments on the sheet the canvas holds. A press on a number goes straight to that comment.
    func showComments(_ groups: [PanelID: CommentList.Badges], onPress: @escaping (Int64) -> Void) {
        guard badges != nil || !groups.isEmpty else { return }
        if let badges { leaveFocus(in: badges) }
        badges?.removeFromSuperview()
        badges = nil
        if !groups.isEmpty {
            let numbers = CommentBadges(groups, layout: canvas.layout, frame: bounds, press: onPress)
            badges = numbers
            numbers.pins.isHidden = hidesPins
            numbers.pins.chosen = chosenComment
            numbers.pins.typed = typedComment
            addSubview(numbers, positioned: .below, relativeTo: cropFrame)
        }
        withoutActions {
            if let drawn {
                badges?.follow(drawn)
                putMoveHandle(on: drawn)
            }
            putChips(where: \.isShown)
        }
    }

    /// Gives the keyboard to the board when `view`, which goes, has it.
    private func leaveFocus(in view: NSView) {
        if (window?.firstResponder as? NSView)?.isDescendant(of: view) == true { window?.makeFirstResponder(canvas) }
    }

    /// Shows `selection` where `drawn` shows what it is of. While its pictures lie elsewhere than the board has them, they do as
    /// `layout` has them.
    func show(_ selection: BoardSelection, on drawn: DrawnBoard, in layout: BoardLayout? = nil) {
        self.drawn = drawn
        moved = nil
        selected = selection.outlines(in: layout)
        selecting = selection.rectangle
        if keepChips(of: selection.rounds(in: layout)) { putChips { _ in true } }
        follow(drawn)
    }

    /// Has the handle on the label band of `picture`, and with `isAlone` the one on the corner of its image, or none.
    func show(handlesOf picture: PanelID?, isAlone: Bool) {
        let next = isAlone ? picture : nil
        guard picture != handled || next != scaled else { return }
        handled = picture
        scaled = next
        putHandles()
    }

    /// The mouse holds `handle`, or none any more. The one that moves stays where it is on its band, and the one that scales on its corner.
    func hold(_ handle: PictureHandle?) {
        let wasHeld = heldPictureHandle != nil
        heldPictureHandle = handle
        switch handle {
        case .move: grip = drawn.flatMap(handledBand).map { NSPoint(x: moveHandle.frame.minX - $0.x, y: moveHandle.frame.minY - $0.y) }
        case .scale, .crop: grip = nil
        case nil:
            grip = nil
            for handle in [moveHandle, scaleHandle] where handle.isHighlighted { handle.highlight(false) }
            // The other one is back also when no frame follows.
            if wasHeld { putHandles() }
        }
    }

    /// Shows the crop being chosen of a picture that lies in `whole` with all of its image, or none.
    func show(crop: (whole: SceneRect, kept: SceneRect)?) {
        guard crop != nil || !cropFrame.isHidden else { return }
        withoutActions {
            let wasHidden = cropFrame.isHidden
            cropFrame.show(crop, on: drawn)
            if wasHidden != cropFrame.isHidden, let drawn { putMark(on: drawn) }
        }
    }

    private func putHandles() {
        guard let drawn else { return }
        withoutActions {
            putMoveHandle(on: drawn)
            putScaleHandle(on: drawn)
            putChips(where: \.isShown)
        }
    }

    private func handledBand(on drawn: DrawnBoard) -> ViewRect? {
        handled.flatMap { drawn.layout.placements[picture: $0] }.map { drawn.viewRect(of: $0.labelFrame) }
    }

    private func putMoveHandle(on drawn: DrawnBoard) {
        guard let handled, heldPictureHandle != .scale else { return hide(moveHandle) }
        let origin: NSPoint
        if let grip, let band = handledBand(on: drawn) {
            origin = NSPoint(x: band.x + grip.x, y: band.y + grip.y)
        } else {
            let numbers = badges?.numbers(of: handled)
            guard let place = drawn.moveHandle(of: handled, clearOf: numbers.map {
                ViewRect(x: $0.minX, y: $0.minY, width: $0.width, height: $0.height)
            }) else { return hide(moveHandle) }
            origin = NSPoint(x: place.x, y: place.y)
        }
        let next = NSPoint(x: origin.x.rounded(), y: origin.y.rounded())
        if moveHandle.frame.origin != next { moveHandle.setFrameOrigin(next) }
        moveHandle.isHidden = false
    }

    /// Whether its corner shows takes working out what covers the picture, which is not done for every place that is moved to.
    private func putScaleHandle(on drawn: DrawnBoard) {
        guard let scaled, heldPictureHandle != .move,
              let middle = drawn.scaleHandle(of: scaled, isHeld: heldPictureHandle == .scale) else { return hide(scaleHandle) }
        let side = scaleHandle.frame.width
        let next = NSPoint(x: (middle.x - side / 2).rounded(), y: (middle.y - side / 2).rounded())
        if scaleHandle.frame.origin != next { scaleHandle.setFrameOrigin(next) }
        scaleHandle.isHidden = false
    }

    private func hide(_ handle: BoardHandle) {
        guard !handle.isHidden else { return }
        leaveFocus(in: handle)
        handle.isHidden = true
    }

    /// Shows the handles of `mark`, the one selected as it shows now, and a line around a note or a path, or neither. `handle` is the one
    /// the mouse holds.
    func show(mark: MarkReshape?, holding handle: MarkHandle.Kind?) {
        guard mark != nil || self.mark != nil else { return }
        self.mark = mark
        heldHandle = handle
        markBox = switch mark?.mark.shape {
        case .note, .pen: mark?.frame
        case .arrow, .line, .dashed, .circle, .rect, nil: nil
        }
        guard let drawn else { return }
        withoutActions { putMark(on: drawn) }
    }

    /// The pointer is at `point` of the canvas: the point of a path beside it has a handle.
    func point(at point: ViewPoint?) {
        guard point != pointer else { return }
        pointer = point
        guard let drawn, case .pen = mark?.mark.shape else { return }
        withoutActions { putMark(on: drawn) }
    }

    private func putMark(on drawn: DrawnBoard) {
        outline.path = outline(around: selected, on: drawn)
        handles.strokeColor = NSColor.controlAccentColor.inDarkWindow
        let path = CGMutablePath()
        for handle in shownHandles(on: drawn) {
            let point = drawn.viewPoint(of: handle.point)
            path.addEllipse(in: CGRect(
                x: point.x - Self.handleRadius, y: point.y - Self.handleRadius, width: 2 * Self.handleRadius, height: 2 * Self.handleRadius))
        }
        handles.path = path.isEmpty ? nil : path
    }

    private func shownHandles(on drawn: DrawnBoard) -> [MarkHandle] {
        guard let mark else { return [] }
        guard case .pen = mark.mark.shape else { return mark.handles() }
        if case .point(let number) = heldHandle { return mark.handles(penPoint: number) }
        guard let pointer else { return [] }
        return mark.handles(near: drawn.scenePoint(at: pointer)).filter {
            let point = drawn.viewPoint(of: $0.point)
            return hypot(point.x - pointer.x, point.y - pointer.y) <= Self.pathReach
        }
    }

    /// Has what shows go with the board, drawn as `drawn` says, and the rest of the chips once it rests.
    func follow(_ drawn: DrawnBoard) {
        self.drawn = drawn
        putWhatShows(on: drawn)
        keepInStep(with: canvas)
        hasMoved = true
        if resting == nil { waitForRest() }
    }

    /// Has the line around what is selected lie around each of `outlines` until its time, while the pictures are there on the screen.
    func wait(at outlines: [(end: MediaTime, frames: [SceneRect])]) {
        guard let drawn else { return }
        outline.show(outlines.map { ($0.end, outline(around: $0.frames, on: drawn)) })
    }

    /// The line around `frames` and the box of the mark selected; none while a crop is chosen, which has its own.
    private func outline(around frames: [SceneRect], on drawn: DrawnBoard) -> CGPath? {
        path(around: cropFrame.isHidden ? frames + [markBox].compactMap { $0 } : [], on: drawn, outset: Self.lineWidth / 2)
    }

    /// Follows `drawn`, on which the pictures shown before lie elsewhere for now, those selected at `outlines`.
    func follow(_ drawn: DrawnBoard, around outlines: [SceneRect]) {
        moved = drawn.layout.placements
        selected = outlines
        follow(drawn)
    }

    /// The label band that `chip` lies on.
    private func band(of chip: RoundChip) -> SceneRect { moved?.labelFrame(at: chip.round.first) ?? chip.round.band }

    private func place(of chip: RoundChip, on drawn: DrawnBoard) -> NSRect {
        let band = band(of: chip), frame = drawn.viewRect(of: band)
        return chip.place(on: frame, scale: frame.width / band.size.width)
    }

    /// Shows `strokes` over the board, the first drawn first, or none.
    func show(_ strokes: [StrokeDrawing.Preview]) {
        guard strokes != self.strokes else { return }
        self.strokes = strokes
        guard let drawn else { return }
        withoutActions { putStrokes(on: drawn) }
    }

    /// Shows `drawings`, those of a comment, on their picture, or none.
    func show(comment drawings: CommentProjection?) {
        guard drawings != commentDrawings else { return }
        commentDrawings = drawings
        guard let drawn else { return }
        withoutActions { putCommentDrawings(on: drawn) }
    }

    /// Shows `note`, the one being typed, where it lies on the board, or none.
    func show(note: StrokeDrawing.Preview?) {
        guard note != typedNote else { return }
        typedNote = note
        guard let drawn else { return }
        withoutActions { putNotes(on: drawn) }
    }

    /// Shows the box of the note the mouse draws, or none.
    func show(noteBox: (frame: SceneRect, fill: MarkColor)?) {
        guard noteBox != nil || self.noteBox != nil else { return }
        self.noteBox = noteBox
        guard let drawn else { return }
        withoutActions { putNotes(on: drawn) }
    }

    /// Shows `lines`, each no wide or no high, as `drawn` has them, or none.
    func show(guides lines: [SceneRect], on drawn: DrawnBoard) {
        guard !lines.isEmpty || guides.path != nil else { return }
        let path = CGMutablePath()
        for line in lines.map(drawn.viewRect) {
            path.move(to: CGPoint(x: line.x, y: line.y))
            path.addLine(to: CGPoint(x: line.x + line.width, y: line.y + line.height))
        }
        withoutActions { guides.path = path.isEmpty ? nil : path }
    }

    /// Shows a line around `space` of the board, which the next stroke goes on, with `name` at its corner, or neither.
    func show(target space: SceneRect?, named name: String = "") {
        self.space = space
        caption.say(name)
        guard let drawn else { return }
        withoutActions { putTarget(on: drawn) }
    }

    private func putNotes(on drawn: DrawnBoard) {
        box.isHidden = noteBox == nil
        if let noteBox {
            box.frame = CGRect(drawn.viewRect(of: noteBox.frame))
            box.backgroundColor = noteBox.fill.cgColor
        }
        let notes = strokes.filter(\.isNote) + [typedNote].compactMap { $0 }
        keep(notes.count, of: &noteLayers, in: layer) {
            let note = NoteLayer()
            note.zPosition = -1
            return note
        }
        for (note, layer) in zip(notes, noteLayers) { layer.show(note, on: drawn) }
    }

    private func putStrokes(on drawn: DrawnBoard) {
        putNotes(on: drawn)
        let strokes = strokes.filter { !$0.isNote }
        keep(strokes.count, of: &strokeLayers, in: layer) {
            let stroke = StrokeLayer()
            // Under the chips and the numbers, and over the lines around pictures.
            stroke.zPosition = -1
            return stroke
        }
        for (stroke, layer) in zip(strokes, strokeLayers) {
            layer.show(drawn.ink(of: stroke), scale: drawn.viewport.backingScale, in: drawn.exposed(stroke.panel))
        }
    }

    private func putCommentDrawings(on drawn: DrawnBoard) {
        let strokes = commentDrawings?.marks.map(StrokeDrawing.Preview.init) ?? []
        keep(strokes.count, of: &commentLayers, in: commentArea) { StrokeLayer() }
        let area = commentDrawings.map { CGRect(drawn.viewRect(of: $0.clip)).intersection(bounds) } ?? .null
        commentArea.isHidden = area.isEmpty
        guard !area.isEmpty else { return }
        // The strokes lie in it by where they are in the view.
        commentArea.bounds = area
        commentArea.position = CGPoint(x: area.midX, y: area.midY)
        let clips = commentDrawings?.clips ?? []
        commentArea.cut(to: clips.count > 1 ? clips.map(drawn.viewRect) : nil, from: .zero)
        for (stroke, layer) in zip(strokes, commentLayers) { layer.show(drawn.ink(of: stroke), scale: drawn.viewport.backingScale) }
    }

    /// Has `count` of `layers` in `parent`, those made last over the others.
    private func keep<Layer: CALayer>(_ count: Int, of layers: inout [Layer], in parent: CALayer?, make: () -> Layer) {
        while layers.count > count { layers.removeLast().removeFromSuperlayer() }
        while layers.count < count {
            let next = make()
            parent?.addSublayer(next)
            layers.append(next)
        }
    }

    private func putTarget(on drawn: DrawnBoard) {
        target.strokeColor = NSColor.controlAccentColor.inDarkWindow
        target.path = path(around: space.map { [$0] } ?? [], on: drawn, outset: Self.targetWidth / 2)
        caption.isHidden = target.path == nil
        let (viewport, frame) = (drawn.viewport, space.map(drawn.viewRect))
        if let frame { caption.lie(over: NSRect(frame), in: NSRect(
            x: viewport.coveredLeft, y: viewport.coveredTop, width: bounds.width - viewport.coveredLeft,
            height: bounds.height - viewport.coveredTop)) }
    }

    /// Whether the pointer over the board is a tool's, which `onPointer` then sets each time it may be another one.
    var hasToolPointer = false {
        didSet {
            guard hasToolPointer != oldValue else { return }
            if let cursorArea { canvas.removeTrackingArea(cursorArea) }
            cursorArea = nil
            guard hasToolPointer else { return }
            let area = NSTrackingArea(rect: .zero, options: [.cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self)
            canvas.addTrackingArea(area)
            cursorArea = area
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        if hasToolPointer { onPointer(event.locationInWindow) } else { super.cursorUpdate(with: event) }
    }

    /// Has a shade over `images` of the board, those the mouse moves from now on, or over none.
    func carry(_ images: [SceneRect]) {
        carried = images
        gap = nil
        guard let drawn else { return }
        withoutActions { putCarried(on: drawn) }
    }

    /// Shows `gap`, the line where what the mouse moves would go in, or none.
    func show(gap: SceneRect?) {
        guard gap != self.gap else { return }
        self.gap = gap
        guard let drawn else { return }
        withoutActions { putGap(on: drawn) }
    }

    private func putCarried(on drawn: DrawnBoard) {
        shade.path = path(around: carried, on: drawn, outset: 0)
        putGap(on: drawn)
    }

    private func putGap(on drawn: DrawnBoard) {
        bar.strokeColor = NSColor.controlAccentColor.inDarkWindow
        bar.path = gap.map { gap in
            let line = drawn.viewRect(of: gap)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: line.x, y: line.y))
            path.addLine(to: CGPoint(x: line.maxX, y: line.maxY))
            return path
        }
    }

    private func withoutActions(_ change: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        change()
        CATransaction.commit()
    }

    /// Puts every chip in its place once the board has not moved for a moment.
    private func waitForRest() {
        hasMoved = false
        resting = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.resting = nil
                if self.hasMoved { self.waitForRest() } else { self.putChips { _ in true } }
            }
        }
    }

    private func putWhatShows(on drawn: DrawnBoard) {
        withoutActions {
            badges?.follow(drawn)
            putMoveHandle(on: drawn)
            putScaleHandle(on: drawn)
            cropFrame.follow(drawn)
            putChips(where: \.isShown)
            let accent = NSColor.controlAccentColor.inDarkWindow
            outline.strokeColor = accent
            rectangle.strokeColor = accent
            rectangle.fillColor = accent.copy(alpha: 0.12)
            putMark(on: drawn)
            rectangle.path = path(around: selecting.map { [$0] } ?? [], on: drawn, outset: 0)
            if !carried.isEmpty { putCarried(on: drawn) }
            if !strokes.isEmpty { putStrokes(on: drawn) } else if typedNote != nil || noteBox != nil { putNotes(on: drawn) }
            if commentDrawings != nil { putCommentDrawings(on: drawn) }
            if space != nil { putTarget(on: drawn) }
        }
    }

    /// Puts each chip `isWanted` takes in its place on the board. One far above or below the view waits there instead, always
    /// at the same place: Tab goes from one to the next by where they are, and finds them in the order of the rounds.
    private func putChips(where isWanted: (RoundChip) -> Bool) {
        guard let drawn else { return }
        for (index, chip) in chips.enumerated() where isWanted(chip) {
            var place = place(of: chip, on: drawn)
            if let numbers = occupied(in: chip, on: drawn), place.maxX + 4 > numbers.minX {
                let left = numbers.minX - 4 - place.width
                if left >= drawn.viewRect(of: band(of: chip)).x {
                    place.origin.x = left
                } else {
                    place.origin.y = numbers.minY - 4 - place.height
                }
            }
            let isNear = place.maxY > -Self.reach && place.minY < bounds.height + Self.reach
            if !isNear { place.origin = NSPoint(x: 0, y: Double(index) + (place.minY < 0 ? -1 : 1) * Self.waitingDistance) }
            chip.put(at: place)
        }
    }

    /// What the numbers of the comments and the handle take of the label band `chip` lies on.
    private func occupied(in chip: RoundChip, on drawn: DrawnBoard) -> NSRect? {
        let numbers = badges?.occupied(in: chip.round.id)
        guard !moveHandle.isHidden, moveHandle.frame.intersects(NSRect(drawn.viewRect(of: band(of: chip)))) else { return numbers }
        return numbers.map(moveHandle.frame.union) ?? moveHandle.frame
    }

    /// A line around each of `frames`, `outset` points outside it. Those out of sight are left out.
    private func path(around frames: [SceneRect], on drawn: DrawnBoard, outset: Double) -> CGPath? {
        let path = CGMutablePath()
        for frame in frames.map(drawn.viewRect) {
            let line = NSRect(frame).insetBy(dx: -outset, dy: -outset)
            if line.intersects(bounds) { path.addRect(line) }
        }
        return path.isEmpty ? nil : path
    }

    /// Keeps a chip for each of `rounds`, and gives whether others are there than before.
    private func keepChips(of rounds: [BoardSelection.RoundTag]) -> Bool {
        var before = Dictionary(uniqueKeysWithValues: chips.map { ($0.round.id, $0) })
        chips = rounds.map { round in
            guard let chip = before.removeValue(forKey: round.id) else { return makeChip(for: round) }
            chip.round = round
            return chip
        }
        for chip in before.values {
            // The keys go to the board once the chip that had them is gone.
            if window?.firstResponder === chip { window?.makeFirstResponder(canvas) }
            chip.removeFromSuperview()
        }
        // Tab and assistive technology go by the order of the rounds.
        var order: [NSView] = [caption] + chips + [moveHandle, scaleHandle]
        if let badges { order.append(badges) }
        order.append(cropFrame)
        if let field { order.append(field) }
        let areOthers = subviews != order
        if areOthers { subviews = order }
        for chip in chips { chip.isEdited = field?.object == .round(chip.round.id) }
        return areOthers
    }

    /// Opens `field` over all the rest, in place of the chip when it is for a round.
    func open(_ field: LabelField) {
        self.field = field
        addSubview(field)
    }

    /// Takes the field away. The keyboard, when it was in it, goes to the board.
    func closeField() {
        guard let field else { return }
        self.field = nil
        if field.close() { window?.makeFirstResponder(canvas) }
    }

    /// Puts the field where `band`, the label band of what it is for, is as `drawn` shows it, and inside `area` of the view.
    /// Without a band, as when what it is for is gone, it stays, inside `area`.
    func placeField(over band: SceneRect?, on drawn: DrawnBoard, in area: ViewRect) {
        guard let field else { return }
        let chip = chips.first { field.object == .round($0.round.id) }
        let place = chip.map { self.place(of: $0, on: drawn) } ?? band.map(drawn.viewRect).map(NSRect.init) ?? field.frame
        field.place(over: place, in: NSRect(area))
    }

    private func makeChip(for round: BoardSelection.RoundTag) -> RoundChip {
        let chip = RoundChip(round) { [weak self] in self?.onFocus($0) }
        chip.onShow = { [weak self] shown in self?.putChips { $0 === shown } }
        chip.onMouse = { [weak self, id = round.id] in self?.onMouse($0, id) }
        chip.target = self
        chip.action = #selector(press(_:))
        chip.cell?.setAccessibilityCustomActions([
            NSAccessibilityCustomAction(name: "Rename Label") { [weak self, id = round.id] in
                self?.onEdit(id)
                return self != nil
            },
            NSAccessibilityCustomAction(name: "Select Round") { [weak self, id = round.id] in
                self?.onPress(id)
                return self != nil
            },
            NSAccessibilityCustomAction(name: "Repack Round") { [weak self, id = round.id] in self?.onCommand(id, .repackRound) ?? false },
            NSAccessibilityCustomAction(name: "Move Before…") { [weak self, id = round.id] in self?.onCommand(id, .moveBefore) ?? false },
            NSAccessibilityCustomAction(name: "Move to Sheet…") { [weak self, id = round.id] in self?.onCommand(id, .moveToSheet) ?? false },
        ])
        return chip
    }

    @objc private func press(_ sender: RoundChip) {
        onPress(sender.round.id)
    }

    /// Whether `view` is one of the chips, the numbers or the handles here, which lie on the board and are part of it.
    func isOnBoard(_ view: NSView?) -> Bool {
        guard let view else { return false }
        return view is RoundChip || view is BoardHandle || badges.map(view.isDescendant(of:)) ?? false
    }

    /// The round whose first label band is at `point` of the board.
    func round(at point: ScenePoint) -> RoundID? {
        chips.first { band(of: $0).contains(point) }?.round.id
    }

    /// Has the chip of `round` show for the pointer, and no other one.
    func pointAt(_ round: RoundID?) {
        var candidate: RoundChip?
        for chip in chips {
            if chip.round.id == round {
                chip.isPointedAt = true
                candidate = chip
            } else if chip.isPointedAt {
                chip.isPointedAt = false
                chip.setPointedAt(false)
            }
        }
        // A band can bring a chip under the pointer. Test the click after the chip has taken its place.
        if let candidate, let window {
            candidate.setPointedAt(window.view(at: window.mouseLocationOutsideOfEventStream) === candidate)
        }
    }

    override func mouseEntered(with event: NSEvent) {
        follow(pointer: event.locationInWindow)
    }

    override func mouseMoved(with event: NSEvent) {
        follow(pointer: event.locationInWindow)
    }

    override func mouseExited(with event: NSEvent) {
        follow(pointer: nil)
    }

    private func follow(pointer: NSPoint?) {
        onPointer(pointer)
        badges?.pins.pointAt(pointer)
    }
}

extension NSRect {
    init(_ rect: ViewRect) {
        self.init(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
    }
}

extension CALayer {
    /// Cuts the layer to `parts` of the view, or no longer. `origin` is the point of the view that is zero in the layer.
    fileprivate func cut(to parts: [ViewRect]?, from origin: CGPoint) {
        guard let parts else { return mask = nil }
        let cut = mask as? CAShapeLayer ?? CAShapeLayer()
        let path = CGMutablePath()
        for part in parts { path.addRect(NSRect(part).offsetBy(dx: -origin.x, dy: -origin.y)) }
        cut.path = path
        if mask !== cut { mask = cut }
    }
}

/// One stroke over the board, cut where the picture it is on ends or another one covers that.
private final class StrokeLayer: CALayer {
    private let line = CAShapeLayer()

    override init() {
        super.init()
        masksToBounds = true
        line.anchorPoint = .zero
        line.lineCap = .round
        line.lineJoin = .round
        addSublayer(line)
    }

    /// Core Animation copies a layer it animates.
    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the overlay of a board makes the layers of its strokes")
    }

    /// Shows `ink`, in points of the view, on a screen of `scale` pixels to a point. No more of it shows than lies in `parts`, when
    /// there are some.
    func show(_ ink: StrokeInk?, scale: Double, in parts: [ViewRect]? = nil) {
        isHidden = ink == nil
        guard let ink else { return }
        frame = ink.clip
        cut(to: parts, from: ink.clip.origin)
        line.position = CGPoint(x: -ink.clip.minX, y: -ink.clip.minY)
        line.contentsScale = scale
        line.path = ink.path
        line.fillColor = ink.width == nil ? ink.color : nil
        line.strokeColor = ink.width == nil ? nil : ink.color
        line.lineWidth = ink.width ?? 0
        line.lineDashPattern = ink.dash.isEmpty ? nil : ink.dash.map { NSNumber(value: Double($0)) }
    }
}

/// One note over the board, cut where the picture it is on ends or another one covers that.
private final class NoteLayer: CALayer {
    private var set: SetNote?
    private var ink: NoteInk?

    override init() {
        super.init()
    }

    /// Core Animation copies a layer it animates.
    override init(layer: Any) {
        super.init(layer: layer)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the overlay of a board makes the layers of its notes")
    }

    /// Shows `preview`, a note, where `drawn` has it. It is drawn again only when it looks other than before.
    func show(_ preview: StrokeDrawing.Preview, on drawn: DrawnBoard) {
        guard case .note(let note) = preview.shape else { preconditionFailure("\(preview.shape) is no note") }
        let (before, was) = (set, ink)
        let set = SetNote(note, after: before)
        let next = drawn.ink(of: set, on: preview.panel)
        (self.set, ink) = (set, next)
        isHidden = next == nil
        guard let next else { return }
        let scale = drawn.viewport.backingScale
        contentsScale = scale
        // On whole pixels, so that the words are as sharp as on the board.
        let (left, top) = ((next.clip.minX * scale).rounded(.down) / scale, (next.clip.minY * scale).rounded(.down) / scale)
        let old = frame
        frame = CGRect(
            x: left, y: top, width: (next.clip.maxX * scale).rounded(.up) / scale - left,
            height: (next.clip.maxY * scale).rounded(.up) / scale - top)
        cut(to: drawn.exposed(preview.panel), from: frame.origin)
        let isMovedAlone = was.map {
            $0.box.size == next.box.size && $0.box.minX - old.minX == next.box.minX - left && $0.box.minY - old.minY == next.box.minY - top
        } ?? false
        if !isMovedAlone || before.map(set.looks(like:)) != true || frame.size != old.size { setNeedsDisplay() }
    }

    /// Its layers go down as the view they lie in does, and so does what they draw.
    override func draw(in context: CGContext) {
        context.translateBy(x: -frame.minX, y: -frame.minY)
        ink?.draw(into: context)
    }
}

/// The name of what a stroke goes on. It takes no mouse.
@MainActor
private final class TargetCaption: NSView {
    private static let height = 20.0
    private static let widest = 260.0
    /// Between it and what it names.
    private static let gap = 4.0

    private let words = NSTextField(labelWithString: "")

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.withAlphaComponent(0.72).cgColor
        layer?.cornerRadius = Self.height / 2
        words.font = .systemFont(ofSize: 11.5, weight: .medium)
        words.textColor = .white
        words.lineBreakMode = .byTruncatingMiddle
        // The canvas and the inspector say it.
        words.cell?.setAccessibilityElement(false)
        addSubview(words)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the overlay of a board makes the caption itself")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func say(_ name: String) {
        guard words.stringValue != name else { return }
        words.stringValue = name
        let size = words.fittingSize
        setFrameSize(NSSize(width: min(ceil(size.width) + 20, Self.widest), height: Self.height))
        words.frame = NSRect(x: 10, y: ((Self.height - size.height) / 2).rounded(), width: frame.width - 20, height: size.height)
    }

    /// Lies above the top left corner of `space`, or in that corner where `area` ends there.
    func lie(over space: NSRect, in area: NSRect) {
        let above = space.minY - Self.gap - Self.height
        setFrameOrigin(NSPoint(
            x: max(space.minX, area.minX + Self.gap).rounded(),
            y: (above >= area.minY ? above : max(space.minY, area.minY) + Self.gap).rounded()))
    }
}
