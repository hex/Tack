import AppKit
import TackCore
import TackViewer

/// The list between the title and the foot of the Comments card.
@MainActor
private final class CommentTable: NSTableView {
    var onKey: (UInt16) -> Bool = { _ in false }
    var actionsForRow: (Int) -> NSMenu? = { _ in nil }

    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty, onKey(event.keyCode) { return }
        super.keyDown(with: event)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        actionsForRow(row(at: convert(event.locationInWindow, from: nil)))
    }
}

/// The comment chosen, in a soft frame that has the accent's edge while the list has the keyboard.
@MainActor
final class ChosenRow: NSTableRowView {
    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override func drawSelection(in dirtyRect: NSRect) {
        let frame = NSBezierPath(roundedRect: bounds.insetBy(dx: 6, dy: 2), xRadius: 10, yRadius: 10)
        NSColor.white.withAlphaComponent(0.09).setFill()
        frame.fill()
        guard isEmphasized else { return }
        NSColor.controlAccentColor.setStroke()
        frame.lineWidth = 1.5
        frame.stroke()
    }
}

/// A heading or a comment in reading order. Within each section the numbers keep their order.
private enum CardLine: Equatable {
    case section(String)
    case batch(CommentList.Batch)
    case comment(CommentList.Row, otherSheet: Bool)

    var key: String {
        switch self {
        case .section(let title): title
        case .batch(let group): "Batch \(group.batch.number)"
        case .comment(let row, _): "\(row.state) \(row.item.number)"
        }
    }

    var comment: CommentList.Row? {
        guard case .comment(let row, _) = self else { return nil }
        return row
    }
}

/// The board window supplies the reading, the outcome of Send and the actions of the person reviewing it.
@MainActor
final class CommentsCard: CommentSurface, PlacedCard, NSTableViewDelegate, NSTableViewDataSource {
    private let title = NSTextField(labelWithString: "Comments")
    private let closeButton: ActionButton
    private let scroll = NSScrollView()
    private let table = CommentTable()
    /// Between the frame of the last comment and the line above the foot, as between the frame of the first and its heading.
    private static let roomBelowList = 6.0
    /// How to write the first comment, while there is none.
    private let hint = WrappingLabel("Select a picture and say what to change.")
    private let firstButton: ActionButton
    private let column = NSTableColumn(identifier: .init("Comments"))
    private let rule = NSBox()
    private let dot = NSView()
    /// Who waits, or what became of the last Send.
    private let foot = WrappingLabel("")
    private let sendButton: MainButton
    private let onReveal: (CommentList.Row) -> Void
    private let onEdit: (CommentList.Row) -> Void
    private let onPlacePin: (CommentList.Row) -> Void
    private let onRemove: (CommentList.Row) -> Void
    private let onCopy: (Int64) -> Bool
    private let onEscape: () -> Void
    /// Runs with the number of the comment chosen, and with nil once none is.
    private let onChoose: (Int64?) -> Void
    private var lines: [CardLine] = []
    private var expanded: Set<Int64> = []
    private let measure = CommentCell(frame: .zero)
    private var heights: [CGFloat] = []
    private var lineWidth: CGFloat = 0

