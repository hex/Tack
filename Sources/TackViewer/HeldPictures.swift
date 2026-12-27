import Foundation
import TackCore

/// A number of the pictures selected that can be typed.
public enum PictureField: Hashable, Sendable {
    case x, y, scale
    /// The edges of a crop in pixels of the image, the last two just past what stays.
    case left, top, right, bottom

    /// Those of a crop, in their order.
    static let edges: [PictureField] = [.left, .top, .right, .bottom]

    init(_ edge: PictureTransform.Edge) {
        self = switch edge {
        case .left: .left
        case .top: .top
        case .right: .right
        case .bottom: .bottom
        }
    }

    /// What assistive technology calls it.
    public var name: String {
        switch self {
        case .x: "X"
        case .y: "Y"
        case .scale: "Scale"
        case .left: "Crop Left"
        case .top: "Crop Top"
        case .right: "Crop Right"
        case .bottom: "Crop Bottom"
        }
    }
}

/// What the person does to the pictures selected: with the handles of the one that leads, in numbers, or by a command. It gives where
/// the pictures of the sheet lie meanwhile, and the one change that comes of it. Until the board has that, they stay as it leaves them.
public struct HeldPictures: Sendable {
    public enum Outcome: Equatable, Sendable {
        case nothing
        /// The handle was clicked: the place of the picture is to be typed.
        case type
        /// A corner was clicked: the scale is to be typed.
        case typeScale
        /// A handle of the crop was clicked: this edge is to be typed.
        case typeEdge(PictureField)
        /// The change to write, and what assistive technology is to say once the board has it.
        case change(PictureChange, says: PictureReport)
        /// Nothing is changed, for this reason. It is about a number typed when `field` is given.
        case refused(String, at: PictureField? = nil)
    }

    /// What is said to have been done with the pictures.
    fileprivate enum Deed: Equatable {
        case moved, returned, aligned, spaced, scaled, cropped
        case adjusted(PictureAdjustment)
    }

    /// The pictures it is about, as the sheet had them when it began.
    fileprivate struct Subject: Sendable {
        let sheet: BoardSheet
        let folder: FileID
        let layout: BoardLayout
        /// In reading order.
        let pictures: [PanelID]
        let lead: PanelID

        /// Nil unless pictures of `sheet` are selected.
        init?(_ selection: BoardSelection, of sheet: BoardSheet, in folder: FileID) {
            guard case .picture(let lead) = selection.lead else { return nil }
            self.init(selection.pictures, lead: lead, of: sheet, laidOut: selection.layout(of: sheet), in: folder)
        }

        private init?(_ pictures: [PanelID], lead: PanelID, of sheet: BoardSheet, laidOut layout: BoardLayout, in folder: FileID) {
            guard !pictures.isEmpty, pictures.allSatisfy({ layout.placements.number(of: $0) != nil }) else { return nil }
            (self.sheet, self.folder, self.layout, self.pictures, self.lead) = (sheet, folder, layout, pictures, lead)
        }

        /// The same pictures as `sheet` has them now; nil when one is gone.
        func moved(to sheet: BoardSheet) -> Subject? { Subject(pictures, lead: lead, of: sheet, laidOut: BoardLayout(sheet), in: folder) }

        /// Where the lead lies.
        var place: BoardLayout.Placement { layout.placements[picture: lead]! }

        /// The number the lead has for `field`.
        func number(for field: PictureField) -> Double {
            switch field {
            case .x: place.labelFrame.minX
            case .y: place.labelFrame.minY
            case .scale: place.panel.transform.scale
            case .left, .top, .right, .bottom: Self.edge(field, of: place.panel.transform.crop)
            }
        }

        static func edge(_ field: PictureField, of crop: PictureTransform.Crop) -> Double {
            switch field {
            case .left: Double(crop.x)
            case .top: Double(crop.y)
            case .right: Double(crop.x + crop.width)
            case .bottom: Double(crop.y + crop.height)
            case .x, .y, .scale: preconditionFailure("\(field) is no edge of a crop")
            }
        }

        func placing(visible: Set<PanelID>?) -> Gesture? {
            PlaceGesture(on: sheet, laidOut: layout, selected: Set(pictures), lead: lead, visible: visible).map(Gesture.place)
        }

        /// A number typed scales it without a press.
        func scaling() -> Gesture? {
            let still = ViewPoint(x: 0, y: 0)
            return ScaleGesture(on: sheet, laidOut: layout, picture: lead, pointer: still, handle: still).map(Gesture.scale)
        }
    }

