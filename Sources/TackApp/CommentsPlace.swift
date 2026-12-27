import AppKit
import TackViewer

/// A card at the right of a board's window, which is as high as what is in it, and scrolls that where there is more.
@MainActor
protocol PlacedCard: CommentSurface {
    /// Places the contents and gives the height for the window to use at this width.
    func fit(width: CGFloat, maximumHeight: CGFloat) -> CGFloat
}

/// Holds what floats over the board of its comments or its marks: the card at the right of the window, below the title row and over
/// the controls at the bottom edge, and the comment being typed beside its picture. While the person draws on that, what says so is in the
/// middle at the top, and the numbers of a shape are beside the picture.
@MainActor
final class CommentsPlace: FloatingView {
    /// How wide the card is, and what is typed, but in a window with less room.
    private static let cardWidth = 280.0
    private static let editorWidth = 290.0
    /// Between what is typed and its picture, or its pin.
    private static let editorGap = 12.0
    /// A window with less room than this has the smaller gaps.
    private static let roomy = 360.0
    /// The card is at least as high as this in a window too low for that and what is at its bottom edge, and lies over it.
    private static let lowest = 200.0
    /// With less room than this beside the sheets the card leaves what is typed none.
    static let roomForBoth = cardWidth + editorWidth + 3 * 16

    private let canvas: CanvasView
    private let clearArea: () -> ViewRect
    var card: (any PlacedCard)? {
        didSet { if card !== oldValue { hold(card, below: editor) } }
    }
    /// What is typed. One that goes stays until it is taken away.
    var editor: CommentEditor? {
        didSet {
            guard editor !== oldValue, editor != nil else { return }
            (picture, pin) = (nil, nil)
            editorSize = .zero
            hold(editor)
        }
    }
    /// The numbers of a shape drawn on that picture.
    var inspector: StrokeInspector? {
        didSet {
            guard inspector !== oldValue, inspector != nil else { return }
            inspectorSize = .zero
            hold(inspector)
        }
    }
    /// What says that the person draws there.
    var bar: DrawingBar? {
        didSet { if bar !== oldValue { hold(bar) } }
    }
    var room = (left: 0.0, bottom: 0.0) {
        didSet { if room != oldValue { needsLayout = true } }
    }
    /// Where the picture of what is typed is on the canvas, as it was drawn last.
    var picture: ViewRect? {
        didSet {
            guard picture != oldValue else { return }
            moveEditor()
            moveInspector()
        }
    }
    /// And where the pin the person placed for it is, which it then lies beside.
    var pin: ViewRect? {
        didSet { if pin != oldValue { moveEditor() } }
    }
    private var editorSize = NSSize.zero
    private var inspectorSize = NSSize.zero

    /// `clearArea` is the part of `canvas` that what is typed stays in.
    init(over canvas: CanvasView, clearArea: @escaping () -> ViewRect) {
        self.canvas = canvas
        self.clearArea = clearArea
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes the place of its comments itself")
    }

    override var isFlipped: Bool { true }

    /// Lies over all of `content` below the title row, right above `lower`. The commands and the keys that nothing in it takes
    /// go to the canvas, as with the controls.
    func fill(_ content: NSView, above lower: NSView) {
        content.addSubview(self, positioned: .above, relativeTo: lower)
        nextResponder = canvas
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: content.leadingAnchor),
            trailingAnchor.constraint(equalTo: content.trailingAnchor),
            topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
            bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
    }

    private func hold(_ surface: CommentSurface?, below other: NSView? = nil) {
        guard let surface else { return }
        surface.onResize = { [weak self] in self?.needsLayout = true }
        addSubview(surface, positioned: other == nil ? .above : .below, relativeTo: other)
        needsLayout = true
    }

    private var gap: Double { bounds.width - room.left < Self.roomy ? 8 : 16 }
    private var width: Double { min(Self.cardWidth, bounds.width - room.left - 2 * gap) }
    /// How far from the window's right edge the card reaches, with the room beside it.
    var reach: Double { gap + width }
    /// How far down the bar reaches; zero without one.
    var barReach: Double { bar == nil ? 0 : gap + barHeight }
    private var barHeight = 0.0

    override func layout() {
        super.layout()
        // A window has no width before it is first laid out.
        guard width > 0 else { return }
        if let card {
            let height = max(bounds.height - gap - room.bottom, min(Self.lowest, bounds.height - 2 * gap))
            card.frame = NSRect(x: bounds.width - reach, y: gap, width: width, height: card.fit(width: width, maximumHeight: height))
        }
        if let bar {
            let most = max(1, bounds.width - room.left - 2 * gap)
            let size = bar.fit(width: most)
            barHeight = size.height
            let place = NSRect(x: room.left + gap + (most - size.width) / 2, y: gap, width: size.width, height: size.height)
            bar.frame = backingAlignedRect(place, options: .alignAllEdgesNearest)
        }
        if let inspector {
            let area = clearArea()
            let width = min(Self.editorWidth, area.width)
            inspectorSize = NSSize(width: width, height: inspector.fit(width: width, in: area.height))
            moveInspector()
        }
        if let editor {
            let area = clearArea()
            let width = min(Self.editorWidth, area.width)
            editorSize = NSSize(width: width, height: editor.fit(width: width, maximumHeight: area.height))
            moveEditor()
        }
    }

    /// Puts what is typed beside its pin or its picture as that is now, and before the first frame with it in the middle.
    private func moveEditor() {
        if let editor { move(editor, of: editorSize, clearOf: pin) }
    }

    /// The person draws on all of the picture: the numbers lie beside it, wherever the pin is.
    private func moveInspector() {
        if let inspector { move(inspector, of: inspectorSize, clearOf: nil) }
    }

    private func move(_ surface: CommentSurface, of size: NSSize, clearOf pin: ViewRect?) {
        guard size != .zero else { return }
        let (area, size) = (clearArea(), ViewSize(width: size.width, height: size.height))
        let frame = if let pin {
            area.place(size, clearOf: pin, gap: Self.editorGap)
        } else {
            area.place(size, beside: picture ?? area, gap: Self.editorGap)
        }
        let next = backingAlignedRect(convert(NSRect(frame), from: canvas), options: .alignAllEdgesNearest)
        if surface.frame != next { surface.frame = next }
    }
}