    /// `onCopy` puts the batch of that number on the clipboard, and gives whether it is there.
    init(onClose: @escaping () -> Void, onFirst: @escaping () -> Void, onReveal: @escaping (CommentList.Row) -> Void,
         onEdit: @escaping (CommentList.Row) -> Void, onPlacePin: @escaping (CommentList.Row) -> Void,
         onRemove: @escaping (CommentList.Row) -> Void,
         onSend: @escaping () -> Void, onCopy: @escaping (Int64) -> Bool, onEscape: @escaping () -> Void,
         onChoose: @escaping (Int64?) -> Void) {
        closeButton = ActionButton(symbol: "xmark", named: "Close", onPress: onClose)
        sendButton = MainButton(title: "Send", onPress: onSend)
        firstButton = ActionButton(title: "Comment on Picture", onPress: onFirst)
        self.onReveal = onReveal
        self.onEdit = onEdit
        self.onPlacePin = onPlacePin
        self.onRemove = onRemove
        self.onCopy = onCopy
        self.onEscape = onEscape
        self.onChoose = onChoose
        super.init(radius: 16)
        title.font = .systemFont(ofSize: 15, weight: .semibold)
        rule.boxType = .separator
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 4
        dot.layer?.backgroundColor = NSColor.systemGreen.inDarkWindow
        foot.font = .systemFont(ofSize: 13, weight: .medium)
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = Self.quiet
        scroll.drawsBackground = false
        // Also scrolled to its end.
        scroll.automaticallyAdjustsContentInsets = false
        scroll.contentInsets.bottom = Self.roomBelowList
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = table
        table.style = .plain
        table.headerView = nil
        table.backgroundColor = .clear
        table.intercellSpacing = .zero
        table.columnAutoresizingStyle = .noColumnAutoresizing
        column.minWidth = 1
        table.addTableColumn(column)
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(revealChoice)
        table.doubleAction = #selector(openChoice)
        table.onKey = { [weak self] code in self?.key(code) ?? false }
        table.actionsForRow = { [weak self] index in self?.menu(at: index) }
        table.setAccessibilityLabel("Comments")
        table.nextKeyView = sendButton
        sendButton.nextKeyView = closeButton
        for view in [title, closeButton, scroll, hint, firstButton, rule, dot, foot, sendButton] as [NSView] {
            face.addSubview(view)
        }
    }

    /// The heading and the foot stay put as the comments scroll. The foot says nothing of a waiter until one was looked for.
    func show(_ list: CommentList, sheet: SheetID?, waiter: CommentWaiter?, message: String?, pending: Bool) {
        var next: [CardLine] = []
        func append(_ rows: [CommentList.Row]) {
            for row in rows { next.append(.comment(row, otherSheet: row.target.sheet != sheet)) }
        }
        if !list.open.isEmpty { next.append(.section("Open")) }
        append(list.open)
        if !list.batches.isEmpty { next.append(.section("Sent")) }
        for batch in list.batches {
            next.append(.batch(batch))
            append(batch.sent)
        }
        if !list.done.isEmpty { next.append(.section("Done")) }
        append(list.done)
        let changed = next != lines
        let enabled = !pending && !list.open.isEmpty
        let line = message ?? waiter?.line ?? ""
        guard changed || foot.stringValue != line || sendButton.isEnabled != enabled else { return }
        if changed { replaceLines(with: next) }
        if foot.stringValue != line {
            if !foot.stringValue.isEmpty, !line.isEmpty, window != nil, !isHiddenOrHasHiddenAncestor { announce(line) }
            foot.stringValue = line
        }
        dot.isHidden = message != nil || waiter != .waiting
        if sendButton.title != list.sendTitle {
            sendButton.title = list.sendTitle
            sendButton.cell?.setAccessibilityLabel(list.sendTitle)
        }
        let hadKeyboard = window?.firstResponder === sendButton
        sendButton.isEnabled = enabled
        if hadKeyboard, !enabled { takeKeyboard() }
        onResize()
    }

    /// Whether a picture is selected that the first comment can be written on.
    func allowFirst(_ allowed: Bool) {
        if firstButton.isEnabled != allowed { firstButton.isEnabled = allowed }
    }

    private func replaceLines(with next: [CardLine]) {
        let origin = scroll.contentView.bounds.origin
        let (choice, place) = (chosen?.item.number, table.selectedRow)
        let previous = Dictionary(uniqueKeysWithValues: lines.indices.map { (lines[$0].key, $0) })
        let keys = Set(next.map(\.key))
        let removed = IndexSet(lines.indices.filter { !keys.contains(lines[$0].key) })
        var inserted = IndexSet()
        var changed = IndexSet()
        var sizes: [CGFloat] = []
        expanded.formIntersection(next.compactMap { $0.comment?.item.number })
        for (index, line) in next.enumerated() {
            if let before = previous[line.key] {
                if line == lines[before] {
                    sizes.append(heights[before])
                    continue
                }
                changed.insert(index)
            } else {
                inserted.insert(index)
            }
            sizes.append(height(of: line))
        }
        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        defer { NSAnimationContext.endGrouping() }
        table.beginUpdates()
        lines = next
        heights = sizes
        table.removeRows(at: removed, withAnimation: [])
        table.insertRows(at: inserted, withAnimation: [])
        table.endUpdates()
        for index in changed { refresh(index) }
        if !changed.isEmpty { table.noteHeightOfRows(withIndexesChanged: changed) }
        if let choice {
            if let index = index(of: choice) {
                if index != table.selectedRow { table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false) }
            } else if window?.firstResponder === table, let beside = comment(near: place) {
                // The keys go on from where the comment was that is gone.
                table.selectRowIndexes(IndexSet(integer: beside), byExtendingSelection: false)
            } else {
                table.deselectAll(nil)
            }
        }
        scroll.contentView.scroll(to: origin)
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    /// The line of the comment at `place` or after it, or else of the last one before it.
    private func comment(near place: Int) -> Int? {
        let comments = lines.indices.filter { lines[$0].comment != nil }
        return comments.first { $0 >= place } ?? comments.last
    }