    /// What is done to the pictures while the button is down or numbers are typed.
    fileprivate enum Gesture: Sendable {
        case place(PlaceGesture), scale(ScaleGesture)
        /// The board shows the picture as it was until this is applied.
        case crop(CropSession)

        /// How the pictures lie once the change is made.
        var preview: BoardLayout? {
            switch self {
            case .place(let place): place.preview
            case .scale(let scale): scale.preview
            case .crop(let crop): crop.preview
            }
        }

        var deed: Deed {
            switch self {
            case .place: .moved
            case .scale: .scaled
            case .crop: .cropped
            }
        }

        /// The change that comes of it; nil when nothing does.
        var change: PictureChange? {
            switch self {
            case .place(var place): place.release()
            case .scale(var scale): scale.release()
            case .crop(var crop): crop.apply()
            }
        }
    }

    /// Where the pointer of a press is, as far as that counts.
    private enum Step: Equatable, Sendable {
        /// How far it is from the press on the sheet, and how near an edge has to be there.
        case place(by: SceneVector, snapping: Bool, zoom: Double)
        /// It and the corner across from the one held, in the view.
        case scale(to: ViewPoint, opposite: ViewPoint, zoom: Double)
        /// It and the upper left corner of the picture as the board shows that, in the view.
        case crop(to: ViewPoint, origin: ViewPoint, zoom: Double)
    }

    /// The button is down on a handle.
    private struct Press: Sendable {
        let start: ViewPoint
        /// Where that is on the sheet.
        let place: ScenePoint
        /// Where the pointer is, and whether edges snap there.
        var pointer: ViewPoint
        /// The part of the sheet in view, and the pictures there, which edges snap to.
        var view: SceneRect
        var visible: Set<PanelID>
        var snapping = false
        var isMoved = false
        /// What the pictures went by last.
        var step: Step?
        /// What of a crop it is on, and what was typed in its numbers by then.
        var edge: CropDrag.Handle?
        var typed: Typing?

        init(at point: ViewPoint, in board: DrawnBoard, visible: Set<PanelID>) {
            start = point
            place = board.scenePoint(at: point)
            pointer = point
            view = board.projection.visibleRect(in: board.viewport)
            self.visible = visible
        }
    }

    /// Numbers being typed, in the person's own words. The others follow the picture.
    private struct Typing: Sendable {
        var texts: [PictureField: String] = [:]
        /// The one of them typed last.
        var last: PictureField?
    }

    /// What the window says when the pictures are no longer those that something was to be done with.
    public static let changed = "The board or selection changed. Select again."
    /// What it says when something else is asked for while a crop is being chosen.
    public static let cropFirst = "Apply or cancel the crop first."

    private var subject: Subject?
    private var press: Press?
    private var typing: Typing?
    private var gesture: Gesture?
    /// Why the pictures cannot lie where they are wanted.
    private var refusal: (words: String, field: PictureField?)?
    /// Where they lie once the change is written, until the board has it.
    private var landing: BoardLayout?
    /// Whether the change is on the board, which the next reading shows.
    private var isWritten = false

    public init() {}

