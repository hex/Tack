import AppKit
import TackCore
import TackViewer

/// All the sheets of a board at once, for the place of its canvas: a tile for each, in the board's order, with a picture of
/// the whole sheet, its name, how many images it has and the dot of one that changed, and a last tile that makes a sheet.
/// The one the window shows has an outline. The tiles are as large as the room lets them be, and scroll where not all of
/// them fit. The keyboard has one of them: the arrow keys go from tile to tile, Space and Return press it, and Tab goes on
/// to the last one. It is there only while it shows, and its pictures with it.
@MainActor
final class AllSheetsView: NSView {
    /// What is done in it, for its window to act on.
    enum Event {
        /// The tile of this sheet was pressed.
        case choose(SheetID)
        /// The last tile was pressed.
        case makeSheet
        /// Escape was pressed.
        case close
    }

    private let onEvent: (Event) -> Void
    private let scroll = NSScrollView()
    private let document = TileSpace()
    /// In order: the sheets', then the one that makes a sheet.
    private var tiles: [SheetTile] = []
    private lazy var newSheet = makeTile(.newSheet)
    /// The tile that has the keyboard, or had it last.
    private lazy var current = newSheet
    private var grid: SheetGrid?
    /// The size the tiles were last laid out for.
    private var laidOutSize = NSSize.zero
    private lazy var drawer = SheetPreviewDrawer(inView: { [weak self] in self?.inView ?? [] }) { [weak self] sheet, picture in
        self?.tile(of: sheet)?.picture = picture
    }

    /// Shows `tabs`, one for each of the sheets of `snapshot`, in this order. `onEvent` runs with each thing done in it.
    init(_ tabs: [SheetTab], of snapshot: BoardSnapshot, onEvent: @escaping (Event) -> Void) {
        self.onEvent = onEvent
        super.init(frame: .zero)
        scroll.frame = bounds
        scroll.autoresizingMask = [.width, .height]
        scroll.automaticallyAdjustsContentInsets = false
        scroll.backgroundColor = NSColor(cgColor: canvasColor)!
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        // The tiles are the group's own elements: a scroll area around them says nothing more.
        scroll.setAccessibilityElement(false)
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self, selector: #selector(scrolled(_:)), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        addSubview(scroll)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("All Sheets")
        show(tabs, of: snapshot)
        current = shownTile
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes the view of all its sheets itself")
    }

    /// Shows `tabs`, one for each of the sheets of `snapshot`, in this order. The keyboard stays with the tile of its sheet,
    /// and goes to the one of the sheet shown when that is gone.
    func show(_ tabs: [SheetTab], of snapshot: BoardSnapshot) {
        let wasInView = current.isInView
        let contents = Dictionary(uniqueKeysWithValues: snapshot.board.sheets.map { ($0.id, $0.contents) })
        tiles = tabs.map { tab in
            let content = SheetTile.Content.sheet(tab, contents: contents[tab.id]!)
            guard let tile = tile(of: tab.id) else { return makeTile(content) }
            tile.content = content
            return tile
        } + [newSheet]
        for tile in tiles where tile.superview == nil { document.addSubview(tile) }
        if !tiles.contains(current) {
            let hadKeyboard = window?.firstResponder === current
            current = shownTile
            if hadKeyboard { window?.makeFirstResponder(current) }
        }
        if document.subviews != tiles { document.subviews = tiles }
        setAccessibilityChildren(NSAccessibility.unignoredChildren(from: tiles))
        layOut()
        if wasInView, !current.isInView { current.reveal() }

        drawer.read(snapshot)
        for tab in tabs { tile(of: tab.id)?.picture = drawer.picture(of: tab.id) }
        drawer.draw()
    }

    private func tile(of sheet: SheetID) -> SheetTile? { tiles.first { $0.sheet?.id == sheet } }

    /// The tile of the sheet the window shows.
    private var shownTile: SheetTile { tiles.first { $0.sheet?.isShown == true } ?? newSheet }

