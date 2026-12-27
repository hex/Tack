import AppKit
import TackCore
import TackViewer

/// The rows of the list, whose keys the window takes.
@MainActor
private final class ObjectTable: NSTableView {
    var onKey: (BoardKey) -> Bool = { _ in false }
    var onLeave: (_ backwards: Bool) -> Void = { _ in }

    override func keyDown(with event: NSEvent) {
        if let key = BoardKey(event), onKey(key) { return }
        switch event.specialKey {
        case .tab?: onLeave(false)
        case .backTab?: onLeave(true)
        default: super.keyDown(with: event)
        }
    }
}

/// The marks of the sheet shown from the front one back, and under them the pictures that others cover, in glass at the right of the
/// window. The row with the keyboard need not be what is selected on the board.
@MainActor
final class ObjectsCard: CommentSurface, PlacedCard, NSTableViewDelegate, NSTableViewDataSource {
    private static let rowHeight = 46.0
    private static let roomBelowList = 6.0

    private let title = NSTextField(labelWithString: "Objects")
    private let closeButton: ActionButton
    private let scroll = NSScrollView()
    private let table = ObjectTable()
    private let column = NSTableColumn(identifier: .init("Objects"))
    private let hint = WrappingLabel("No marks on this sheet.")
    private(set) var list: ObjectList?
    private var rows: [SheetObject] = []
    private let onChoose: (SheetObject) -> Void
    private let onEdit: (SheetObject) -> Void

    /// `onKey` takes the keys of the list, `onChoose` runs with what is clicked, and `onEdit` with what is double-clicked.
    init(
        onClose: @escaping () -> Void, onKey: @escaping (BoardKey) -> Bool, onChoose: @escaping (SheetObject) -> Void,
        onEdit: @escaping (SheetObject) -> Void
    ) {
        closeButton = ActionButton(symbol: "xmark", named: "Close", onPress: onClose)
        self.onChoose = onChoose
        self.onEdit = onEdit
        super.init(radius: 16)
        setAccessibilityLabel("Objects")
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = Self.quiet
        scroll.drawsBackground = false
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets.bottom = Self.roomBelowList
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.rowHeight = Self.rowHeight
        table.columnAutoresizingStyle = .noColumnAutoresizing
        column.minWidth = 1
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(chooseClicked)
        table.doubleAction = #selector(editClicked)
        table.onKey = onKey
        table.onLeave = { [weak self] backwards in
            guard let self else { return }
            if backwards { window?.selectKeyView(preceding: table) } else { window?.selectKeyView(following: table) }
        }
        table.setAccessibilityLabel("Objects")
        table.nextKeyView = closeButton
        for view in [title, closeButton, scroll, hint] as [NSView] { face.addSubview(view) }
    }

    /// What the keyboard is at, or was.
    var focus: SheetObject? { rows.indices.contains(table.selectedRow) ? rows[table.selectedRow] : nil }

    /// Shows `next`. The row that was at stays, or the one that takes its place.
    func show(_ next: ObjectList) {
        let (before, focus, origin) = (list, focus, scroll.contentView.bounds.origin)
        let isAnother = before?.marks.sheet != next.marks.sheet || rows != next.rows
        list = next
        if isAnother {
            rows = next.rows
            table.reloadData()
            let row = focus.flatMap { before?.survivor(of: $0, in: next) }.flatMap(rows.firstIndex)
            table.selectRowIndexes(row.map { IndexSet(integer: $0) } ?? [], byExtendingSelection: false)
            if before?.marks.sheet == next.marks.sheet { scroll.contentView.scroll(to: origin) }
            onResize()
        } else {
            // Only what shows is there to change.
            table.enumerateAvailableRowViews { view, index in
                (view.view(atColumn: 0) as? ObjectCell)?.show(next, at: index)
            }
        }
    }