    /// Whether the button is down on a handle.
    public var isPressing: Bool { press != nil }
    /// Whether numbers are typed.
    public var isTyping: Bool { typing != nil }
    /// Why the numbers typed cannot be applied; nil when they can.
    public var reason: String? { typing == nil ? nil : refusal?.words }
    /// Whether one of them is other than the picture has it.
    public var isTouched: Bool {
        if case .crop(let crop) = gesture { return crop.proposed != crop.original || refusal != nil }
        return typing.map { !changed($0.texts).isEmpty } ?? false
    }
    /// The picture whose crop is being chosen, all of it, and the part of the sheet that the crop keeps; nil while none is.
    public var crop: (source: WholeSource, kept: SceneRect)? { if case .crop(let crop) = gesture { (crop.source, crop.kept) } else { nil } }
    public var isCropping: Bool { if case .crop = gesture { true } else { false } }
    /// What assistive technology calls the picture that leads; nil when it is about none.
    public var name: String? {
        subject.map { $0.place.panel.spokenPlace(at: $0.layout.placements.number(of: $0.lead)!) }
    }
    /// Where the pictures of the sheet lie meanwhile; nil while that is where the board has them.
    public var preview: BoardLayout? { refusal == nil && !isCropping ? gesture?.preview ?? landing : nil }
    /// The edges that snapped to one another.
    public var guides: [PlaceDrag.Guide] {
        guard case .place(let place) = gesture else { return [] }
        return [place.horizontal, place.vertical].compactMap { $0 }
    }

    /// A line through each two edges that snapped, along both pictures as `layout` has them: no wide or no high.
    public func guideLines(in layout: BoardLayout) -> [SceneRect] {
        guides.compactMap { guide in
            guard let first = layout.placements[picture: guide.moving]?.imageFrame,
                  let last = layout.placements[picture: guide.target]?.imageFrame else { return nil }
            let place = Double(guide.coordinate)
            switch guide.movingEdge {
            case .left, .right:
                let top = min(first.minY, last.minY)
                return SceneRect(x: place, y: top, width: 0, height: max(first.maxY, last.maxY) - top)
            case .top, .bottom:
                let left = min(first.minX, last.minX)
                return SceneRect(x: left, y: place, width: max(first.maxX, last.maxX) - left, height: 0)
            }
        }
    }

    // MARK: - The handle

    /// The button went down at `point` of `board`, the frame on the screen, on the handle of what `selection` has selected of `sheet`.
    /// False when no picture is.
    @discardableResult
    public mutating func press(
        at point: ViewPoint, in board: DrawnBoard, on selection: BoardSelection, of sheet: BoardSheet, in folder: FileID
    ) -> Bool {
        guard let subject = Subject(selection, of: sheet, in: folder) else { return false }
        self = HeldPictures()
        self.subject = subject
        let visible = Self.pictures(in: board)
        gesture = subject.placing(visible: visible)
        press = Press(at: point, in: board, visible: visible)
        return true
    }

    /// The same on the handle at the corner of the picture selected alone, which scales it.
    @discardableResult
    public mutating func pressCorner(
        at point: ViewPoint, in board: DrawnBoard, on selection: BoardSelection, of sheet: BoardSheet, in folder: FileID
    ) -> Bool {
        guard let subject = Subject(selection, of: sheet, in: folder), subject.pictures.count == 1,
              let image = board.layout.placements[picture: subject.lead]?.imageFrame,
              let scale = ScaleGesture(
                on: sheet, laidOut: subject.layout, picture: subject.lead, pointer: point, handle: board.viewPoint(of: image.lowerRight))
        else { return false }
        self = HeldPictures()
        self.subject = subject
        gesture = .scale(scale)
        press = Press(at: point, in: board, visible: [])
        return true
    }

    /// The same on `handle` of the crop being chosen.
    public mutating func press(_ handle: CropDrag.Handle, at point: ViewPoint, in board: DrawnBoard) {
        guard press == nil, case .crop(var crop) = gesture else { return }
        let kept = crop.kept
        let x = handle.edges.contains(.left) ? kept.minX : handle.edges.contains(.right) ? kept.maxX : (kept.minX + kept.maxX) / 2
        let y = handle.edges.contains(.top) ? kept.minY : handle.edges.contains(.bottom) ? kept.maxY : (kept.minY + kept.maxY) / 2
        crop.begin(handle, pointer: point, handle: board.viewPoint(of: ScenePoint(x: x, y: y)))
        gesture = .crop(crop)
        press = Press(at: point, in: board, visible: [])
        press?.edge = handle
        press?.typed = typing
    }

    private static func pictures(in board: DrawnBoard) -> Set<PanelID> {
        Set(board.projection.visibleImages(of: board.layout, in: board.viewport).map(\.panel.id))
    }

