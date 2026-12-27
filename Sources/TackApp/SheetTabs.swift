import AppKit
import TackCore
import TackViewer

/// The board's sheets as tabs, in the one place of its window they are made for. In the title row they are side by side: the
/// one shown is filled, one whose sheet changed since it was shown has a dot after its name, and each has a small picture of
/// its sheet before the name, or the name alone. On the left they are cells from the top down, each a larger picture with
/// the name below it. At the bottom edge they are larger cells side by side, in a row that one button of the sheet shown
/// opens and shuts: Escape shuts it too, and a click beside it. A sheet's name is typed in a field over its tab, and a plus
/// after the tabs makes a sheet. They are as long as they need, or as the room they have: tabs that do not fit scroll, and
/// the plus stays. The one shown is scrolled into view when it changes and when the room for them does; while a name is
/// typed, its tab takes that place. Tab reaches the one shown and the plus, and the arrow keys the other tabs from there. In
/// the open row a cell that is scrolled out of sight leaves the focus to the row, whose keys go on from that cell.
@MainActor
final class SheetTabs: NSView {
    /// What is done in them, for their window to act on.
    enum Event {
        /// The tab of this sheet was pressed.
        case choose(SheetID)
        /// A name is to be typed for this sheet: a double-click on its tab, or Return on the one shown.
        case edit(SheetID)
        /// The plus was pressed.
        case makeSheet
        /// This is the name typed now.
        case type(String)
        /// Return was pressed in the field.
        case commit
        /// The focus left the field, or a click beside it was made.
        case leave
        /// Escape was pressed in the field.
        case giveUp
        /// The button of the sheet shown was pressed while the row was shut.
        case openRow
        /// That button was pressed while the row was open, or Escape, or a click was made beside both.
        case shutRow
    }

    /// The field a name is typed in.
    private struct NameField {
        let field: NSTextField
        let tab: SheetButton
        /// What had the focus before it.
        let before: NSResponder?
        /// Whether a click beside it, or the focus gone elsewhere, leaves it once no click is under way.
        var isLeft = false
    }

    /// The row over the bar from when it opens until it shuts.
    @MainActor
    private final class Opening {
        /// Whether a click beside it shuts it once no click is under way.
        var isLeft = false
        /// Which sheet the row itself has the keyboard for.
        var focus = RowFocus()
        /// The sheet that assistive technology was told last the row has it for; nil while the row does not have it.
        var announced: SheetID?
    }

    /// The room the plus takes beside the tabs.
    static let plusRoom = plusGap + 28
    private static let plusGap = 4.0
    /// How wide the cells are with the room at their sides. A cell takes some of that room, and of the one between two cells,
    /// for itself.
    static let columnWidth = SheetCell.Form.left.pictureSize.width + 2 * columnInset
    private static let columnInset = 10.0
    private static let cellGap = 12.0
    /// How high the row over the bar is with the room above and below the cells in it, and that room, which is also between
    /// one picture and the next.
    static let rowHeight = SheetCell.Form.bottom.height + 2 * rowInset
    private static let rowInset = 14.0
    /// What the focus ring of the last cell needs beyond it.
    private static let ring = 2.0
    /// How wide the line is around the row while that has the focus itself.
    private static let focusLine = 2.0

    /// Where they are.
    let place: SheetPlacement
    /// At the bottom edge the button of the sheet shown, which is not in this view.
    let shownButton: ShownSheetButton?
    private let canvas: CanvasView
    /// Whether Escape shuts the open row now: what comes before that in the window, as text being typed or a press on the board,
    /// has it first.
    private let escapeShutsRow: () -> Bool
    private let onEvent: (Event) -> Void
    private let row = SheetRow()
    private let scroll = SheetTabScrollView()
    private var tabs: [SheetTab] = []
    /// The board the tabs are of.
    private var snapshot: BoardSnapshot?
    /// Draws the pictures; nil while the tabs have names alone.
    private var drawer: SheetPreviewDrawer?
    private var buttons: [SheetID: SheetButton] = [:]
    private var naming: NameField?
    /// Nil while the row is shut, and in the other places, where the tabs are always there.
    private var opening: Opening?
    /// While it is set, it has the mouse in the app's windows first, and what it returns true for reaches nothing else.
    var takesMouse: ((NSEvent) -> Bool)? {
        didSet { hearEvents() }
    }
    /// Hears of the clicks in the app's windows, and of Escape, while there is a field or an open row to leave or something
    /// has the mouse first.
    private var events: Any?
    /// Whether a cell in the row is being pressed with the mouse: the one shown then stays under it for a second click.
    private var isClickingCell = false
    /// Scrolls the cell clicked last into view once a second click would come too late.
    private var revealing: Timer?
    /// Which sheet what the mouse moves would go to, and where the pointer is in the window; nil while it moves nothing.
    private var aim: (value: SheetAim, point: NSPoint)?
    /// Scrolls the tabs while the pointer is held near an end of them, and when it did last.
    private var scrolling: (timer: Timer, last: CFTimeInterval)?
    /// Runs when they scrolled under a pointer that moves pictures or a round.
    var onAim: () -> Void = {}
    /// The size the tab shown was last scrolled into view at.
    private var revealedSize = NSSize.zero
    /// Whether the tabs, or what shows of them, are being changed: where they lie meanwhile is not where they stay.
    private var isSettling = false