    /// Places the contents and gives the height for the window to use at this width.
    func fit(width: CGFloat, maximumHeight: CGFloat) -> CGFloat {
        let inside = max(1, width - 28)
        title.frame = NSRect(x: 14, y: 12, width: max(1, inside - 28), height: 20)
        closeButton.frame = NSRect(x: width - 36, y: 8, width: 28, height: 28)
        let button = min(inside, max(76, sendButton.fittingSize.width))
        let stacked = inside - button < 130
        let indent: CGFloat = dot.isHidden ? 0 : 18
        let room = max(1, inside - indent - (stacked ? 0 : button + 10))
        let words = foot.height(at: room)
        let bottom = 24 + (stacked ? words + 38 : max(30, words))
        let available = max(0, maximumHeight - 40 - bottom)
        let widthOfList = max(1, width - (scroll.scrollerStyle == .legacy ? NSScroller.scrollerWidth(
            for: .regular, scrollerStyle: .legacy) : 0))
        if lineWidth != widthOfList {
            lineWidth = widthOfList
            column.width = lineWidth
            heights = lines.map { height(of: $0) }
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0
                table.noteHeightOfRows(withIndexesChanged: IndexSet(lines.indices))
            }
        }
        for view in [hint, firstButton] as [NSView] { view.isHidden = !lines.isEmpty }
        var body = min(available, heights.reduce(0, +) + Self.roomBelowList)
        if lines.isEmpty {
            let height = hint.height(at: inside)
            hint.frame = NSRect(x: 14, y: 44, width: inside, height: height)
            firstButton.frame = NSRect(x: 14, y: hint.frame.maxY + 10, width: min(inside, firstButton.fittingSize.width), height: 28)
            body = firstButton.frame.maxY + 14 - 40
        }
        scroll.frame = NSRect(x: 0, y: 40, width: width, height: body)
        rule.frame = NSRect(x: 0, y: scroll.frame.maxY, width: width, height: 1)
        let top = scroll.frame.maxY + 12
        let middle = top + (stacked ? words : max(30, words)) / 2
        foot.frame = NSRect(x: 14 + indent, y: middle - words / 2, width: room, height: words)
        dot.frame = NSRect(x: 14, y: foot.frame.minY + 4, width: 8, height: 8)
        sendButton.frame = NSRect(x: width - 14 - button, y: stacked ? top + words + 8 : middle - 15, width: button, height: 30)
        return 40 + body + bottom
    }

    private func height(of line: CardLine) -> CGFloat {
        guard lineWidth > 0 else { return 44 }
        return measure.place(line, width: lineWidth, expanded: isExpanded(line))
    }

    private func isExpanded(_ line: CardLine) -> Bool {
        guard let number = line.comment?.item.number else { return false }
        return expanded.contains(number)
    }

    private func index(of number: Int64) -> Int? { lines.firstIndex { $0.comment?.item.number == number } }

    private var chosen: CommentList.Row? {
        lines.indices.contains(table.selectedRow) ? lines[table.selectedRow].comment : nil
    }

    /// The number of the comment chosen, when that is Open.
    var chosenOpen: Int64? { chosen.flatMap { $0.canEdit ? $0.item.number : nil } }

    /// Returns to a comment after Apply, or to the current choice on entering the list.
    func takeKeyboard(at number: Int64? = nil) {
        window?.makeFirstResponder(table)
        let wanted = (number ?? chosen?.item.number).flatMap { self.index(of: $0) }
        if let index = wanted ?? lines.firstIndex(where: { $0.comment != nil }) {
            select(index)
        }
    }

    /// Chooses the comment `number` when it is in the list. The keyboard stays where it is.
    func choose(_ number: Int64) {
        if let index = index(of: number) { select(index) }
    }

    private func select(_ index: Int) {
        table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    private func key(_ code: UInt16) -> Bool {
        switch code {
        case 125, 126:
            let step = code == 125 ? 1 : -1
            var index = table.selectedRow == -1 && step < 0 ? lines.count : table.selectedRow
            index += step
            while lines.indices.contains(index) {
                if lines[index].comment != nil { select(index); break }
                index += step
            }
        case 49: revealChoice()
        case 36, 76: openChoice()
        case 51, 117:
            if let chosen, chosen.canRemove { onRemove(chosen) }
        case 53: onEscape()
        case 48: leaveList()
        default: return false
        }
        return true
    }

    override func cancelOperation(_ sender: Any?) { onEscape() }

    /// Tab visits the buttons in view in reading order, including Copy Again on an empty batch.
    private func leaveList() {
        var previous: NSView = table
        let visible = table.rows(in: table.visibleRect)
        if visible.length > 0 {
            for index in visible.location..<NSMaxRange(visible) {
                let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? CommentCell
                if let button = cell?.actionButton {
                    previous.nextKeyView = button
                    previous = button
                }
            }
        }
        previous.nextKeyView = sendButton
        window?.selectNextKeyView(table)
    }

    @objc private func revealChoice() {
        if let chosen, chosen.revealSheet != nil { onReveal(chosen) }
    }

    @objc private func openChoice() {
        guard let chosen else { return }
        if chosen.canEdit { onEdit(chosen) }
        else {
            expand(chosen.item.number, show: true)
            announce(chosen.accessibilityLabel)
        }
    }

    private func expand(_ number: Int64, show: Bool) {
        guard let index = index(of: number), show != expanded.contains(number) else { return }
        if show { expanded.insert(number) } else { expanded.remove(number) }
        heights[index] = height(of: lines[index])
        refresh(index)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: index))
        }
        onResize()
    }

    private func menu(at index: Int) -> NSMenu? {
        guard lines.indices.contains(index), let row = lines[index].comment else { return nil }
        select(index)
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: title, action: action, keyEquivalent: "").target = self
        }
        if row.revealSheet != nil { add("Reveal", #selector(revealChoice)) }
        if row.canEdit {
            add("Edit", #selector(openChoice))
            add("Place Pin", #selector(placeChoice))
        }
        if row.canRemove { add("Remove", #selector(removeChoice)) }
        return menu
    }

    @objc private func placeChoice() {
        if let chosen, chosen.canEdit { onPlacePin(chosen) }
    }

    @objc private func removeChoice() {
        if let chosen, chosen.canRemove { onRemove(chosen) }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { lines.count }
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat { heights[row] }
    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { lines[row].comment != nil }
    func tableViewSelectionDidChange(_ notification: Notification) { onChoose(chosen?.item.number) }
    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { ChosenRow() }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("Comment")
        let cell = tableView.makeView(withIdentifier: id, owner: self) as? CommentCell ?? CommentCell(frame: .zero)
        cell.identifier = id
        show(lines[row], in: cell)
        return cell
    }

    private func refresh(_ index: Int) {
        guard let cell = table.view(atColumn: 0, row: index, makeIfNecessary: false) as? CommentCell else { return }
        show(lines[index], in: cell)
    }

    private func show(_ line: CardLine, in cell: CommentCell) {
        cell.onCopy = onCopy
        cell.onExpand = { [weak self] in self?.expand($0, show: $1) }
        cell.onReveal = onReveal
        cell.onEdit = onEdit
        cell.onPlacePin = onPlacePin
        cell.onRemove = onRemove
        cell.show(line, width: lineWidth, expanded: isExpanded(line))
    }
}

/// One reusable line of the list. Only the buttons take clicks away from the table.
@MainActor
private final class CommentCell: NSView {
    override var isFlipped: Bool { true }
    private let badge = NSView()
    private let number = NSTextField(labelWithString: "")
    private let caption = WrappingLabel("")
    private let words = WrappingLabel("")
    /// What is drawn on the picture.
    private let drawn = WrappingLabel("")
    private let inset = NSView()
    private let reply = WrappingLabel("")
    private var line: CardLine?
    private var expanded = false
    private var placedWidth: CGFloat = 0

    var onCopy: ((Int64) -> Bool)?
    var onExpand: ((Int64, Bool) -> Void)?
    var onReveal: ((CommentList.Row) -> Void)?
    var onEdit: ((CommentList.Row) -> Void)?
    var onPlacePin: ((CommentList.Row) -> Void)?
    var onRemove: ((CommentList.Row) -> Void)?

    private lazy var copyButton = ActionButton(title: "Copy Again") { [weak self] in
        guard let self, case .batch(let group) = self.line, self.onCopy?(group.batch.number) == true else { return }
        self.tellCopied(group.batch.number)
    }
    private lazy var more = ActionButton(title: "More") { [weak self] in
        guard let self, let row = self.line?.comment else { return }
        self.onExpand?(row.item.number, !self.expanded)
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        caption.textColor = CommentSurface.quiet
        number.font = .monospacedDigitSystemFont(ofSize: 12, weight: .bold)
        number.textColor = .white
        number.alignment = .center
        badge.wantsLayer = true
        badge.addSubview(number)
        words.font = .systemFont(ofSize: 13, weight: .medium)
        words.cell?.truncatesLastVisibleLine = true
        inset.wantsLayer = true
        inset.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.08).cgColor
        inset.layer?.cornerRadius = 8
        inset.addSubview(reply)
        reply.font = .systemFont(ofSize: 12.5)
        drawn.font = .systemFont(ofSize: 11.5, weight: .medium)
        drawn.textColor = CommentSurface.quiet
        for label in [caption, words, drawn, reply] { label.isSelectable = false }
        for button in [copyButton, more] {
            button.controlSize = .small
            button.font = .systemFont(ofSize: 11, weight: .medium)
        }
        for view in [badge, caption, words, drawn, inset, copyButton, more] as [NSView] { addSubview(view) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the Comments list makes its rows")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === copyButton || hit === more ? hit : nil
    }

    /// The button says for a moment that the batch is on the clipboard.
    private func tellCopied(_ batch: Int64) {
        announce("Copied batch \(batch)")
        copyButton.title = "Copied"
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            MainActor.assumeIsolated { self?.copyButton.title = "Copy Again" }
        }
    }

    var actionButton: ActionButton? {
        if !copyButton.isHidden { return copyButton }
        return more.isHidden ? nil : more
    }

    func show(_ line: CardLine, width: CGFloat, expanded: Bool) {
        self.line = line
        self.expanded = expanded
        _ = place(line, width: width, expanded: expanded)
        setAccessibilityElement(line.comment != nil)
        setAccessibilityRole(.row)
        setAccessibilityLabel(line.comment?.accessibilityLabel)
        setAccessibilityValue(line.comment?.drawings.joined(separator: ", "))
        var actions: [NSAccessibilityCustomAction] = []
        if let row = line.comment {
            if row.revealSheet != nil {
                actions.append(NSAccessibilityCustomAction(name: "Reveal") { [weak self] in
                    self?.onReveal?(row)
                    return self != nil
                })
            }
            if row.canEdit {
                actions.append(NSAccessibilityCustomAction(name: "Edit") { [weak self] in
                    self?.onEdit?(row)
                    return self != nil
                })
                actions.append(NSAccessibilityCustomAction(name: "Place Pin") { [weak self] in
                    self?.onPlacePin?(row)
                    return self != nil
                })
            }
            if row.canRemove {
                actions.append(NSAccessibilityCustomAction(name: "Remove") { [weak self] in
                    self?.onRemove?(row)
                    return self != nil
                })
            }
        }
        setAccessibilityCustomActions(actions)
    }

    /// Assistive technology is shown the cell as the row, and so which one is chosen too.
    override func isAccessibilitySelected() -> Bool { (superview as? NSTableRowView)?.isSelected ?? false }

    override func layout() {
        super.layout()
        if let line, bounds.width > 0, bounds.width != placedWidth {
            _ = place(line, width: bounds.width, expanded: expanded)
        }
    }

    /// The table measures a line with the same fonts and wrapping it displays.
    func place(_ line: CardLine, width: CGFloat, expanded: Bool) -> CGFloat {
        placedWidth = width
        let inside = max(1, width - 28)
        badge.isHidden = line.comment == nil
        words.isHidden = line.comment == nil
        drawn.isHidden = true
        inset.isHidden = true
        if case .batch = line {
            copyButton.isHidden = false
        } else {
            copyButton.isHidden = true
        }
        if line.comment == nil { more.isHidden = true }
        switch line {
        case .section(let title):
            caption.font = .systemFont(ofSize: 11, weight: .semibold)
            caption.stringValue = title.uppercased()
            caption.frame = NSRect(x: 14, y: 10, width: inside, height: 15)
            return 27
        case .batch(let group):
            caption.font = .systemFont(ofSize: 11.5, weight: .medium)
            caption.stringValue = group.heading
            copyButton.title = "Copy Again"
            copyButton.cell?.setAccessibilityLabel(group.copyLabel)
            let button = min(inside, max(74, copyButton.fittingSize.width))
            let stacked = inside - button < 130
            let room = stacked ? inside : inside - button - 8
            let height = caption.height(at: room)
            let total = stacked ? height + 26 : max(22, height)
            caption.frame = NSRect(x: 14, y: stacked ? 4 : 4 + (total - height) / 2, width: room, height: height)
            copyButton.frame = NSRect(x: width - 14 - button, y: stacked ? height + 8 : 4 + (total - 22) / 2,
                                      width: button, height: 22)
            return total + 8
        case .comment(let row, let otherSheet):
            number.stringValue = String(row.item.number)
            let tag = min(inside, max(22, ceil(number.intrinsicContentSize.width) + 6))
            let side: CGFloat = row.item.at == nil ? 22 : tag
            badge.frame = NSRect(x: 14, y: 10, width: tag, height: side)
            badge.layer?.cornerRadius = row.item.at == nil ? 6 : side / 2
            let isDone = if case .done = row.item.state { true } else { false }
            badge.layer?.backgroundColor = commentColor(isDone: isDone).inDarkWindow
            number.frame = NSRect(x: 0, y: (side - 16) / 2, width: tag, height: 16)
            let stacked = inside - tag < 100
            let x = stacked ? 14 : badge.frame.maxX + 10
            let room = max(1, width - x - 14)
            let top = stacked ? badge.frame.maxY + 6 : 10
            caption.font = .systemFont(ofSize: 11.5, weight: .medium)
            caption.stringValue = (otherSheet ? row.sheet + " › " : "") + row.picture
                + (row.item.at == nil ? " · whole picture" : "")
            caption.frame = NSRect(x: x, y: top, width: room, height: caption.height(at: room))
            words.stringValue = row.text
            words.maximumNumberOfLines = 0
            let full = words.height(at: room)
            let long = full > 68
            if long && !expanded { words.maximumNumberOfLines = 4 }
            words.frame = NSRect(x: x, y: caption.frame.maxY + 2, width: room,
                                 height: long && !expanded ? words.height(at: room) : full)
            var y = words.frame.maxY
            more.isHidden = !long
            if long {
                more.title = expanded ? "Less" : "More"
                more.frame = NSRect(x: x + 2, y: y + 5, width: min(52, room), height: 20)
                y = more.frame.maxY
            }
            if let shapes = row.drawn(isWhole: expanded) {
                drawn.isHidden = false
                drawn.stringValue = shapes
                drawn.frame = NSRect(x: x, y: y + 4, width: room, height: drawn.height(at: room))
                y = drawn.frame.maxY
            }
            if let answer = row.reply, !answer.isEmpty {
                inset.isHidden = false
                reply.stringValue = answer
                let replyWidth = max(1, room - 18)
                let height = reply.height(at: replyWidth)
                inset.frame = NSRect(x: x, y: y + 6, width: room, height: height + 12)
                reply.frame = NSRect(x: 9, y: 6, width: replyWidth, height: height)
                y = inset.frame.maxY
            }
            return max(badge.frame.maxY, y) + 10
        }
    }
}