    /// The pointer is at `point` of `board`. A press becomes a drag some points from where it began, and moves the pictures by all of
    /// that, or scales the one. With `snapping` edges moved go to those of the other pictures in view that are near.
    public mutating func drag(to point: ViewPoint, in board: DrawnBoard, snapping: Bool) {
        guard var press, let gesture else { return }
        let wasSnapping = press.snapping
        press.pointer = point
        press.snapping = snapping
        press.isMoved = press.isMoved || hypot(point.x - press.start.x, point.y - press.start.y) >= BoardSelection.dragDistance
        let step: Step, zoom = board.projection.scale / board.viewport.backingScale
        switch gesture {
        case .place:
            let view = board.projection.visibleRect(in: board.viewport)
            // The drag can have pushed pictures out of view before Option went down.
            if snapping, view != press.view || !wasSnapping {
                press.view = view
                let visible = Self.pictures(in: board)
                if visible != press.visible {
                    press.visible = visible
                    press.step = nil
                    self.gesture = subject?.placing(visible: visible)
                }
            }
            let now = board.scenePoint(at: point)
            step = .place(by: SceneVector(dx: now.x - press.place.x, dy: now.y - press.place.y), snapping: snapping, zoom: zoom)
        case .scale(let scale):
            step = .scale(to: point, opposite: board.viewPoint(of: scale.opposite), zoom: zoom)
        case .crop(let crop):
            step = .crop(to: point, origin: board.viewPoint(of: crop.imageOrigin), zoom: zoom)
        }
        let last = press.step
        if press.isMoved { press.step = step }
        self.press = press
        // Each frame comes by here, and most change nothing.
        guard press.isMoved, step != last else { return }
        go(by: step)
    }

    private mutating func go(by step: Step) {
        switch step {
        case .place(let delta, let snapping, let zoom):
            place { place throws in try place.move(by: delta, option: snapping, viewPointsPerPixel: zoom) }
        case .scale(let point, let opposite, let zoom):
            scale { scale throws in try scale.move(to: point, opposite: opposite, viewPointsPerPixel: zoom) }
        case .crop(let point, let origin, let zoom):
            // The edges go by the pointer from here on, and no longer by what was typed.
            typing = Typing()
            crop { crop throws in try crop.move(to: point, imageOrigin: origin, viewPointsPerPixel: zoom) }
            // One that cannot show leaves the last that can, which needs no words while the pointer goes on.
            refusal = nil
        }
    }

    /// The frame on the screen is `board` now, which can have moved under a pointer that did not.
    public mutating func follow(_ board: DrawnBoard) {
        if let press { drag(to: press.pointer, in: board, snapping: press.snapping) }
    }

    /// Edges snap from now on, or no longer.
    public mutating func snap(_ snapping: Bool, in board: DrawnBoard) {
        if let press, press.snapping != snapping { drag(to: press.pointer, in: board, snapping: snapping) }
    }

    /// The button came up at `point` of `board`. Where that is not `onBoard` the pictures stay. What it was on of a crop has that where the
    /// pointer left it, and nothing is written yet.
    public mutating func release(at point: ViewPoint, in board: DrawnBoard, snapping: Bool, onBoard: Bool) -> Outcome {
        if case .crop = gesture { return release(at: point, in: board) }
        if onBoard { drag(to: point, in: board, snapping: snapping) }
        guard let press else { return .nothing }
        self.press = nil
        guard onBoard else {
            self = HeldPictures()
            return .nothing
        }
        guard press.isMoved else {
            let isScaled = if case .scale = gesture { true } else { false }
            self = HeldPictures()
            return isScaled ? .typeScale : .type
        }
        return finish()
    }

    private mutating func release(at point: ViewPoint, in board: DrawnBoard) -> Outcome {
        drag(to: point, in: board, snapping: false)
        guard let press, let edge = press.edge, case .crop(var crop) = gesture else { return .nothing }
        self.press = nil
        crop.release()
        gesture = .crop(crop)
        return press.isMoved ? .nothing : .typeEdge(Self.field(for: edge, of: crop))
    }

    /// The first edge of the image that `handle` of `crop` moves.
    private static func field(for handle: CropDrag.Handle, of crop: CropSession) -> PictureField {
        PictureField(crop.original.nativeEdge(for: handle.edges[0]))
    }

