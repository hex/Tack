import TackCore

/// What the person holds of the mark selected, with the mouse or an arrow key: from the press on, through what shows of the mark
/// meanwhile, to the one change that comes of it.
public struct HeldMark: Sendable {
    /// What a press leads to once the button is up.
    public enum Outcome: Equatable, Sendable {
        case nothing
        /// A double-click has the mark edited.
        case edit(MarkID)
        case change(MarkChange)
        /// The mark stays as it is, for this reason.
        case refused(String)
    }

    private struct Press: Sendable {
        let mark: MarkID
        let handle: MarkHandle.Kind?
        let clicks: Int
        let start: ViewPoint
        /// Where that is on the sheet.
        let place: ScenePoint
        /// Where the pointer is.
        var pointer: ViewPoint
        var isMoved = false
        /// Given up: what is left of the press does nothing.
        var isCancelled = false
    }

    /// An arrow key held down.
    private struct Hold: Sendable {
        let direction: FlipDirection
        /// Given up: what is left of the hold moves nothing.
        var isCancelled = false
    }

    private var press: Press?
    private var gesture: MarkGesture?
    private var hold: Hold?
    /// Why the mark cannot be as the pointer or the key has it now.
    private var refusal: String?

    public init() {}

    /// Whether the button is down on a mark.
    public var isPressing: Bool { press != nil }
    /// Whether an arrow key moves the mark, until it is up.
    public var isNudging: Bool { hold != nil }
    /// The handle the button is down on.
    public var handle: MarkHandle.Kind? { press?.handle }
    /// The mark as it is to be; nil while it is as the board has it.
    public var preview: Mark? { gesture?.preview }

    // MARK: - The mouse

    /// The button went down on `mark`, or on this handle of it, at `point` of `board`, the frame on the screen.
    public mutating func press(on mark: MarkID, handle: MarkHandle.Kind?, at point: ViewPoint, in board: DrawnBoard, clicks: Int) {
        cancel()
        press = Press(mark: mark, handle: handle, clicks: clicks, start: point, place: board.scenePoint(at: point), pointer: point)
    }

    /// The pointer is at `point` of `board`. A press becomes a drag some points from where it began, once `sheet`, the one shown, can be
    /// changed: nil until then.
    public mutating func drag(to point: ViewPoint, in board: DrawnBoard, on sheet: BoardSheet?, in folder: FileID) {
        guard var press, !press.isCancelled else { return }
        press.pointer = point
        let isFar = abs(point.x - press.start.x) >= BoardSelection.dragDistance || abs(point.y - press.start.y) >= BoardSelection.dragDistance
        press.isMoved = press.isMoved || isFar
        self.press = press
        guard press.isMoved else { return }
        change { gesture throws(MarkReshape.Failure) in
            if gesture == nil, let sheet, let mark = sheet.marks.first(where: { $0.id == press.mark }) {
                gesture = try MarkGesture(mark, on: sheet, in: folder, input: .drag(press.place, handle: press.handle))
            }
            try gesture?.drag(to: board.scenePoint(at: point))
        }
    }

    /// The frame on the screen is `board` now, which can have moved under a pointer that did not.
    public mutating func follow(_ board: DrawnBoard) {
        guard let press, gesture != nil, !press.isCancelled else { return }
        change { gesture throws(MarkReshape.Failure) in try gesture?.drag(to: board.scenePoint(at: press.pointer)) }
    }

    /// The button came up at `point` of `board`.
    public mutating func release(at point: ViewPoint, in board: DrawnBoard, on sheet: BoardSheet?, in folder: FileID) -> Outcome {
        drag(to: point, in: board, on: sheet, in: folder)
        guard let press else { return .nothing }
        let refusal = refusal
        let change = gesture?.release()
        self = HeldMark()
        if press.isCancelled { return refusal.map(Outcome.refused) ?? .nothing }
        guard press.isMoved else { return press.clicks == 2 ? .edit(press.mark) : .nothing }
        return change.map(Outcome.change) ?? refusal.map(Outcome.refused) ?? .nothing
    }

    // MARK: - The arrow keys

    /// The key of `direction` went down, once more while it is held, and moves `mark` of `sheet` by a pixel. Another key than the one held
    /// is for a hold of its own, after `endNudge`.
    public mutating func nudge(_ mark: MarkID, _ direction: FlipDirection, on sheet: BoardSheet, in folder: FileID) {
        guard press == nil, hold?.isCancelled != true else { return }
        if hold == nil { hold = Hold(direction: direction) }
        change { gesture throws(MarkReshape.Failure) in
            if gesture == nil, let record = sheet.marks.first(where: { $0.id == mark }) {
                gesture = try MarkGesture(record, on: sheet, in: folder, input: .key(direction))
            }
            try gesture?.nudge()
        }
    }

    /// Whether another key than that of `direction` moves the mark.
    public func isNudging(otherThan direction: FlipDirection) -> Bool { hold.map { $0.direction != direction } ?? false }

    /// The key is up: gives the change its presses add up to, or why there is none.
    public mutating func endNudge() -> Outcome {
        guard isNudging else { return .nothing }
        let refusal = refusal
        let change = gesture?.release()
        self = HeldMark()
        return change.map(Outcome.change) ?? refusal.map(Outcome.refused) ?? .nothing
    }

    // MARK: - What ends it

    /// Follows `sheet`, the one shown as it is by now. A mark that is another by then is let go of, and so is one whose picture lies
    /// elsewhere.
    public mutating func read(_ sheet: BoardSheet?, in folder: FileID?) {
        guard let preview else {
            gesture?.read(sheet, in: folder)
            return
        }
        gesture?.read(sheet, in: folder)
        guard gesture?.preview != preview else { return }
        press?.isCancelled = true
        hold?.isCancelled = true
        refusal = HeldMark.changed
    }

    private static let changed = "The picture or mark changed. Review it again."

    /// Gives it up. A press still owns its release.
    public mutating func cancel() {
        gesture = nil
        hold = nil
        refusal = nil
        press?.isCancelled = true
    }

    private mutating func change(_ step: (inout MarkGesture?) throws(MarkReshape.Failure) -> Void) {
        var next = gesture
        do throws(MarkReshape.Failure) {
            try step(&next)
            refusal = nil
        } catch {
            refusal = error.message
        }
        gesture = next
    }
}