    /// The focus goes to `canvas` when what had it in them goes. `onEvent` runs with each thing done in them.
    init(
        in place: SheetPlacement, over canvas: CanvasView, escapeShutsRow: @escaping () -> Bool, onEvent: @escaping (Event) -> Void
    ) {
        self.place = place
        self.canvas = canvas
        self.escapeShutsRow = escapeShutsRow
        self.onEvent = onEvent
        shownButton = place == .bottom ? ShownSheetButton() : nil
        super.init(frame: .zero)
        shownButton?.target = self
        shownButton?.action = #selector(pressShownButton(_:))
        row.translatesAutoresizingMaskIntoConstraints = false
        row.setAccessibilityElement(true)
        row.setAccessibilityRole(.tabGroup)
        row.setAccessibilityLabel("Sheets")
        // A line around all of it says that it has the focus.
        row.focusRingType = .none
        row.onKey = { [weak self] in self?.take($0) ?? false }
        row.onFocus = { [weak self] in self?.rowFocusChanged() }
        scroll.documentView = row
        scroll.onScroll = { [weak self] in
            self?.drawer?.draw()
            self?.followFocus()
        }
        scroll.onWheel = { [weak self] in self?.stopRevealing() }
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)
        isHidden = true
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            row.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        ])
        switch place {
        case .titleRow: layOutInTitleRow()
        case .left: layOutFromTheTopDown()
        case .bottom: layOutOverTheBar()
        }
    }

    /// Puts the tabs side by side, and a round plus after them.
    private func layOutInTitleRow() {
        row.spacing = 4
        let plus = add(ActionButton(symbol: "plus", named: "New Sheet") { [weak self] in self?.onEvent(.makeSheet) })
        plus.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        layOutSideBySide(plus, gap: Self.plusGap, end: 0)
    }

    /// Puts the cells side by side, and a plus as high as their pictures beside those. They scroll up to the edges around
    /// them, so that the focus ring of the first and the last one shows whole.
    private func layOutOverTheBar() {
        let (inset, margin) = (Self.rowInset, SheetCell.margin)
        row.spacing = inset - 2 * margin
        row.edgeInsets = NSEdgeInsets(top: inset - margin, left: inset - margin, bottom: inset - margin, right: Self.ring)
        // What is scrolled beside the cells comes to them from here, and goes on from them to the board.
        scroll.nextResponder = canvas
        let plus = add(NewSheetCell(
            symbol: "plus", named: "New Sheet", size: NSSize(width: 52, height: SheetCell.Form.bottom.pictureSize.height)
        ) { [weak self] in self?.onEvent(.makeSheet) })
        plus.cornerRadius = SheetCell.Form.bottom.pictureRadius
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.rowHeight),
            plus.topAnchor.constraint(equalTo: topAnchor, constant: inset),
        ])
        layOutSideBySide(plus, gap: inset - margin - Self.ring, end: inset)
    }

    /// Puts the tabs side by side as wide as they need, with `plus` `gap` after them and `end` before the end of this view.
    private func layOutSideBySide(_ plus: ActionButton, gap: Double, end: Double) {
        row.setHuggingPriority(.required, for: .horizontal)
        scroll.verticalScrollElasticity = .none
        // Gives way to the room there is for them, and the tabs then scroll.
        let width = scroll.widthAnchor.constraint(equalTo: row.widthAnchor)
        width.priority = .init(400)
        NSLayoutConstraint.activate([
            width,
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            plus.leadingAnchor.constraint(equalTo: scroll.trailingAnchor, constant: gap),
            plus.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -end),
            row.bottomAnchor.constraint(equalTo: scroll.contentView.bottomAnchor),
        ])
    }

    /// Puts the cells below each other as high as they need, and a plus as wide as they are after them. They scroll up to
    /// the edges around them, so that the focus ring of the first and the last one shows whole.
    private func layOutFromTheTopDown() {
        let margin = SheetCell.margin
        row.orientation = .vertical
        row.spacing = Self.cellGap - 2 * margin
        row.edgeInsets = NSEdgeInsets(top: Self.columnInset - margin, left: 0, bottom: Self.ring, right: 0)
        row.setHuggingPriority(.required, for: .vertical)
        scroll.horizontalScrollElasticity = .none
        // What is scrolled beside the cells comes to them from here, and goes on from them to the board.
        scroll.nextResponder = canvas
        let plus = add(NewSheetCell(
            symbol: "plus", named: "New Sheet", size: NSSize(width: SheetCell.Form.left.pictureSize.width, height: 34)
        ) { [weak self] in self?.onEvent(.makeSheet) })
        // Gives way to the room the window has for them, and the cells then scroll.
        let height = scroll.heightAnchor.constraint(equalTo: row.heightAnchor)
        height.priority = .init(400)
        NSLayoutConstraint.activate([
            height,
            widthAnchor.constraint(equalToConstant: Self.columnWidth),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            plus.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: Self.cellGap - margin - Self.ring),
            plus.centerXAnchor.constraint(equalTo: centerXAnchor),
            plus.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Self.columnInset),
            row.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
        ])
    }

    private func add<Plus: ActionButton>(_ plus: Plus) -> Plus {
        plus.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .medium)
        plus.contentTintColor = TitleRow.quietColor
        plus.translatesAutoresizingMaskIntoConstraints = false
        addSubview(plus)
        return plus
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes its tabs itself")
    }

    /// Whether each has a small picture of its sheet. A tab shows its name alone without, and a cell an empty picture.
    var showsThumbnails: Bool {
        get { drawer != nil }
        set {
            guard newValue != showsThumbnails else { return }
            drawer = newValue ? SheetPreviewDrawer(inView: { [weak self] in self?.inView ?? [] }) { [weak self] sheet, picture in
                self?.buttons[sheet]?.picture = picture
                self?.showPictureOnButton()
            } : nil
            if let form = cellForm { drawer?.size = form.pictureSize }
            keepInView {
                for case let tab as SheetTabButton in buttons.values { tab.showsPicture = newValue }
            }
            drawPictures()
        }
    }

    /// Shows `tabs`, one for each of the sheets of `snapshot`, in this order, and the field of the name `edit` typed for
    /// one of them. A field open for that sheet stays as it is.
    func show(_ tabs: [SheetTab], of snapshot: BoardSnapshot?, naming edit: SheetEditing.NameEdit?) {
        self.snapshot = snapshot
        show(tabs, naming: edit)
        drawPictures()
    }

    /// How large the cells are; nil in the title row, which has tabs.
    private var cellForm: SheetCell.Form? {
        switch place {
        case .titleRow: nil
        case .left: .left
        case .bottom: .bottom
        }
    }

    /// The sheets whose tabs are in view, the one shown first. At the bottom edge that one always is, on its button, and the
    /// others are while the row is open.
    private var inView: [SheetID] {
        let visible = scroll.documentVisibleRect
        return tabs.filter { tab in
            if place == .bottom, tab.isShown || !isOpen { return tab.isShown }
            return buttons[tab.id].map { visible.intersects($0.frame) } ?? false
        }.sorted { $0.isShown && !$1.isShown }.map(\.id)
    }

    /// The picture of the sheet shown is on its button as it is in its cell.
    private func showPictureOnButton() {
        shownButton?.picture = shownTab?.picture
    }

    /// Puts the picture there is in each tab, none of another board's, and draws those that are missing in view.
    private func drawPictures() {
        guard let drawer, let snapshot else { return }
        drawer.read(snapshot)
        for (sheet, button) in buttons { button.picture = drawer.picture(of: sheet) }
        showPictureOnButton()
        drawer.draw()
    }

    private func show(_ tabs: [SheetTab], naming edit: SheetEditing.NameEdit?) {
        let moves = naming?.tab.tab.id != edit?.sheet
        guard moves || tabs != self.tabs else { return }
        keepInView {
            // Its editor goes before the tab under it can.
            if moves { closeField() }
            if tabs != self.tabs { show(tabs) }
            if moves, let edit, let tab = buttons[edit.sheet] { openField(with: edit.text, over: tab) }
        }
        guard moves, let naming else { return }
        layoutTabs()
        stopRevealing()
        naming.tab.reveal()
        window?.makeFirstResponder(naming.field)
        let editor = naming.field.currentEditor() as? NSTextView
        // What is dropped on the window goes to the board also here, and never into the name.
        editor?.unregisterDraggedTypes()
        // AppKit leaves room at the sides of a centred name, but not when it scrolls to its end: the last letter would be cut.
        if cellForm != nil { editor?.textContainer?.lineFragmentPadding = 0 }
    }

    private func show(_ tabs: [SheetTab]) {
        self.tabs = tabs
        shownButton?.summary = BoardStatus.summary(of: tabs)
        isHidden = tabs.isEmpty
        // In the open row the keys stay when the cell that had them goes.
        if opening?.focus.read(tabs, focused: focusedCell?.tab.id) == true { row.takeFocus() }
        for (id, button) in buttons where !tabs.contains(where: { $0.id == id }) {
            // Elsewhere they go to the board once the tab that had them is gone.
            if window?.firstResponder === button { window?.makeFirstResponder(canvas) }
            button.removeFromSuperview()
            buttons[id] = nil
        }
        for (index, tab) in tabs.enumerated() {
            let button = buttons[tab.id] ?? makeButton(for: tab)
            button.tab = tab
            if row.arrangedSubviews.dropFirst(index).first !== button { row.insertArrangedSubview(button, at: index) }
        }
        row.setAccessibilityTabs(NSAccessibility.unignoredChildren(from: row.arrangedSubviews))
    }

    private func makeButton(for tab: SheetTab) -> SheetButton {
        let onMove: (SheetID, Int) -> Void = { [weak self] in self?.moveFocus(from: $0, by: $1) }
        let onEdit: (SheetID) -> Void = { [weak self] in self?.onEvent(.edit($0)) }
        let button: SheetButton
        if let form = cellForm {
            button = SheetCell(tab, form: form, onMove: onMove, onEdit: onEdit)
            button.isOverBar = place == .bottom
        } else {
            let tab = SheetTabButton(tab, onMove: onMove, onEdit: onEdit)
            tab.showsPicture = showsThumbnails
            button = tab
        }
        button.target = self
        button.action = #selector(press(_:))
        buttons[tab.id] = button
        return button
    }

    @objc private func press(_ sender: SheetButton) {
        let click = NSApp.currentEvent.flatMap { $0.type == .leftMouseUp ? $0 : nil }
        // The first click of a double-click showed the tab. Where that moved the tabs, the second is on another one.
        guard click?.clickCount != 2 || !sender.tab.isShown else { return onEvent(.edit(sender.tab.id)) }
        isClickingCell = click != nil && place == .bottom
        // The keyboard goes on from the cell clicked, and not from the one the row opened at.
        if isClickingCell { window?.makeFirstResponder(sender) }
        onEvent(.choose(sender.tab.id))
        isClickingCell = false
    }

    @objc private func pressShownButton(_ sender: ShownSheetButton) {
        onEvent(isOpen ? .shutRow : .openRow)
    }

    // MARK: - What the mouse moves over them

    /// The sheet that pictures or a round go to when they are let go now.
    var offer: SheetAim.Offer? { aim?.value.offer }

    /// The mouse moves something that is on `source`, with the pointer at `point` of the window. False where neither they nor the
    /// button of the sheet shown are in front there. Only a tab offers its sheet, and says so. Near an end of what shows of the
    /// tabs, they scroll until the pointer leaves it or `stopAiming`.
    func aim(at point: NSPoint, from source: SheetID) -> Bool {
        let (hit, place, row) = (window?.view(at: point), aimedPoint(point), aimedRow)
        var value = aim?.value ?? SheetAim(from: source)
        value.aim(at: hit is SheetButton ? place : nil, in: row)
        aim = (value, point)
        for (sheet, button) in buttons { button.isTarget = sheet == value.offer?.sheet }
        let scrolls = hit?.isDescendant(of: scroll) == true && value.distance(over: 1, at: place, in: row) != 0
        if !scrolls { stopScrolling() } else if scrolling == nil { startScrolling() }
        return hit.map(isMine) ?? false
    }

    /// The mouse moves nothing any more.
    func stopAiming() {
        aim = nil
        stopScrolling()
        for button in buttons.values { button.isTarget = false }
    }

    private func aimedPoint(_ point: NSPoint) -> ViewPoint {
        let place = row.convert(point, from: nil)
        return ViewPoint(x: place.x, y: place.y)
    }

    private var aimedRow: SheetAim.Row {
        SheetAim.Row(
            axis: place == .left ? .down : .across,
            cells: tabs.compactMap { tab in
                buttons[tab.id].flatMap { $0.isHidden ? nil : .init(sheet: tab.id, name: tab.name, frame: ViewRect($0.frame)) }
            },
            visible: ViewRect(scroll.documentVisibleRect), length: place == .left ? row.frame.height : row.frame.width)
    }

    private func startScrolling() {
        stopRevealing()
        let timer = Timer(timeInterval: 1 / 120, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            MainActor.assumeIsolated { self.scrollOn() }
        }
        RunLoop.main.add(timer, forMode: .common)
        scrolling = (timer, CACurrentMediaTime())
    }

    private func stopScrolling() {
        scrolling?.timer.invalidate()
        scrolling = nil
    }

    private func scrollOn() {
        guard let aim, let scrolling else { return stopScrolling() }
        let now = CACurrentMediaTime()
        self.scrolling?.last = now
        let distance = aim.value.distance(over: now - scrolling.last, at: aimedPoint(aim.point), in: aimedRow)
        var origin = scroll.contentView.bounds.origin
        if place == .left { origin.y += distance } else { origin.x += distance }
        scroll.scrollAtOnce(to: origin)
        onAim()
    }

    // MARK: - The row over the bar

    /// Whether the row is open. It opens and shuts as its window says, which has the glass it is in come and go.
    var isOpen: Bool {
        get { opening != nil }
        set {
            guard newValue != isOpen else { return }
            opening = newValue ? Opening() : nil
            shownButton?.isOpen = newValue
            stopRevealing()
            hearEvents()
        }
    }

    /// Scrolls the cell to see into view, in the row that just opened, and has the pictures there drawn.
    func revealInRow() {
        layoutTabs()
        tabToSee?.reveal()
        drawer?.draw()
    }

    /// Scrolls `tab` into view once a second click on it would come too late to be one of a double-click.
    private func revealAfterClick(_ tab: SheetButton) {
        stopRevealing()
        revealing = Timer.scheduledTimer(withTimeInterval: NSEvent.doubleClickInterval, repeats: false) { [weak self, weak tab] _ in
            MainActor.assumeIsolated {
                self?.revealing = nil
                tab?.reveal()
            }
        }
    }

    private func stopRevealing() {
        revealing?.invalidate()
        revealing = nil
    }

    // MARK: - The focus

    /// Gives the focus to the tab `step` tabs after the one of `sheet`; past the ends it stays.
    private func moveFocus(from sheet: SheetID, by step: Int) {
        guard let index = tabs.firstIndex(where: { $0.id == sheet }), tabs.indices.contains(index + step) else { return }
        focus(tabs[index + step].id)
    }

    /// Gives the focus to the tab of `sheet`, which scrolls into view.
    private func focus(_ sheet: SheetID) {
        stopRevealing()
        settle { window?.makeFirstResponder(buttons[sheet]) }
    }

    /// The tab or the cell that has the focus itself.
    private var focusedCell: SheetButton? {
        (window?.firstResponder as? SheetButton).flatMap { buttons[$0.tab.id] === $0 ? $0 : nil }
    }

    /// Does `change`, after which the cells can lie elsewhere or show less, and has the focus follow once all of it is done.
    private func settle(_ change: () -> Void) {
        let isOutermost = !isSettling
        isSettling = true
        change()
        guard isOutermost else { return }
        isSettling = false
        followFocus()
    }

    /// Has the open row take the focus of a cell that is out of sight, which stays the one the keys go on from. Once a cell was
    /// scrolled away at one go, AppKit asks for one frame after the other for its focus ring until something else has the focus.
    /// Not while a name is typed: only the person ends that.
    private func followFocus() {
        guard !isSettling, naming == nil, let opening else { return }
        let visible = ViewRect(scroll.documentVisibleRect)
        if let cell = focusedCell, opening.focus.follow(cell.tab.id, at: ViewRect(cell.frame), visible: visible) { row.takeFocus() }
        guard let sheet = opening.focus.sheet, let cell = buttons[sheet],
              let words = opening.focus.words(in: tabs, isInSight: !RowFocus.isOutOfSight(ViewRect(cell.frame), in: visible))
        else { return }
        row.setAccessibilityValueDescription(words)
        guard opening.announced != sheet else { return }
        opening.announced = sheet
        if window?.isKeyWindow == true { announce("Sheets, \(words)") }
    }

    /// The row took the focus, or gave it to something else.
    private func rowFocusChanged() {
        showFocus(inKeyWindow: window?.isKeyWindow ?? false)
        guard !row.hasFocus else { return }
        row.setAccessibilityValueDescription(nil)
        opening?.focus.leave()
        opening?.announced = nil
    }

    /// Has a line around the row while that has the focus itself. The line stays where it is as the cells scroll, and there is none
    /// in a window that does not have the keys.
    func showFocus(inKeyWindow isKey: Bool) {
        guard row.hasFocus, isKey else {
            layer?.borderWidth = 0
            return
        }
        effectiveAppearance.performAsCurrentDrawingAppearance { layer?.borderColor = NSColor.controlAccentColor.cgColor }
        layer?.borderWidth = Self.focusLine
    }

    /// Does what the key `event` does while the row has the focus: what it does on the cell of the sheet the row has it for, which
    /// comes into view first. False for one that is the board's.
    private func take(_ event: NSEvent) -> Bool {
        guard event.isPlainKey, let opening, let sheet = opening.focus.sheet, let cell = buttons[sheet] else { return false }
        let key: RowFocus.Key
        switch (event.specialKey, event.charactersIgnoringModifiers) {
        case (.tab, _):
            window?.selectKeyView(following: cell)
            return true
        case (.backTab, _):
            window?.selectKeyView(preceding: cell)
            return true
        case (.carriageReturn, _), (.enter, _): key = .return
        case (_, " "): key = .space
        default:
            guard let step = event.specialKey.flatMap({ cellForm?.arrows[$0] }) else { return false }
            key = .step(step)
        }
        guard let request = opening.focus.request(for: key, in: tabs) else { return false }
        switch request {
        case .focus(let sheet): focus(sheet)
        case .choose(let sheet):
            focus(sheet)
            onEvent(.choose(sheet))
        case .edit(let sheet):
            focus(sheet)
            onEvent(.edit(sheet))
        }
        return true
    }

    /// Whether the focus is in them, or on the button of the sheet shown.
    var haveFocus: Bool { rowHasFocus || shownButton.map { $0 === window?.firstResponder } ?? false }

    /// Whether the focus is on a tab or on the plus, or in the field of a name.
    var rowHasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) ?? false }

    /// Gives the focus to the tab shown, or to the button of the sheet shown while the row is shut, or to the board when that
    /// one cannot have it, as while the tabs are away.
    func takeFocus() {
        let button: NSButton? = place == .bottom && !isOpen ? shownButton : shownTab
        let takes = button.map { $0.acceptsFirstResponder && !$0.isHiddenOrHasHiddenAncestor } ?? false
        window?.makeFirstResponder(takes ? button : canvas)
    }

    /// The cells scroll under the pointer anywhere in the glass they are in, as over the plus.
    override func scrollWheel(with event: NSEvent) {
        if cellForm != nil { scroll.scrollWheel(with: event) } else { super.scrollWheel(with: event) }
    }

    override func layout() {
        settle {
            super.layout()
            guard bounds.size != revealedSize else { return }
            revealedSize = bounds.size
            // The tabs lie where the size leaves them only once the views between are laid out too.
            for view in subviews { view.layoutSubtreeIfNeeded() }
            tabToSee?.reveal()
        }
        drawer?.draw()
    }

    /// The tab shown.
    private var shownTab: SheetButton? { tabs.first(where: \.isShown).flatMap { buttons[$0.id] } }

    /// The tab to have in view: the one a name is typed for, or else the one shown.
    private var tabToSee: SheetButton? { naming?.tab ?? shownTab }

    /// Does `change`, after which tabs can be wider, narrower or gone, and scrolls the tab to see back into view when that
    /// took it out. One scrolled away before stays away. Another tab shown than before is scrolled into view in any case.
    private func keepInView(_ change: () -> Void) {
        settle {
            let (wasInView, before) = (tabToSee?.isInView ?? false, shownTab)
            change()
            // Nothing of a row that is shut is in view: it opens at the sheet shown.
            guard place != .bottom || isOpen else { return }
            let isOther = shownTab !== before
            guard wasInView || isOther else { return }
            layoutTabs()
            guard let tab = isOther ? shownTab : tabToSee, isOther || !tab.isInView else { return }
            if isOther, isClickingCell { return revealAfterClick(tab) }
            stopRevealing()
            tab.reveal()
        }
    }

    /// Puts the tabs where their sizes, and the room the window has for them, leave them.
    private func layoutTabs() {
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    // MARK: - Typing a name

    /// Opens a field with `name` in it over `tab`: a tab in the title row is as wide as what is typed needs.
    private func openField(with name: String, over tab: SheetButton) {
        let field = NSTextField(string: name)
        field.font = tab.nameFont
        field.alignment = cellForm != nil ? .center : .natural
        field.isBordered = false
        field.drawsBackground = false
        // The tab draws it.
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byClipping
        field.cell?.isScrollable = true
        field.cell?.setAccessibilityLabel("Name of sheet ‘\(tab.tab.name)’")
        field.delegate = self
        field.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(field)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo: tab.fieldSpace.leadingAnchor),
            field.trailingAnchor.constraint(equalTo: tab.fieldSpace.trailingAnchor),
            field.centerYAnchor.constraint(equalTo: tab.fieldSpace.centerYAnchor),
        ])
        tab.typed = name
        naming = NameField(field: field, tab: tab, before: window?.firstResponder)
        hearEvents()
    }

    /// Takes the field away. The focus, when that is still in it, goes back to the tab or the plus it came from, or else
    /// to the board. In the row over the bar it goes to the cell of the name.
    private func closeField() {
        guard let naming else { return }
        self.naming = nil
        hearEvents()
        if let editor = naming.field.currentEditor(), window?.firstResponder === editor {
            let before = place == .bottom ? naming.tab : (naming.before as? NSView).flatMap { $0.isDescendant(of: self) ? $0 : nil }
            window?.makeFirstResponder(before ?? canvas)
        }
        naming.field.removeFromSuperview()
        naming.tab.typed = nil
    }

    // MARK: - Leaving the field and the row

    /// Hears of clicks and keys while there is something to leave or something has the mouse first, and of none otherwise.
    private func hearEvents() {
        let isNeeded = naming != nil || opening != nil || takesMouse != nil
        if isNeeded, events == nil {
            let kinds: NSEvent.EventTypeMask = [.leftMouseDown, .leftMouseDragged, .leftMouseUp, .keyDown]
            events = NSEvent.addLocalMonitorForEvents(matching: kinds) { [weak self] event in
                guard let self else { return event }
                return self.heard(event)
            }
        } else if !isNeeded, let events {
            NSEvent.removeMonitor(events)
            self.events = nil
        }
    }

    /// A click in the window beside the field leaves it, and one beside the row and its button shuts that, whether what is
    /// clicked takes the focus or not. Escape shuts the row wherever the focus is in the window, but for what has it first.
    private func heard(_ event: NSEvent) -> NSEvent? {
        if event.type != .keyDown, let takesMouse, takesMouse(event) { return nil }
        switch event.type {
        case .keyDown:
            guard isOpen, event.window === window, event.charactersIgnoringModifiers == "\u{1b}", event.isPlainKey, escapeShutsRow()
            else { return event }
            onEvent(.shutRow)
            return nil
        case .leftMouseDragged:
            break
        case .leftMouseUp:
            leaveAfterClick()
        default:
            guard event.window === window else { return event }
            if let field = naming?.field, !field.bounds.contains(field.convert(event.locationInWindow, from: nil)) {
                naming?.isLeft = true
            }
            if let opening, !isOverRow(event) { opening.isLeft = true }
            leaveAfterClick()
        }
        return event
    }

    /// Whether `click` is on the row or on its button, and on nothing that lies over them.
    private func isOverRow(_ click: NSEvent) -> Bool {
        window?.view(at: click.locationInWindow).map(isMine) ?? false
    }

    /// Whether `view` is in the row, or in its button.
    private func isMine(_ view: NSView) -> Bool {
        view.isDescendant(of: self) || shownButton.map(view.isDescendant) ?? false
    }

    /// Leaves the field and shuts the row, where they are to be, once no click is under way: the tabs can move then, and
    /// what is pressed is to stay under the pointer until it did what it does.
    private func leaveAfterClick() {
        let field = naming.flatMap { $0.isLeft ? $0.field : nil }
        let opening = opening.flatMap { $0.isLeft ? $0 : nil }
        guard field != nil || opening != nil else { return }
        RunLoop.main.perform(inModes: [.default]) { [weak self] in
            MainActor.assumeIsolated {
                // The button is still down, or came up and what is pressed has not heard of it: that event asks again.
                let isClicking = NSEvent.pressedMouseButtons & 1 != 0
                    || NSApp.nextEvent(matching: .leftMouseUp, until: nil, inMode: .default, dequeue: false) != nil
                guard let self, !isClicking else { return }
                if let field, self.naming?.field === field { self.onEvent(.leave) }
                if let opening, self.opening === opening { self.onEvent(.shutRow) }
            }
        }
    }
}