    /// The window lost the keys, or something lies over the board, with the button down: the pictures go back to where they were, and a
    /// crop to what it was at the press, with what was typed there.
    public mutating func cancelPress() {
        guard let press else { return }
        guard case .crop(var crop) = gesture else { return self = HeldPictures() }
        self.press = nil
        crop.keyLost()
        gesture = .crop(crop)
        typing = press.typed
        refusal = nil
        if typing?.texts.isEmpty == false { showTyped() }
    }

    // MARK: - The crop

    /// Has another crop of the picture `selection` has selected alone of `sheet` chosen, by its handles and in numbers, until it is applied
    /// or given up. False when no single picture is.
    public mutating func crop(_ selection: BoardSelection, of sheet: BoardSheet, in folder: FileID) -> Bool {
        guard let subject = Subject(selection, of: sheet, in: folder), subject.pictures.count == 1,
              let crop = CropSession(on: sheet, laidOut: subject.layout, picture: subject.lead) else { return false }
        self = HeldPictures()
        self.subject = subject
        typing = Typing()
        gesture = .crop(crop)
        return true
    }

    /// The edge of the image that a click on `handle` of the crop has typed; nil while none is chosen.
    public func field(for handle: CropDrag.Handle) -> PictureField? {
        if case .crop(let crop) = gesture { Self.field(for: handle, of: crop) } else { nil }
    }

    /// The edges that `handle` of the crop moves, in words: where each lies in the image.
    public func words(for handle: CropDrag.Handle) -> String? {
        guard case .crop(let crop) = gesture else { return nil }
        return handle.edges.map { PictureField(crop.original.nativeEdge(for: $0)) }.map { "\($0.name) \(text(for: $0))" }.joined(separator: ", ")
    }

    /// An arrow key moves what `handle` of the crop is on by a pixel of the image, when it can. One that moves nothing leaves what is typed
    /// as it is.
    public mutating func nudge(_ direction: FlipDirection, _ handle: CropDrag.Handle) -> Outcome {
        guard isCropping, press == nil else { return .nothing }
        let before = refusal
        var isMoved = false
        crop { crop throws in isMoved = try crop.nudge(direction, handle: handle) }
        guard !isMoved else {
            typing = Typing()
            return .nothing
        }
        defer { refusal = before }
        return refusal.map { .refused($0.words) } ?? .nothing
    }

    // MARK: - The numbers

    /// Has the numbers of what `selection` has selected of `sheet` typed. False when no picture is.
    public mutating func type(_ selection: BoardSelection, of sheet: BoardSheet, in folder: FileID) -> Bool {
        guard let subject = Subject(selection, of: sheet, in: folder) else { return false }
        self = HeldPictures()
        self.subject = subject
        typing = Typing()
        gesture = subject.placing(visible: nil)
        return true
    }

    /// The same with the scale of the picture selected alone.
    public mutating func typeScale(_ selection: BoardSelection, of sheet: BoardSheet, in folder: FileID) -> Bool {
        guard let subject = Subject(selection, of: sheet, in: folder), subject.pictures.count == 1 else { return false }
        self = HeldPictures()
        self.subject = subject
        typing = Typing()
        gesture = subject.scaling()
        return true
    }

    /// The numbers typed, in their order.
    public var fields: [PictureField] {
        guard typing != nil else { return [] }
        return switch gesture {
        case .scale: [.scale]
        case .crop: PictureField.edges
        case .place, nil: [.x, .y]
        }
    }

    /// What `field` says: the words typed, or the number the picture that leads has, or the crop as it is chosen by now.
    public func text(for field: PictureField) -> String {
        if let text = typing?.texts[field] { return text }
        if case .crop(let crop) = gesture { return decimal(Subject.edge(field, of: crop.proposed.crop)) }
        return subject.map { decimal($0.number(for: field)) } ?? ""
    }

    private static func whole(_ text: String) -> Int? { Int(text.trimmingCharacters(in: .whitespaces)) }

    /// Those of `texts` that say something else than the picture has: a number typed back to that is not changed.
    private func changed(_ texts: [PictureField: String]) -> [PictureField: String] {
        texts.filter { field, text in (field == .scale ? number(text) : Self.whole(text).map(Double.init)) != subject?.number(for: field) }
    }

