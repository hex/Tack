import AppKit
import TackCore
import TackViewer

/// The list of the marks of the sheet shown, and of the pictures covered there, in the window of a board: where the comments show, one of the two at a time.
@MainActor
final class ObjectsController {
    private let canvas: CanvasView
    private let content: NSView
    private let controls: BoardControls
    private let clearArea: () -> ViewRect
    /// Holds the list; nil until it first shows.
    private var place: CommentsPlace?
    private lazy var card = ObjectsCard { [weak self] in
        self?.close()
    } onKey: { [weak self] in
        self?.onKey($0) ?? false
    } onChoose: { [weak self] in
        self?.onChoose($0)
    } onEdit: { [weak self] in
        self?.onEdit($0)
    }
    /// What is on the sheet shown; nil before the first.
    private var list: ObjectList?
    /// Whether the person has the list open, also while something covers the board or takes its place.
    private(set) var isOpen = false
    /// Whether something that is typed has the room.
    var isAway = false {
        didSet { if isAway != oldValue { showCard(fading: true) } }
    }
    /// Takes a key of the list, a row clicked there, and one double-clicked.
    var onKey: (BoardKey) -> Bool = { _ in false }
    var onChoose: (SheetObject) -> Void = { _ in }
    var onEdit: (SheetObject) -> Void = { _ in }

    /// Shows the list over `canvas` in `content`, right above `controls`.
    init(over canvas: CanvasView, in content: NSView, controls: BoardControls, clearArea: @escaping () -> ViewRect) {
        self.canvas = canvas
        self.content = content
        self.controls = controls
        self.clearArea = clearArea
    }

    /// Takes what is on the sheet shown, with what is selected.
    func read(_ list: ObjectList?) {
        self.list = list
        if isOpen { showCard() }
    }

    /// Opens the list with the keyboard at the first row.
    func open() {
        isOpen = true
        showCard(fading: true)
        if isVisible { card.takeKeyboard() }
    }

    func close() {
        if place != nil, card.hasKeyboard { card.window?.makeFirstResponder(canvas) }
        isOpen = false
        showCard(fading: true)
    }

    func followCover() { showCard() }

    private var isVisible: Bool { isOpen && !isAway && list != nil && canvas.cover == nil }

    private func showCard(fading: Bool = false) {
        let isVisible = isVisible
        if isVisible, let list {
            let place = place ?? CommentsPlace(over: canvas, clearArea: clearArea)
            if self.place == nil {
                place.fill(content, above: controls)
                place.room = room
                self.place = place
                place.card = card
            }
            card.show(list)
        }
        guard place != nil, card.fade.isShown != isVisible else { return }
        // It comes in at its own size.
        place?.needsLayout = true
        content.layoutSubtreeIfNeeded()
        if fading { card.fade.show(isVisible) } else { card.fade.jump(to: isVisible) }
    }

    // MARK: - The keyboard

    /// Whether the rows have it.
    var hasKeyboard: Bool { place != nil && card.listHasKeyboard }

    /// What is in the list and what it is at, while the rows have the keyboard.
    var focused: (list: ObjectList, focus: SheetObject?)? { hasKeyboard ? card.list.map { ($0, card.focus) } : nil }

    func focus(on object: SheetObject) { card.takeKeyboard(at: object) }

    // MARK: - The room

    var room = (left: 0.0, bottom: 0.0) {
        didSet { place?.room = room }
    }

    /// How far from the window's right edge the list reaches, with the room beside it; nil while it cannot be seen.
    var reach: Double? { isVisible ? place?.reach : nil }
}