extension SheetTabs: NSTextFieldDelegate {
    func controlTextDidChange(_ notification: Notification) {
        // The editor's own text: asking the field for it would end what an input method composes.
        guard let naming, let text = naming.field.currentEditor()?.string else { return }
        keepInView { naming.tab.typed = text }
        onEvent(.type(text))
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        naming?.isLeft = true
        leaveAfterClick()
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(insertNewline(_:)):
            onEvent(.commit)
        case #selector(cancelOperation(_:)):
            onEvent(.giveUp)
        case #selector(insertTab(_:)), #selector(insertBacktab(_:)):
            // The field lies in the tab: the focus goes on from there.
            let tab = naming?.tab
            onEvent(.leave)
            guard let tab else { return true }
            if selector == #selector(insertTab(_:)) { window?.selectKeyView(following: tab) } else { window?.selectKeyView(preceding: tab) }
        default:
            return false
        }
        return true
    }
}

/// Holds the tabs in order. What does not fit of those from the top down is below, as it is after those side by side. It has
/// the focus only when `takeFocus` gives it that: no click and no Tab does.
@MainActor
private final class SheetRow: NSStackView {
    /// Runs with each key pressed while it has the focus. True for one that did something: the others go on to the board.
    var onKey: (NSEvent) -> Bool = { _ in false }
    /// Runs as it gets the focus, and as it loses it.
    var onFocus: () -> Void = {}
    private(set) var hasFocus = false {
        didSet { if hasFocus != oldValue { onFocus() } }
    }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { hasFocus }
    override var canBecomeKeyView: Bool { false }