    /// `text` was typed in `field`, which shows at once when the pictures can lie there.
    public mutating func setText(_ text: String, for field: PictureField) {
        guard typing != nil else { return }
        typing?.texts[field] = text
        typing?.last = field
        showTyped()
    }

    /// Gives the change that comes of what is typed. While that is refused it is typed on.
    public mutating func apply() -> Outcome {
        guard typing != nil, press == nil else { return .nothing }
        if let refusal { return .refused(refusal.words, at: refusal.field) }
        typing = nil
        return finish()
    }

    private mutating func showTyped() {
        if case .scale = gesture {
            let text = text(for: .scale)
            return scale { scale throws in try scale.typed(text) }
        }
        if isCropping { return showTypedEdges() }
        let (x, y) = (Self.whole(text(for: .x)), Self.whole(text(for: .y)))
        place { place throws in
            guard let x else { throw place.refusal(on: .x) }
            guard let y else { throw place.refusal(on: .y) }
            try place.move(x: x, y: y)
        }
    }

    private mutating func showTypedEdges() {
        let numbers = PictureField.edges.map { Self.whole(text(for: $0)) }
        if let index = numbers.firstIndex(of: nil), let source = subject?.place.panel.size {
            return refusal = (PictureTransform.Refusal.crop(source).message, PictureField.edges[index])
        }
        crop { crop throws in try crop.typed(left: numbers[0]!, top: numbers[1]!, right: numbers[2]!, bottom: numbers[3]!) }
    }

    // MARK: - The commands

    /// Takes the places away from what `selection` has selected of `sheet`.
    public mutating func returnToGrid(_ selection: BoardSelection, of sheet: BoardSheet, in folder: FileID) -> Outcome {
        run(.returned, selection, of: sheet, in: folder) { place throws in try place.returnToGrid() }
    }

    /// Lines the pictures `selection` has selected of `sheet` up with the one that leads, or spaces them.
    public mutating func arrange(
        _ arrangement: PictureArrangement, _ selection: BoardSelection, of sheet: BoardSheet, in folder: FileID
    ) -> Outcome {
        switch arrangement {
        case .align(let edge): run(.aligned, selection, of: sheet, in: folder) { place throws in try place.align(edge) }
        case .distribute(let axis): run(.spaced, selection, of: sheet, in: folder) { place throws in try place.distribute(axis) }
        }
    }

    /// Has the pictures `selection` has selected of `sheet` show another way.
    public mutating func adjust(
        _ adjustment: PictureAdjustment, _ selection: BoardSelection, of sheet: BoardSheet, in folder: FileID
    ) -> Outcome {
        guard let subject = Subject(selection, of: sheet, in: folder) else { return .nothing }
        self = HeldPictures()
        do {
            guard let (change, shown) = try adjustment.change(
                on: sheet, laidOut: subject.layout, selected: Set(subject.pictures), lead: subject.lead) else { return .nothing }
            return land(.adjusted(adjustment), of: subject, by: change, on: shown)
        } catch {
            return .refused(Self.refusal(of: error, ofSeveral: subject.pictures.count > 1).words)
        }
    }

    private mutating func run(
        _ deed: Deed, _ selection: BoardSelection, of sheet: BoardSheet, in folder: FileID, _ step: (inout PlaceGesture) throws -> Void
    ) -> Outcome {
        guard let subject = Subject(selection, of: sheet, in: folder) else { return .nothing }
        self = HeldPictures()
        self.subject = subject
        gesture = subject.placing(visible: nil)
        place(step)
        return finish(deed)
    }

    // MARK: - What ends it

