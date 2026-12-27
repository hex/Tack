import AppKit
import TackViewer

/// What a board with no images shows over its canvas: the tiles of the app's icon, a headline, a line below it, and
/// what to do about it. In a small window the tiles get smaller, and then go. A drag over the board puts its own words
/// in place of these, which keep their room, so nothing else moves.
@MainActor
final class EmptyBoardView: NSView {
    /// The side of the icon and the gap below it, in a window with room for them.
    private let side: CGFloat
    private let gap: CGFloat
    /// The least room between the window's title bar and what the view shows.
    private let topGap: CGFloat
    private let mosaic = MosaicView()
    /// The least room between what the view shows and the window's bottom edge where nothing else is there.
    static let edgeGap: CGFloat = 16
    /// The least room between what the view shows and the window's bottom edge.
    var bottomGap = edgeGap {
        didSet { bottomEdge.constant = -bottomGap }
    }
    private lazy var bottomEdge = whole.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -bottomGap)
    /// The icon and the words, centred together.
    private let whole = NSLayoutGuide()
    /// The icon and the gap below it, as high as the window lets them be.
    private let room = NSLayoutGuide()
    private let words = NSStackView()
    private let headline: NSTextField
    private let dragHeadline = emptyBoardHeadline("")
    private let dragLine = emptyBoardLine("")

    init(side: CGFloat, gap: CGFloat, topGap: CGFloat, headline: String, line: String?, actions: [NSView]) {
        self.side = side
        self.gap = gap
        self.topGap = topGap
        self.headline = emptyBoardHeadline(headline)
        super.init(frame: .zero)
        autoresizingMask = [.width, .height]
        mosaic.autoresizingMask = [.width, .height]
        addSubview(mosaic)
        for view in [self.headline] + (line.map { [emptyBoardLine($0)] } ?? []) + actions {
            words.addArrangedSubview(view)
        }
        // The lines are close, and what to do stands apart from them.
        words.spacing = 14
        words.setCustomSpacing(6, after: words.arrangedSubviews[0])
        if line != nil { words.setCustomSpacing(20, after: words.arrangedSubviews[1]) }
        let dragWords = NSStackView(views: [dragHeadline, dragLine])
        dragWords.spacing = 6
        addLayoutGuide(room)
        addLayoutGuide(whole)
        for stack in [words, dragWords] {
            stack.orientation = .vertical
            stack.translatesAutoresizingMaskIntoConstraints = false
            addSubview(stack)
            let edge = stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 24)
            edge.priority = .dragThatCannotResizeWindow
            NSLayoutConstraint.activate([
                edge, stack.topAnchor.constraint(equalTo: room.bottomAnchor), stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            ])
        }
        let height = room.heightAnchor.constraint(equalToConstant: side + gap)
        height.priority = .defaultLow
        let centre = whole.centerYAnchor.constraint(equalTo: centerYAnchor)
        centre.priority = .dragThatCannotResizeWindow - 1
        let edges = [
            whole.topAnchor.constraint(greaterThanOrEqualTo: safeAreaLayoutGuide.topAnchor, constant: topGap),
            bottomEdge,
        ]
        for edge in edges { edge.priority = .dragThatCannotResizeWindow }
        NSLayoutConstraint.activate(edges + [
            height, centre,
            room.leadingAnchor.constraint(equalTo: leadingAnchor),
            room.trailingAnchor.constraint(equalTo: trailingAnchor),
            room.topAnchor.constraint(equalTo: whole.topAnchor),
            words.bottomAnchor.constraint(equalTo: whole.bottomAnchor),
        ])
        show(nil, images: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a window makes its empty board itself")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let icon = room.frame.height * side / (side + gap)
        let bottom = room.frame.minY + icon
        let top = safeAreaInsets.top + topGap
        mosaic.place(
            icon: CGRect(x: bounds.midX - icon / 2, y: room.frame.minY, width: icon, height: icon),
            slotsIn: CGRect(x: 24, y: top, width: bounds.width - 48, height: bottom - top))
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil, !isHiddenOrHasHiddenAncestor { mosaic.enter() } else { mosaic.settle() }
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        mosaic.enter()
    }

    override func viewDidHide() {
        super.viewDidHide()
        mosaic.settle()
    }

    /// Says `text` as the board's headline from now on.
    func say(_ text: String) {
        headline.stringValue = text
    }

    /// Shows what a drop of the drag over the board would do, with a slot for each of the `images` it would add, or
    /// the board's own words once there is no drag.
    func show(_ hint: DropHint?, images: Int) {
        words.isHidden = hint != nil
        dragHeadline.isHidden = hint == nil
        dragLine.isHidden = images == 0
        dragHeadline.stringValue = hint?.text ?? ""
        dragLine.stringValue = images == 1 ? "1 image" : "\(images) images, in this order"
        mosaic.show(images: images)
    }
}

@MainActor
private func emptyBoardHeadline(_ text: String) -> NSTextField {
    let headline = WrappingLabel(text)
    headline.font = .systemFont(ofSize: 24, weight: .semibold)
    headline.alignment = .center
    return headline
}

@MainActor
private func emptyBoardLine(_ text: String) -> NSTextField {
    let line = WrappingLabel(text)
    line.textColor = .secondaryLabelColor
    line.alignment = .center
    return line
}

/// `text`, a command, as a line to type in Terminal, beside `copy`, the button that copies it.
@MainActor
func commandLine(_ text: WrappingLabel, copy: NSButton) -> NSView {
    let prompt = NSTextField(labelWithString: "$")
    prompt.textColor = .tertiaryLabelColor
    // A long path is shown whole, as it is copied.
    text.lineBreakMode = .byCharWrapping
    for field in [prompt, text] { field.font = .monospacedSystemFont(ofSize: 12, weight: .regular) }
    copy.isBordered = true
    let line = NSStackView(views: [prompt, text, copy])
    line.spacing = 10
    line.edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 6)
    line.heightAnchor.constraint(greaterThanOrEqualToConstant: 40).isActive = true
    text.topAnchor.constraint(greaterThanOrEqualTo: line.topAnchor, constant: 10).isActive = true
    line.wantsLayer = true
    line.layer?.backgroundColor = .black.copy(alpha: 0.28)
    line.layer?.borderColor = .white.copy(alpha: 0.14)
    line.layer?.borderWidth = 0.5
    line.layer?.cornerRadius = 12
    return line
}