    private func makeTile(_ content: SheetTile.Content) -> SheetTile {
        let tile = SheetTile(content, isStop: { [weak self] in self?.isStop($0) ?? false }) { [weak self] in
            self?.current = $0
        } onMove: { [weak self] in
            self?.moveKeyboard(from: $0, toward: $1)
        }
        tile.target = self
        tile.action = #selector(press(_:))
        return tile
    }

    @objc private func press(_ sender: SheetTile) {
        if NSApp.currentEvent?.type == .leftMouseUp { dropRestOfDoubleClick() }
        if let sheet = sender.sheet { onEvent(.choose(sheet.id)) } else { onEvent(.makeSheet) }
    }

    // MARK: - Tiles and pictures

    /// The sheets whose tiles are in view, the one shown first. None while the window is being resized: the pictures there
    /// are grow and shrink with their tiles, and are drawn at their new size after that.
    private var inView: [SheetID] {
        guard !inLiveResize else { return [] }
        let visible = scroll.documentVisibleRect
        return tiles.filter { visible.intersects($0.frame) }.compactMap(\.sheet)
            .sorted { $0.isShown && !$1.isShown }.map(\.id)
    }

    @objc private func scrolled(_ notification: Notification) {
        drawer.draw()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        drawer.draw()
    }

    override func layout() {
        super.layout()
        let isResized = bounds.size != laidOutSize
        layOut()
        if isResized { current.reveal() }
        drawer.draw()
    }

    private func layOut() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        laidOutSize = bounds.size
        let grid = SheetGrid(cells: tiles.count, in: bounds.size)
        self.grid = grid
        document.setFrameSize(NSSize(width: scroll.contentView.bounds.width, height: grid.height))
        for (index, tile) in tiles.enumerated() { tile.frame = grid.frame(of: index) }
        scroll.verticalScrollElasticity = grid.height > bounds.height ? .allowed : .none
        drawer.size = grid.picture
    }

    // MARK: - The keyboard

    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { false }

    /// Whether the Tab key stops at `tile`: the last one, and one of a sheet, which is the one of the sheet shown while the
    /// keyboard is at the last one.
    private func isStop(_ tile: SheetTile) -> Bool {
        tile === newSheet || tile === (current === newSheet ? shownTile : current)
    }

    /// The tile that had the keyboard last takes it.
    override func becomeFirstResponder() -> Bool {
        window?.makeFirstResponder(current) ?? false
    }

    private func moveKeyboard(from tile: SheetTile, toward direction: FlipDirection) {
        guard let grid, let index = tiles.firstIndex(of: tile), let next = grid.neighbour(of: index, toward: direction) else { return }
        window?.makeFirstResponder(tiles[next])
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\u{1b}" { onEvent(.close) } else { super.keyDown(with: event) }
    }
}

/// Has what follows of the click under way do nothing when that becomes a double-click: a tile is gone after the first
/// click, and the second is not for what lies there then.
@MainActor
private func dropRestOfDoubleClick() {
    var monitor: Any?
    monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { event in
        guard event.clickCount < 2 else { return nil }
        if let found = monitor { NSEvent.removeMonitor(found) }
        monitor = nil
        return event
    }
}

/// The space the tiles lie in, from the top down.
@MainActor
private final class TileSpace: NSView {
    override var isFlipped: Bool { true }
}

/// The tile of one sheet, or the one that makes a sheet. A name too long for it is cut, and its help then says the whole of
/// it. The name has the same room with the dot and without.
@MainActor
private final class SheetTile: HoverButton {
    enum Content: Equatable {
        /// With how many images the sheet has, in words.
        case sheet(SheetTab, contents: String)
        case newSheet
    }