    /// Has the keyboard at the row of `object`, or at the first one.
    func takeKeyboard(at object: SheetObject? = nil) {
        window?.makeFirstResponder(table)
        let index = object.flatMap(rows.firstIndex) ?? 0
        guard !rows.isEmpty else { return }
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
        guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: true) else { return }
        NSAccessibility.post(element: cell, notification: .focusedUIElementChanged)
    }

    /// Whether the rows have it, and not the button.
    var listHasKeyboard: Bool { window?.firstResponder === table }

    func fit(width: CGFloat, maximumHeight: CGFloat) -> CGFloat {
        title.frame = NSRect(x: 14, y: 12, width: max(1, width - 56), height: 20)
        closeButton.frame = NSRect(x: width - 36, y: 8, width: 28, height: 28)
        let count = rows.count
        hint.isHidden = count > 0
        scroll.isHidden = count == 0
        guard count > 0 else {
            let inside = max(1, width - 28), height = hint.height(at: inside)
            hint.frame = NSRect(x: 14, y: 44, width: inside, height: height)
            return hint.frame.maxY + 14
        }
        column.width = max(1, width - (scroll.scrollerStyle == .legacy
            ? NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy) : 0))
        let body = min(max(0, maximumHeight - 46), CGFloat(count) * Self.rowHeight + Self.roomBelowList)
        scroll.frame = NSRect(x: 0, y: 40, width: width, height: body)
        return 46 + body
    }

    @objc private func chooseClicked() { if let object = clicked { onChoose(object) } }
    @objc private func editClicked() { if let object = clicked { onEdit(object) } }

    private var clicked: SheetObject? { rows.indices.contains(table.clickedRow) ? rows[table.clickedRow] : nil }

    /// With the keyboard on the button.
    override func cancelOperation(_ sender: Any?) { _ = table.onKey(.escape) }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ChosenRow() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let list else { return nil }
        let id = NSUserInterfaceItemIdentifier("Object")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? ObjectCell ?? ObjectCell()
        cell.identifier = id
        cell.show(list, at: row)
        return cell
    }
}

/// One mark: its layer, what it is and where it lies. Or one picture, and how much of it shows.
@MainActor
private final class ObjectCell: NSView {
    private let layerNumber = NSTextField(labelWithString: "")
    private let kind = NSTextField(labelWithString: "")
    private let detail = NSTextField(labelWithString: "")
    private let target = NSTextField(labelWithString: "")
    /// Says that it is selected on the board.
    private let selected = NSView()

    init() {
        super.init(frame: .zero)
        layerNumber.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .medium)
        layerNumber.alignment = .right
        kind.font = .systemFont(ofSize: 13, weight: .medium)
        detail.font = .systemFont(ofSize: 12)
        target.font = .systemFont(ofSize: 11.5, weight: .medium)
        for label in [layerNumber, detail, target] { label.textColor = CommentSurface.quiet }
        detail.lineBreakMode = .byTruncatingTail
        target.lineBreakMode = .byTruncatingMiddle
        selected.wantsLayer = true
        selected.layer?.cornerRadius = 3
        for view in [layerNumber, kind, detail, target, selected] {
            // The row says it all at once.
            (view as? NSTextField)?.cell?.setAccessibilityElement(false)
            addSubview(view)
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.row)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the list of the marks makes its rows")
    }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ list: ObjectList, at index: Int) {
        if index < list.marks.rows.count { show(list.marks.rows[index]) } else { show(list.pictures[index - list.marks.rows.count]) }
        needsLayout = true
    }

    private func show(_ picture: ObjectList.Picture) {
        layerNumber.stringValue = ""
        kind.stringValue = picture.name
        detail.stringValue = ""
        target.stringValue = picture.detail.prefix(1).uppercased() + picture.detail.dropFirst()
        toolTip = nil
        showSelected(picture.selected)
        setAccessibilityLabel(picture.accessibilityLabel)
    }

    private func showSelected(_ isSelected: Bool) {
        selected.isHidden = !isSelected
        selected.layer?.backgroundColor = NSColor.controlAccentColor.inDarkWindow
    }

    private func show(_ row: MarkList.Row) {
        layerNumber.stringValue = "\(row.layer)"
        kind.stringValue = row.kind
        detail.stringValue = row.glance
        target.stringValue = row.target
        toolTip = row.glance
        showSelected(row.selected)
        setAccessibilityLabel(row.accessibilityLabel)
    }

    override func layout() {
        super.layout()
        layerNumber.frame = NSRect(x: 10, y: 7, width: 24, height: 15)
        let name = ceil(kind.fittingSize.width)
        kind.frame = NSRect(x: 42, y: 5, width: name, height: 17)
        let end = bounds.width - 28
        detail.frame = NSRect(x: 42 + name + 6, y: 6, width: max(0, end - 48 - name), height: 16)
        target.frame = NSRect(x: 42, y: 24, width: max(0, end - 42), height: 15)
        selected.frame = NSRect(x: bounds.width - 22, y: 20, width: 6, height: 6)
    }

    /// Assistive technology is shown the cell as the row, and so which one has the keyboard and is chosen too.
    override func isAccessibilitySelected() -> Bool { (superview as? NSTableRowView)?.isSelected ?? false }

    override func isAccessibilityFocused() -> Bool {
        guard let row = superview as? NSTableRowView else { return false }
        return row.isSelected && window?.firstResponder === row.superview
    }
}