    /// Follows `sheet`, the one shown as it is by now. A drag that moves pictures ends when they lie elsewhere and one that scales a
    /// picture when that shows another way, and numbers typed go on from there.
    public mutating func read(_ sheet: BoardSheet?, in folder: FileID?) {
        guard let subject else { return }
        guard !isWritten, let sheet, let folder, sheet.id == subject.sheet.id, folder == subject.folder, let now = subject.moved(to: sheet)
        else { return self = HeldPictures() }
        let isInPlace = now.layout.liesAs(subject.layout)
        guard let gesture else {
            if !isInPlace { self = HeldPictures() }
            return
        }
        let next: Gesture? = switch gesture {
        case .place: typing != nil || isInPlace ? now.placing(visible: press?.visible) : nil
        // A scale is of the picture alone, wherever that lies.
        case .scale(let scale): typing != nil ? now.scaling() : scale.moved(to: now.sheet, laidOut: now.layout).map(Gesture.scale)
        // And so is a crop, which is still to be applied to what was there when it began.
        case .crop(let crop): crop.moved(to: now.sheet, laidOut: now.layout).map(Gesture.crop)
        }
        guard let next else { return self = HeldPictures() }
        // A number that is not changed goes with the picture, as one left alone. That of a crop says what is chosen by now.
        if let typing, !isCropping { self.typing = Typing(texts: changed(typing.texts)) }
        // The rest of what it says and shows can be another by now, such as a label.
        self.subject = now
        self.gesture = next
        refusal = nil
        if let step = press?.step { go(by: step) }
        if typing?.texts.isEmpty == false { showTyped() }
    }

    /// The change was written, or was not, and then the pictures lie where they did.
    public mutating func ended(isMade: Bool) {
        if isMade { isWritten = landing != nil } else { landing = nil }
    }

    /// Gives it up. What is left of a press does nothing.
    public mutating func cancel() { self = HeldPictures() }

    private mutating func place(_ step: (inout PlaceGesture) throws -> Void) {
        guard case .place(var place) = gesture else { return }
        refusal = refusal { try step(&place) }
        gesture = .place(place)
    }

    private mutating func scale(_ step: (inout ScaleGesture) throws -> Void) {
        guard case .scale(var scale) = gesture else { return }
        refusal = refusal { try step(&scale) }
        gesture = .scale(scale)
    }

    private mutating func crop(_ step: (inout CropSession) throws -> Void) {
        guard case .crop(var crop) = gesture else { return }
        refusal = refusal { try step(&crop) }
        gesture = .crop(crop)
    }

    private func refusal(of step: () throws -> Void) -> (words: String, field: PictureField?)? {
        do {
            try step()
            return nil
        } catch {
            // The scale of a picture is no mistake in its crop.
            if isCropping, case .scale = error as? PictureTransform.Refusal { return (Self.cropShowsNot, typing?.last) }
            if isCropping, let refusal = error as? PictureTransform.Refusal { return (refusal.message, typing?.last) }
            return Self.refusal(of: error, ofSeveral: subject.map { $0.pictures.count > 1 } ?? false)
        }
    }

    /// Why a crop is not taken that the scale of the picture leaves nothing of, or too much.
    private static let cropShowsNot = """
        At the scale of the picture each side of the crop must show from 1 to \(PictureTransform.maxSide) pixels long. Choose a larger or a \
        smaller part.
        """

    private static func refusal(of error: any Error, ofSeveral isOfSeveral: Bool) -> (words: String, field: PictureField?) {
        if let refusal = error as? PlaceArrange.Refusal { return (refusal.message, nil) }
        if let refusal = error as? SheetPosition.Refusal {
            let field: PictureField? = if case .origin(let axis, _, _) = refusal { axis == .x ? .x : .y } else { nil }
            return (refusal.message(ofSeveral: isOfSeveral), field)
        }
        if let refusal = error as? PictureTransform.Refusal { return (refusal.message, .scale) }
        if let refusal = error as? SheetFrames.Refusal {
            // A person does not know a picture by its id.
            if case .picture(_, let reason) = refusal { return Self.refusal(of: reason, ofSeveral: false) }
            return (refusal.message, nil)
        }
        preconditionFailure("placing pictures failed with \(error)")
    }

    /// Gives the change that comes of the preview, which stays until the board has it.
    private mutating func finish(_ deed: Deed? = nil) -> Outcome {
        guard let subject, let gesture else { return .nothing }
        let refusal = refusal
        self = HeldPictures()
        guard let shown = gesture.preview, let change = gesture.change else {
            return refusal.map { .refused($0.words, at: $0.field) } ?? .nothing
        }
        return land(deed ?? gesture.deed, of: subject, by: change, on: shown)
    }