    private static let cornerRadius = 14.0
    private static let pictureRadius = 8.0
    private static let ground = NSColor(srgbRed: 0.161, green: 0.161, blue: 0.173, alpha: 1)
    /// What is behind the panels in a picture.
    private static let pictureGround = NSColor(srgbRed: 0.106, green: 0.106, blue: 0.114, alpha: 1)
    private static let quietColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.66)
    private static let nameFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    private static let countFont = NSFont.systemFont(ofSize: 12, weight: .medium)
    /// Between the line below the picture and the tile's sides.
    private static let padding = 16.0
    /// Between the name, the number of images and the dot.
    private static let gap = 8.0
    private static let dotSide = 8.0

    var content: Content {
        didSet { if content != oldValue { describe() } }
    }
    /// The sheet it is the tile of; nil for the one that makes a sheet.
    var sheet: SheetTab? {
        if case .sheet(let tab, _) = content { tab } else { nil }
    }
    /// The picture of the sheet; an empty one shows until there is one.
    var picture: CGImage? {
        didSet { if picture !== oldValue { needsDisplay = true } }
    }
    /// Whether Tab stops at this tile.
    private let isStop: (SheetTile) -> Bool
    /// Hears that this tile got the keyboard.
    private let onFocus: (SheetTile) -> Void
    /// Moves the keyboard from this tile to the one beside it.
    private let onMove: (SheetTile, FlipDirection) -> Void

    init(
        _ content: Content, isStop: @escaping (SheetTile) -> Bool, onFocus: @escaping (SheetTile) -> Void,
        onMove: @escaping (SheetTile, FlipDirection) -> Void
    ) {
        self.content = content
        self.isStop = isStop
        self.onFocus = onFocus
        self.onMove = onMove
        super.init(frame: .zero)
        isBordered = false
        font = .systemFont(ofSize: 13, weight: .medium)
        contentTintColor = Self.quietColor
        describe()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the view of all sheets makes its tiles itself")
    }

    /// Assistive technology is shown a button's cell, not its view.
    private func describe() {
        switch content {
        case .sheet(let tab, let contents):
            title = "\(tab.name), \(contents)\(tab.hasChanges ? ", has changes" : "")"
            cell?.setAccessibilitySelected(tab.isShown)
        case .newSheet:
            title = "New Sheet"
            image = PanelArt.symbol("plus").withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
            imagePosition = .imageLeading
            imageHugsTitle = true
        }
        // Or else its symbol's name.
        cell?.setAccessibilityLabel(title)
        setHelp()
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        setHelp()
    }

    private func setHelp() {
        guard case .sheet(let tab, let contents) = content else { return }
        let isCut = Self.line(tab.name.rawValue, .name).size().width > nameRoom(besides: Self.line(contents, .count))
        toolTip = isCut ? tab.name.rawValue : nil
    }

    /// Whether the whole of it shows among the tiles scrolled, or as much as there is room for.
    var isInView: Bool {
        guard let visible = enclosingScrollView?.documentVisibleRect else { return false }
        return visible.intersection(frame).height > min(frame.height, visible.height) - 1
    }

    /// Scrolls it into view, with the space around it when there is room for that.
    func reveal() {
        guard let visible = enclosingScrollView?.documentVisibleRect else { return }
        scrollToVisible(bounds.insetBy(dx: 0, dy: -min(24, max(0, (visible.height - bounds.height) / 2))))
    }

    // MARK: - Drawing

    private enum Text {
        case name, count
    }

    private static func line(_ text: String, _ kind: Text) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        // The number at a name's end stays when a long name is cut.
        paragraph.lineBreakMode = .byTruncatingMiddle
        return NSAttributedString(string: text, attributes: [
            .font: kind == .name ? nameFont : countFont, .paragraphStyle: paragraph,
            .foregroundColor: kind == .name ? NSColor.white : quietColor,
        ])
    }

    /// How wide the name can be beside `count` and the dot.
    private func nameRoom(besides count: NSAttributedString) -> Double {
        bounds.width - 2 * Self.padding - 2 * Self.gap - Self.dotSide - count.size().width.rounded(.up)
    }

    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        switch content {
        case .sheet(let tab, let contents):
            Self.ground.setFill()
            outline.fill()
            drawPicture()
            if let number = tab.number { drawSheetNumber(number, on: pictureFrame, side: 44) }
            drawFooter(tab, contents: contents)
            let width = tab.isShown ? 2.0 : 1
            NSColor.white.withAlphaComponent(tab.isShown ? 1 : 0.12).setStroke()
            rim(width).stroke()
        case .newSheet:
            let rim = rim(1.5)
            rim.setLineDash([5, 4], count: 2, phase: 0)
            NSColor.white.withAlphaComponent(0.22).setStroke()
            rim.stroke()
            super.draw(dirtyRect)
        }
    }

    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: Self.cornerRadius) }

    private var pictureFrame: NSRect {
        NSRect(
            x: SheetGrid.inset, y: SheetGrid.inset, width: bounds.width - 2 * SheetGrid.inset,
            height: bounds.height - SheetGrid.inset - SheetGrid.footer)
    }

    private func drawPicture() {
        let frame = pictureFrame
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: frame, xRadius: Self.pictureRadius, yRadius: Self.pictureRadius).addClip()
        Self.pictureGround.setFill()
        frame.fill()
        if let picture {
            NSImage(cgImage: picture, size: frame.size)
                .draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Draws the name and the number of images on one baseline, and the dot of a sheet that changed at the end.
    private func drawFooter(_ tab: SheetTab, contents: String) {
        let (name, count) = (Self.line(tab.name.rawValue, .name), Self.line(contents, .count))
        let (nameSize, countSize) = (name.size(), count.size())
        let width = min(nameSize.width.rounded(.up), nameRoom(besides: count))
        let middle = bounds.maxY - SheetGrid.footer / 2
        let top = middle - nameSize.height / 2
        name.draw(with: NSRect(x: Self.padding, y: top, width: width, height: nameSize.height), options: .usesLineFragmentOrigin)
        count.draw(with: NSRect(
            x: Self.padding + width + Self.gap, y: top + Self.nameFont.ascender - Self.countFont.ascender,
            width: countSize.width.rounded(.up), height: countSize.height), options: .usesLineFragmentOrigin)
        guard tab.hasChanges else { return }
        NSColor.systemBlue.setFill()
        NSBezierPath(ovalIn: NSRect(
            x: bounds.maxX - Self.padding - Self.dotSide, y: middle - Self.dotSide / 2, width: Self.dotSide, height: Self.dotSide)).fill()
    }

    private var outline: NSBezierPath {
        NSBezierPath(roundedRect: bounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius)
    }

    /// A line of `width` along the edge, inside it.
    private func rim(_ width: Double) -> NSBezierPath {
        let rim = NSBezierPath(
            roundedRect: bounds.insetBy(dx: width / 2, dy: width / 2), xRadius: Self.cornerRadius - width / 2,
            yRadius: Self.cornerRadius - width / 2)
        rim.lineWidth = width
        return rim
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        outline.fill()
    }

    // MARK: - The keyboard

    /// It takes the keyboard whether keyboard navigation is on in System Settings or not, as the canvas does.
    override var acceptsFirstResponder: Bool { true }
    override var canBecomeKeyView: Bool { isStop(self) && super.canBecomeKeyView }

    override func becomeFirstResponder() -> Bool {
        let isTaken = super.becomeFirstResponder()
        if isTaken {
            onFocus(self)
            // One pressed with the mouse stays under the pointer.
            if NSApp.currentEvent?.type != .leftMouseDown { reveal() }
        }
        return isTaken
    }

    override func keyDown(with event: NSEvent) {
        guard event.isPlainKey else { return super.keyDown(with: event) }
        switch (event.specialKey, event.charactersIgnoringModifiers) {
        case (.leftArrow, _): onMove(self, .left)
        case (.rightArrow, _): onMove(self, .right)
        case (.upArrow, _): onMove(self, .up)
        case (.downArrow, _): onMove(self, .down)
        case (.carriageReturn, _), (.enter, _), (_, " "): performClick(nil)
        default: super.keyDown(with: event)
        }
    }
}