    func takeFocus() {
        // AppKit asks before it gives it.
        hasFocus = true
        if window?.makeFirstResponder(self) != true { hasFocus = false }
    }

    override func resignFirstResponder() -> Bool {
        hasFocus = false
        return super.resignFirstResponder()
    }

    override func keyDown(with event: NSEvent) {
        if !onKey(event) { super.keyDown(with: event) }
    }
}

extension ViewRect {
    init(_ rect: NSRect) {
        self.init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
    }
}

extension NSScrollView {
    /// Has what it shows start at `origin` now, and not over time.
    func scrollAtOnce(to origin: NSPoint) {
        contentView.scroll(to: origin)
        reflectScrolledClipView(contentView)
    }
}

/// Scrolls the tabs the way they go on, with a mouse wheel too. Where all of them fit, a scroll over them moves the board,
/// as it does over the controls.
@MainActor
private final class SheetTabScrollView: NSScrollView {
    /// How far one step of a mouse wheel scrolls, in points.
    private static let wheelStep = 40.0
    /// Runs when other tabs can have come into view.
    var onScroll: () -> Void = {}
    /// Runs when the person scrolls the tabs.
    var onWheel: () -> Void = {}

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        automaticallyAdjustsContentInsets = false
        // The tabs in it are the element: a scroll area around them says nothing more.
        setAccessibilityElement(false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the tabs make their scroll view themselves")
    }

    override func scrollWheel(with event: NSEvent) {
        guard let all = documentView?.frame.size, all.width > contentView.bounds.width || all.height > contentView.bounds.height
        else {
            nextResponder?.scrollWheel(with: event)
            return
        }
        onWheel()
        guard !event.hasPreciseScrollingDeltas, event.scrollingDeltaX == 0 else { return super.scrollWheel(with: event) }
        var visible = contentView.bounds
        // Of the two ways it goes on in one alone, and stays where it is in the other.
        visible.origin.x -= event.scrollingDeltaY * Self.wheelStep
        visible.origin.y -= event.scrollingDeltaY * Self.wheelStep
        scrollAtOnce(to: contentView.constrainBoundsRect(visible).origin)
    }

    override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        onScroll()
    }

    /// The keys a tab does not take are the board's: they scroll no tabs.
    override func keyDown(with event: NSEvent) {
        nextResponder?.keyDown(with: event)
    }
}