    /// Has the pictures of `subject` lie as `shown` has them until the board has `change`.
    private mutating func land(_ deed: Deed, of subject: Subject, by change: PictureChange, on shown: BoardLayout) -> Outcome {
        self.subject = subject
        landing = shown
        return .change(change, says: PictureReport(deed: deed, count: subject.pictures.count, lead: subject.lead, sheet: subject.sheet.id))
    }
}

/// What is to be said of the pictures of a sheet once the board has what was done with them.
public struct PictureReport: Equatable, Sendable {
    fileprivate let deed: HeldPictures.Deed
    /// How many they are, and the one that leads.
    fileprivate let count: Int
    fileprivate let lead: PanelID
    fileprivate let sheet: SheetID

    /// The words, as the board written has the pictures.
    public func words(on written: WrittenBoard) -> String? { words(on: written.snapshot.board) }

    /// The words, as `board` has the pictures: what was done with them, and how the one that leads lies there. Nil once that is gone.
    func words(on board: Board) -> String? {
        guard let sheet = board.sheets.first(where: { $0.id == sheet }) else { return nil }
        let layout = BoardLayout(sheet)
        guard let index = layout.placements.number(of: lead) else { return nil }
        let (name, place) = (layout.placements[index].panel.spokenPlace(at: index), layout.place(of: index))
        guard count > 1 else {
            return switch deed {
            case .returned: "Returned \(name) to the grid at \(place)"
            case .adjusted(let adjustment): "\(adjustment.done(to: name)). \(place)"
            case .scaled: "Scaled \(name). \(place)"
            case .cropped: "Cropped \(name). \(place)"
            case .moved, .aligned, .spaced: "Moved \(name) to \(place)"
            }
        }
        let all = "\(count) pictures"
        let done = switch deed {
        case .moved: "Moved \(all)"
        case .returned: "Returned \(all) to the grid"
        case .aligned: "Aligned \(all)"
        case .spaced: "Spaced \(all) evenly"
        case .scaled: "Scaled \(all)"
        case .cropped: "Cropped \(all)"
        case .adjusted(let adjustment): adjustment.done(to: all)
        }
        return "\(done). \(name) is at \(place)"
    }
}

extension Panel {
    /// What assistive technology calls the picture that `index` others come before on its sheet.
    public func spokenPlace(at index: Int) -> String { "Picture \(index + 1)" + (label.map { ", \($0)" } ?? "") }
}

extension BoardLayout {
    /// Whether the pictures are those of `other`, each in its cell and where it was, showing the same as large. Their labels do not count.
    fileprivate func liesAs(_ other: BoardLayout) -> Bool {
        hasFrames(of: other) && placements.elementsEqual(other.placements) {
            $0.liesAs($1) && $0.roundID == $1.roundID && $0.slot == $1.slot && ($0.panel.position == nil) == ($1.panel.position == nil)
        }
    }

    /// The picture by its name, and how it lies; nil for one that is not on the sheet.
    public func telling(of picture: PanelID) -> String? {
        placements.number(of: picture).map { "\(placements[$0].panel.spokenPlace(at: $0)) is at \(place(of: $0))" }
    }

    /// Where the picture of that number lies, how large it shows and which way round, and whether others cover it.
    fileprivate func place(of index: Int) -> String {
        let picture = placements[index], size = picture.imageFrame.size
        let place = "X \(Int(picture.labelFrame.minX)), Y \(Int(picture.labelFrame.minY))"
        let covered = hasPictureEdits ? exposure[picture.panel.id]!.image.obscuration : nil
        return ([place + ". \(Int(size.width)) by \(Int(size.height)) pixels"] + picture.panel.transform.orientation + [covered].compactMap { $0 })
            .joined(separator: ", ")
    }
}

extension PictureTransform {
    /// How it is turned and mirrored, in words; none for one that shows as it is stored.
    fileprivate var orientation: [String] {
        let turns = switch quarterTurns {
        case 1: ["turned right"]
        case 2: ["upside down"]
        case 3: ["turned left"]
        default: [String]()
        }
        return (flipX ? ["mirrored horizontally"] : []) + (flipY ? ["mirrored vertically"] : []) + turns
    }
}
