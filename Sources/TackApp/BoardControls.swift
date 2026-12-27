import AppKit
import TackViewer

/// The controls that float over a board: what the mouse draws and on what, to the panel before and after, which panel the view is at,
/// zoom, Zoom to Fit, share and the comments. They say what the last frame drew. They come when the pointer moves over the window or a key or a
/// command moves the view, and go once neither has for a while. An empty board has none, and a covered canvas shows none. On a
/// board whose marks are all that is left they name no panel and step to none. While something is drawn, what that is stays in glass
/// of its own as the rest goes.
/// This view stays, and what comes and goes is the bar in it. Where the board's sheets are at the window's bottom edge too,
/// the button of the one shown lies in that bar, or above it in a narrow window, and stays in its place as the bar goes. This
/// view then reaches from side to side and up to the title row, where the row of sheets ends in a low window.
@MainActor
final class BoardControls: FloatingView {
    /// The room between them and the window's bottom edge, and at least its sides, in points.
    private static let bottomGap = 22.0
    private static let sideGap = 8.0
    private static let height = 44.0
    private static let radius = height / 2
    private static let insets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
    /// The room over them that what floats above keeps free.
    private static let clearGap = 12.0
    /// A name that makes the place wider than this is cut.
    private static let widestPlace = 200.0

    private let canvas: CanvasView
    private let onShare: () -> Void
    /// The controls and the glass they are on.
    private let bar: NSView
    private let previousButton: NSButton
    private let nextButton: NSButton
    private let zoomOutButton: NSButton
    private let zoomInButton: NSButton
    /// Both of them where the bar has no room for two buttons.
    private let zoomMenu: NSPopUpButton
    private let shareButton: NSButton
    private let commentsButton: CommentsButton
    /// What the mouse draws, and on what. It lies over its room in the bar, and stays there without the bar while something is drawn.
    private let tools: ToolControls
    private let toolsRoom = NSView()
    private let toolsRoomWidth: NSLayoutConstraint
    /// Holds them over the bar, and comes before it for Tab.
    private let toolsLayer = FloatingView()
    private let toolsFade: GlassFade
    /// The glass under them while the bar is away.
    private let toolsGlass: GlassFade
    private let placeText = NSTextField(labelWithString: "")
    private let percentText = NSTextField(labelWithString: "")
    private let placeWidth: NSLayoutConstraint
    /// The room of the widest place shown so far. The controls keep it, so that Next stays under the pointer from panel to
    /// panel; in one bar with the button of the sheet shown the place has the room that leaves.
    private var widestShown = 0.0
    /// How wide the controls are without the place.
    private let widthWithoutPlace: Double
    /// The room for the button of the sheet shown at the start of the bar, and the line after it, while that is in the bar.
    private let buttonRoom = NSView()
    private let buttonDivider = divider()
    private let buttonRoomWidth: NSLayoutConstraint
    /// The board's sheets at the window's bottom edge; nil while they are elsewhere.
    private var sheets: BottomSheets?
    /// Whether their button is above the bar.
    private var isStacked = false
    /// This view is as large as the bar, or as the window below its title row.
    private var asBar: [NSLayoutConstraint] = []
    private var asWindow: [NSLayoutConstraint] = []

    /// What the mouse does on the board, and on what it draws.
    private var tool = DrawingMode.Choice.select
    private var target = MarkTarget.picture
    /// The panel they name; nil on a board without any.
    private var place: PanelPlace?
    /// Whether the board has anything to look at, as the last frame drew it.
    private var hasSheet = false
    private let fade: GlassFade
    private var rest = ControlsRest(usedAt: MediaTime(seconds: 0))
    /// Runs while they are shown.
    private var timer: Timer?
    private var voiceOver: NSKeyValueObservation?

