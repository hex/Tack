import AppKit
import TackViewer

/// The controls that float over a board: to the panel before and after, which panel the view is at, zoom, Zoom to
/// Fit and share. They say what the last frame drew. They come when the pointer moves over the window or a key or a
/// command moves the view, and go once neither has for a while. An empty board has none.
@MainActor
final class BoardControls: NSView {
    /// The room between them and the window's bottom edge, and at least its sides, in points.
    private static let bottomGap = 22.0
    private static let sideGap = 8.0
    /// With less room than this the panel's name is left out, and its place with it.
    private static let narrowestPlace = 96.0
    /// A name that makes the place wider than this is cut.
    private static let widestPlace = 200.0

    private let canvas: CanvasView
    private let onShare: () -> Void
    private let previousButton: NSButton
    private let nextButton: NSButton
    private let zoomOutButton: NSButton
    private let zoomInButton: NSButton
    private let shareButton: NSButton
    private let placeText = NSTextField(labelWithString: "")
    private let percentText = NSTextField(labelWithString: "")
    /// As wide as the widest place shown so far, so that Next stays under the pointer from panel to panel.
    private let placeWidth: NSLayoutConstraint
    /// How wide the controls are without the place.
    private let widthWithoutPlace: Double

    /// The panel they name; nil on an empty board.
    private var place: PanelPlace?
    private var isShown = false
    private var rest = ControlsRest(usedAt: MediaTime(seconds: 0))
    /// Runs while they are shown.
    private var timer: Timer?
    private var voiceOver: NSKeyValueObservation?