    /// Puts them over `canvas` in `content`, where both lie. `onDraw` runs with what is chosen to draw or to draw on, and `onShare` and
    /// `onComments` when the button of each is pressed.
    init(
        over canvas: CanvasView, in content: NSView, onDraw: @escaping (DrawingChoice) -> Void, onShare: @escaping () -> Void,
        onComments: @escaping () -> Void
    ) {
        self.canvas = canvas
        self.onShare = onShare
        previousButton = controlButton("chevron.left", size: 13, "Previous Panel", canvas, #selector(CanvasView.previousPanel(_:)))
        nextButton = controlButton("chevron.right", size: 13, "Next Panel", canvas, #selector(CanvasView.nextPanel(_:)))
        zoomOutButton = controlButton("minus", size: 13, "Zoom Out", canvas, #selector(CanvasView.zoomOut(_:)))
        zoomInButton = controlButton("plus", size: 13, "Zoom In", canvas, #selector(CanvasView.zoomIn(_:)))
        zoomMenu = makeZoomMenu(for: canvas)
        shareButton = controlButton("square.and.arrow.up", size: 14, "Share…", nil, #selector(share(_:)))
        commentsButton = CommentsButton(press: onComments)
        placeWidth = placeText.widthAnchor.constraint(equalToConstant: 0)
        buttonRoomWidth = buttonRoom.widthAnchor.constraint(equalToConstant: 0)
        buttonRoomWidth.isActive = true
        tools = ToolControls(onChoose: onDraw)
        toolsRoomWidth = toolsRoom.widthAnchor.constraint(equalToConstant: 0)
        toolsRoomWidth.isActive = true
        for view in [buttonRoom, buttonDivider, zoomMenu] { view.isHidden = true }
        let commentsDivider = divider()
        let row = NSStackView(views: [
            buttonRoom, buttonDivider, toolsRoom, previousButton, placeText, nextButton, divider(), zoomOutButton, percentText, zoomInButton,
            zoomMenu, divider(),
            controlButton("arrow.up.left.and.arrow.down.right", size: 13, "Zoom to Fit", canvas, #selector(CanvasView.zoomToFit(_:))),
            shareButton, commentsDivider, commentsButton,
        ])
        row.spacing = 0
        row.setCustomSpacing(Self.insets.left, after: buttonDivider)
        // The symbols of the others have this room in their buttons; this one shows its whole shape while the card is open.
        row.setCustomSpacing(8, after: commentsDivider)
        percentText.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        percentText.alignment = .center
        percentText.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Below the priority a window holds its own size with, so that the name gives way as the window narrows.
        placeWidth.priority = .init(490)
        placeWidth.isActive = true
        placeText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        placeText.usesSingleLineMode = true
        placeText.isHidden = true
        widthWithoutPlace = row.fittingSize.width + Self.insets.left + Self.insets.right
        bar = glassSurface(holding: row, insets: Self.insets, cornerRadius: Self.radius)
        fade = GlassFade(bar)
        toolsFade = GlassFade(tools)
        let ground = glassSurface(holding: NSView(), insets: NSEdgeInsetsZero, cornerRadius: Self.radius)
        toolsGlass = GlassFade(ground)
        super.init(frame: .zero)

        shareButton.target = self
        addSubview(bar)
        toolsLayer.translatesAutoresizingMaskIntoConstraints = false
        for view in [ground, tools] { toolsLayer.addSubview(view) }
        addSubview(toolsLayer)
        toolsLayer.nextResponder = canvas
        translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(self)
        // What they do not take goes to the canvas: a scroll or a pinch over them moves the board, and the arrow
        // keys and the View commands act while the focus is inside them.
        nextResponder = canvas
        asBar = [
            bar.leadingAnchor.constraint(equalTo: leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: trailingAnchor),
            bar.topAnchor.constraint(equalTo: topAnchor),
            bar.bottomAnchor.constraint(equalTo: bottomAnchor),
            // Tab comes first to what begins higher.
            toolsLayer.topAnchor.constraint(equalTo: topAnchor, constant: -1),
        ]
        asWindow = [
            leadingAnchor.constraint(equalTo: content.leadingAnchor),
            trailingAnchor.constraint(equalTo: content.trailingAnchor),
            topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            bottomAnchor.constraint(equalTo: content.bottomAnchor),
            toolsLayer.topAnchor.constraint(equalTo: topAnchor),
        ]
        // Above the priority of the name's width, which gives way to it, and below the one a window holds its own size with:
        // the bar gets shorter only once the window is narrower, and would keep it from that.
        let side = bar.leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: Self.sideGap)
        side.priority = .windowSizeStayPut - 1
        NSLayoutConstraint.activate(asBar + [
            toolsLayer.leadingAnchor.constraint(equalTo: leadingAnchor),
            toolsLayer.trailingAnchor.constraint(equalTo: trailingAnchor),
            toolsLayer.bottomAnchor.constraint(equalTo: bottomAnchor),
            tools.leadingAnchor.constraint(equalTo: toolsRoom.leadingAnchor),
            tools.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            ground.leadingAnchor.constraint(equalTo: tools.leadingAnchor, constant: -Self.insets.left),
            ground.trailingAnchor.constraint(equalTo: tools.trailingAnchor, constant: Self.insets.right),
            ground.topAnchor.constraint(equalTo: bar.topAnchor),
            ground.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
            bar.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            bar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Self.bottomGap),
            side,
        ])
        canvas.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        canvas.onPresent = { [weak self] in self?.show($0, commanded: $1) }
        voiceOver = NSWorkspace.shared.observe(\.isVoiceOverEnabled) { [weak self] _, _ in
            Task { @MainActor in self?.use() }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes its controls itself")
    }

    // MARK: - The sheets at the window's bottom edge

    /// Has the sheets of `tabs` at the window's bottom edge, or has the controls alone there. `fit` puts them in their places.
    func hold(_ tabs: SheetTabs?) {
        sheets?.remove()
        // Tab goes from the sheets to the tools.
        sheets = tabs.map { BottomSheets(holding: $0, over: canvas, in: self, under: toolsLayer, beside: bar) }
        NSLayoutConstraint.deactivate(tabs == nil ? asWindow : asBar)
        NSLayoutConstraint.activate(tabs == nil ? asBar : asWindow)
        // A row higher than the window has room for ends at the title row.
        clipsToBounds = tabs != nil
    }

    /// Shares `width`, the window's, among the button of the sheet shown and the controls. That depends on nothing they show,
    /// so all of them stay where they are from one panel to another and as the controls come and go.
    func fit(to width: Double) {
        let fit = ControlsFit(width: width, controls: widthWithoutPlace, tools: true, bottom: sheets != nil, widestShown: widestShown)
        isStacked = fit.isStacked
        if let buttonWidth = fit.buttonWidth {
            sheets?.fit(buttonWidth, isStacked: fit.isStacked)
            buttonRoomWidth.constant = buttonWidth - Self.insets.left
        }
        for view in [buttonRoom, buttonDivider] { view.isHidden = fit.buttonWidth == nil || fit.isStacked }
        toolsRoomWidth.constant = tools.fit(withNames: fit.tools == .words)
        percentText.isHidden = fit.zoom != .percentage
        for button in [zoomOutButton, zoomInButton] { button.isHidden = fit.zoom == .menu }
        zoomMenu.isHidden = fit.zoom != .menu
        placeText.isHidden = fit.placeWidth == nil
        placeWidth.constant = fit.placeWidth ?? 0
    }

    /// Shows what the mouse draws now, on what, and whether the person can choose another. A tool stays in sight.
    func show(_ tool: DrawingMode.Choice, on target: MarkTarget, choosing: Bool) {
        let isAnother = tool != self.tool || target != self.target
        (self.tool, self.target) = (tool, target)
        tools.show(tool, on: target)
        tools.isEnabled = choosing
        if isAnother { use() }
    }

    /// Has the sheets there or away: their button, and the row while it is open.
    func showSheets(_ shown: Bool) {
        sheets?.show(shown)
    }

    /// How far above the window's bottom edge the controls and the button reach, whether they show or not.
    private var reach: Double { Self.bottomGap + Self.height + (isStacked ? BottomSheets.buttonRoom : 0) }
    /// How far above the window's bottom edge what floats over them stays clear of them.
    var clearance: Double { reach + Self.clearGap }
    /// How far above that edge it stays clear of the open row; nil while there is none.
    var clearanceOfRow: Double? { sheets?.tabs.isOpen == true ? reach + BottomSheets.rowRoom + Self.clearGap : nil }

    // MARK: - The board

    /// Where the share button is in the view the controls lie in; nil while they are hidden.
    var shareAnchor: NSRect? {
        fade.isShown ? shareButton.convert(shareButton.bounds, to: superview) : nil
    }

    /// Turns the share button on or off: off while a share would not start.
    func allowShare(_ allowed: Bool) {
        shareButton.isEnabled = allowed
    }

    /// The count is that of all the Open comments on the board, whichever sheet shows.
    /// `opening` while the button opens or closes them.
    func showComments(open count: Int, cardShown: Bool, opening: Bool) {
        commentsButton.show(count, cardShown: cardShown)
        commentsButton.isEnabled = opening
    }

    @objc private func share(_ sender: Any?) {
        onShare()
    }

    // MARK: - What they say

    /// Says what the frame that drew `camera` shows.
    private func show(_ camera: Camera, commanded: Bool) {
        let (before, hadSheet) = (place, hasSheet)
        place = canvas.place(at: camera)
        hasSheet = canvas.hasSheet
        guard hasSheet else { return leave() }
        if place != before || !hadSheet { say(place) }
        let percent = "\(Int((camera.scale * 100).rounded()))%"
        if percentText.stringValue != percent {
            percentText.stringValue = percent
            // The bar can have no room for it.
            for button in [zoomOutButton, zoomInButton, zoomMenu] { button.cell?.setAccessibilityValue(percent) }
        }
        if zoomOutButton.isEnabled != canvas.zoomsOut { zoomOutButton.isEnabled = canvas.zoomsOut }
        if zoomInButton.isEnabled != canvas.zoomsIn { zoomInButton.isEnabled = canvas.zoomsIn }
        if commanded || !hadSheet { use() }
    }

    private func say(_ place: PanelPlace?) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        // The number stays when a long name is cut.
        paragraph.lineBreakMode = .byTruncatingMiddle
        let text = NSMutableAttributedString(string: place?.name ?? "", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor,
        ])
        text.append(NSAttributedString(string: place.map { "  \($0.count)" } ?? "No images", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        placeText.attributedStringValue = text
        let padding = 14.0
        widestShown = min(max(widestShown, text.size().width.rounded(.up) + padding), Self.widestPlace)
        previousButton.isEnabled = place?.hasPrevious ?? false
        nextButton.isEnabled = place?.hasNext ?? false
    }

    // MARK: - Coming and going

    override func mouseEntered(with event: NSEvent) {
        use()
    }

    override func mouseMoved(with event: NSEvent) {
        use()
    }

    override func mouseExited(with event: NSEvent) {
        use()
    }

    /// Hides them at once when something covers the canvas, and shows them again when nothing does any more.
    func followCover() {
        if canvas.cover == nil { use() } else { leave() }
    }

    /// Shows them, until nothing has used the view for a while.
    private func use() {
        guard hasSheet, canvas.cover == nil else { return }
        rest.use(at: MediaTime(seconds: CACurrentMediaTime()))
        fade.show(true)
        toolsFade.show(true)
        toolsGlass.show(false)
        if timer == nil { look(after: ControlsRest.delay) }
    }

    /// Hides them at once: the board is empty, or the canvas covered.
    private func leave() {
        timer?.invalidate()
        timer = nil
        for fade in [fade, toolsFade, toolsGlass] { fade.jump(to: false) }
    }

    private func look(after seconds: Double) {
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideAtRest() }
        }
    }

    private func hideAtRest() {
        timer = nil
        // Asked for now: they can grow or shrink under a pointer that does not move.
        let hovered = window.map { bar.bounds.contains(bar.convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        let focused = (window?.firstResponder as? NSView).map { $0.isDescendant(of: bar) || $0.isDescendant(of: tools) } ?? false
        let wait = rest.wait(
            at: MediaTime(seconds: CACurrentMediaTime()), hovered: hovered, focused: focused,
            voiceOver: NSWorkspace.shared.isVoiceOverEnabled)
        if let wait { return look(after: wait) }
        fade.show(false)
        toolsFade.show(tool != .select)
        toolsGlass.show(tool != .select)
    }
}

/// The two zoom commands behind one symbol.
@MainActor
private func makeZoomMenu(for canvas: CanvasView) -> NSPopUpButton {
    let button = HoverPopUpButton(frame: .zero, pullsDown: true)
    // The first item of a menu that pulls down is what the button shows.
    button.addItem(withTitle: "Zoom")
    button.item(at: 0)?.image = PanelArt.symbol("plus.magnifyingglass").withSymbolConfiguration(.init(pointSize: 13, weight: .medium))
    for (title, action) in [("Zoom In", #selector(CanvasView.zoomIn(_:))), ("Zoom Out", #selector(CanvasView.zoomOut(_:)))] {
        button.menu?.addItem(withTitle: title, action: action, keyEquivalent: "").target = canvas
    }
    button.isBordered = false
    button.imagePosition = .imageOnly
    (button.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
    button.toolTip = "Zoom"
    button.cell?.setAccessibilityLabel("Zoom")
    button.widthAnchor.constraint(equalToConstant: 32).isActive = true
    button.heightAnchor.constraint(equalToConstant: 32).isActive = true
    return button
}

/// A round button that shows `symbol` at `size` points and says `title` to a pointer at rest and to VoiceOver.
@MainActor
private func controlButton(_ symbol: String, size: CGFloat, _ title: String, _ target: AnyObject?, _ action: Selector) -> NSButton {
    let button = HoverButton(image: PanelArt.symbol(symbol), target: target, action: action)
    button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
    button.bezelStyle = .toolbar
    button.borderShape = .circle
    button.isBordered = false
    button.toolTip = title
    // Assistive technology is shown a button's cell, not its view.
    button.cell?.setAccessibilityLabel(title)
    button.widthAnchor.constraint(equalToConstant: 32).isActive = true
    button.heightAnchor.constraint(equalToConstant: 32).isActive = true
    return button
}

/// The bubble has room for all three digits even at zero, so the other controls stay put.
@MainActor
private final class CommentsButton: ActionButton {
    init(press: @escaping () -> Void) {
        super.init(title: "", onPress: press)
        image = PanelArt.symbol("bubble.left")
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold)
        // They stand together in the middle.
        imageHugsTitle = true
        bezelStyle = .toolbar
        isBordered = false
        toolTip = "Comments"
        wantsLayer = true
        layer?.cornerRadius = 16
        widthAnchor.constraint(equalToConstant: 52).isActive = true
        heightAnchor.constraint(equalToConstant: 32).isActive = true
        show(0, cardShown: false)
    }

    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: 16) }

    /// None, so that the capsule is as high as the row whether a count shows or not. AppKit's own change with the title.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }

    func show(_ count: Int, cardShown: Bool) {
        title = count == 0 ? "" : String(count)
        imagePosition = count == 0 ? .imageOnly : .imageLeading
        layer?.backgroundColor = cardShown ? NSColor.white.withAlphaComponent(0.15).cgColor : nil
        cell?.setAccessibilityLabel("Comments")
        cell?.setAccessibilityValue(String(count))
        cell?.setAccessibilitySelected(cardShown)
    }
}

/// A thin upright line with room at both sides.
@MainActor
private func divider() -> NSView {
    let line = NSBox()
    line.boxType = .separator
    let view = NSView()
    line.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(line)
    NSLayoutConstraint.activate([
        view.widthAnchor.constraint(equalToConstant: 11),
        view.heightAnchor.constraint(equalToConstant: 20),
        line.widthAnchor.constraint(equalToConstant: 1),
        line.centerXAnchor.constraint(equalTo: view.centerXAnchor),
        line.topAnchor.constraint(equalTo: view.topAnchor),
        line.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    return view
}