    /// Puts them over `canvas` in `content`, where both lie. `onShare` runs when the share button is pressed.
    init(over canvas: CanvasView, in content: NSView, onShare: @escaping () -> Void) {
        self.canvas = canvas
        self.onShare = onShare
        previousButton = controlButton("chevron.left", size: 13, "Previous Panel", canvas, #selector(CanvasView.previousPanel(_:)))
        nextButton = controlButton("chevron.right", size: 13, "Next Panel", canvas, #selector(CanvasView.nextPanel(_:)))
        zoomOutButton = controlButton("minus", size: 13, "Zoom Out", canvas, #selector(CanvasView.zoomOut(_:)))
        zoomInButton = controlButton("plus", size: 13, "Zoom In", canvas, #selector(CanvasView.zoomIn(_:)))
        shareButton = controlButton("square.and.arrow.up", size: 14, "Share…", nil, #selector(share(_:)))
        placeWidth = placeText.widthAnchor.constraint(equalToConstant: 0)
        let row = NSStackView(views: [
            previousButton, placeText, nextButton, divider(), zoomOutButton, percentText, zoomInButton, divider(),
            controlButton("arrow.up.left.and.arrow.down.right", size: 13, "Zoom to Fit", canvas, #selector(CanvasView.zoomToFit(_:))),
            shareButton,
        ])
        row.spacing = 0
        percentText.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
        percentText.alignment = .center
        percentText.widthAnchor.constraint(equalToConstant: 46).isActive = true
        // Below the priority a window holds its own size with, so that the name gives way as the window narrows.
        placeWidth.priority = .init(490)
        placeWidth.isActive = true
        placeText.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        placeText.usesSingleLineMode = true
        placeText.isHidden = true
        let insets = NSEdgeInsets(top: 6, left: 6, bottom: 6, right: 6)
        widthWithoutPlace = row.fittingSize.width + insets.left + insets.right
        super.init(frame: .zero)

        shareButton.target = self
        let glass = glassSurface(holding: row, insets: insets, cornerRadius: 22)
        addSubview(glass)
        translatesAutoresizingMaskIntoConstraints = false
        alphaValue = 0
        isHidden = true
        content.addSubview(self)
        // What they do not take goes to the canvas: a scroll or a pinch over them moves the board, and the arrow
        // keys and the View commands act while the focus is inside them.
        nextResponder = canvas
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            centerXAnchor.constraint(equalTo: content.centerXAnchor),
            bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -Self.bottomGap),
            leadingAnchor.constraint(greaterThanOrEqualTo: content.leadingAnchor, constant: Self.sideGap),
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

    /// Whether the board has a panel.
    var hasPanels: Bool { place != nil }

    /// Where the share button is in the view the controls lie in; nil while they are hidden.
    var shareAnchor: NSRect? {
        isShown ? shareButton.convert(shareButton.bounds, to: superview) : nil
    }

    /// Turns the share button on or off: off while a share would not start.
    func allowShare(_ allowed: Bool) {
        shareButton.isEnabled = allowed
    }

    @objc private func share(_ sender: Any?) {
        onShare()
    }

    // MARK: - What they say

    /// Says what the frame that drew `camera` shows.
    private func show(_ camera: Camera, commanded: Bool) {
        let before = place
        place = canvas.place(at: camera)
        guard let place else { return leave() }
        if place != before { say(place) }
        let percent = "\(Int((camera.scale * 100).rounded()))%"
        if percentText.stringValue != percent { percentText.stringValue = percent }
        if zoomOutButton.isEnabled != canvas.zoomsOut { zoomOutButton.isEnabled = canvas.zoomsOut }
        if zoomInButton.isEnabled != canvas.zoomsIn { zoomInButton.isEnabled = canvas.zoomsIn }
        let isNarrow = canvas.bounds.width - 2 * Self.sideGap - widthWithoutPlace < Self.narrowestPlace
        if placeText.isHidden != isNarrow { placeText.isHidden = isNarrow }
        if commanded || before == nil { use() }
    }

    private func say(_ place: PanelPlace) {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        // The number stays when a long name is cut.
        paragraph.lineBreakMode = .byTruncatingMiddle
        let text = NSMutableAttributedString(string: place.name, attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: NSColor.labelColor,
        ])
        text.append(NSAttributedString(string: "  \(place.count)", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
        ]))
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        placeText.attributedStringValue = text
        let padding = 14.0
        placeWidth.constant = min(max(placeWidth.constant, text.size().width.rounded(.up) + padding), Self.widestPlace)
        previousButton.isEnabled = place.hasPrevious
        nextButton.isEnabled = place.hasNext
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

    /// Shows them, until nothing has used the view for a while.
    private func use() {
        guard hasPanels else { return }
        rest.use(at: MediaTime(seconds: CACurrentMediaTime()))
        setShown(true)
        if timer == nil { look(after: ControlsRest.delay) }
    }

    /// Hides them at once: the board is empty.
    private func leave() {
        timer?.invalidate()
        timer = nil
        isShown = false
        alphaValue = 0
        isHidden = true
    }

    private func look(after seconds: Double) {
        timer = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.hideAtRest() }
        }
    }

    private func hideAtRest() {
        timer = nil
        // Asked for now: they can grow or shrink under a pointer that does not move.
        let hovered = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        let focused = (window?.firstResponder as? NSView)?.isDescendant(of: self) ?? false
        let wait = rest.wait(
            at: MediaTime(seconds: CACurrentMediaTime()), hovered: hovered, focused: focused,
            voiceOver: NSWorkspace.shared.isVoiceOverEnabled)
        if let wait { look(after: wait) } else { setShown(false) }
    }

    /// Fades them in or out. Once faded out they are hidden, and so out of the Tab loop and of the pointer's way.
    private func setShown(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown { isHidden = false }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.15 : shown ? 0.2 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: shown ? .easeOut : .easeIn)
            animator().alphaValue = shown ? 1 : 0
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, !self.isShown else { return }
                self.isHidden = true
            }
        }
    }
}

/// A round button that shows `symbol` at `size` points and says `title` to a pointer at rest and to VoiceOver.
@MainActor
private func controlButton(_ symbol: String, size: CGFloat, _ title: String, _ target: AnyObject?, _ action: Selector) -> NSButton {
    let button = NSButton(image: PanelArt.symbol(symbol), target: target, action: action)
    button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .medium)
    button.bezelStyle = .toolbar
    button.borderShape = .circle
    button.showsBorderOnlyWhileMouseInside = true
    button.toolTip = title
    button.setAccessibilityLabel(title)
    button.widthAnchor.constraint(equalToConstant: 32).isActive = true
    button.heightAnchor.constraint(equalToConstant: 32).isActive = true
    return button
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
