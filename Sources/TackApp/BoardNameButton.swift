import AppKit
import TackViewer

/// The name of a saved board in its window's title row, with a small arrow after it: a press opens a menu of the boards open
/// right below it. A long name is cut, and the button's help has the board's whole path. It is as high and as round as the
/// tabs that go beside it.
@MainActor
final class BoardNameButton: HoverButton {
    private static let font = NSFont.systemFont(ofSize: 13, weight: .semibold)
    /// The room at the sides of what is drawn of it.
    private static let padding = 8.0
    /// Between the name and the arrow.
    private static let gap = 5.0
    private static let arrowWidth = 10.0
    /// Between the button and its menu.
    private static let menuGap = 4.0

    private let name: String
    /// Makes the menu it opens; nil with nothing to show in it.
    private let makeMenu: () -> NSMenu?
    /// How wide it is with the whole name.
    let wholeWidth: Double
    /// Whether the tabs beside it have pictures, which it is as high as then.
    var isBesidePictures = false {
        didSet {
            guard isBesidePictures != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }
    private var form: SheetTabButton.Form { .init(withPicture: isBesidePictures) }
    override var fillShape: ButtonShape { ButtonShape(frame: bounds, radius: form.cornerRadius) }

    /// The name of the board at `path`.
    init(ofBoardAt path: String, makeMenu: @escaping () -> NSMenu?) {
        name = URL(filePath: path).deletingPathExtension().lastPathComponent
        self.makeMenu = makeMenu
        wholeWidth = 2 * Self.padding + textWidth(of: name, Self.font) + Self.gap + Self.arrowWidth
        super.init(frame: .zero)
        isBordered = false
        title = ""
        toolTip = (path as NSString).abbreviatingWithTildeInPath
        target = self
        action = #selector(press(_:))
        // Assistive technology is shown a button's cell, not its view.
        cell?.setAccessibilityRole(.menuButton)
        cell?.setAccessibilityLabel("Board")
        cell?.setAccessibilityValue(name)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a saved board's window makes the button of its name itself")
    }

    override var intrinsicContentSize: NSSize { NSSize(width: NSView.noIntrinsicMetric, height: form.height) }

    // MARK: - The menu

    /// The menu opens as the button goes down, and has the rest of the press.
    override func mouseDown(with event: NSEvent) {
        openMenu()
    }

    /// Assistive technology pressed it. The menu runs until it is left: what asked for it is to hear first.
    @objc private func press(_ sender: Any?) {
        RunLoop.main.perform {
            MainActor.assumeIsolated { self.openMenu() }
        }
    }

    private func openMenu() {
        guard let window, let menu = makeMenu() else { return }
        highlight(true)
        menu.popUp(positioning: nil, at: NSPoint(x: bounds.minX, y: bounds.maxY + Self.menuGap), in: self)
        highlight(false)
        // Where the pointer went while the menu had the mouse, no event said.
        setPointedAt(bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)))
    }

    // MARK: - Drawing

    override var wantsUpdateLayer: Bool { false }

    override func draw(_ dirtyRect: NSRect) {
        let arrowStart = bounds.maxX - Self.padding - Self.arrowWidth
        drawText(name, Self.font, .white, in: NSRect(
            x: Self.padding, y: bounds.minY, width: arrowStart - Self.gap - Self.padding, height: bounds.height))
        drawArrow("chevron.down", TitleRow.quietColor, in: NSRect(
            x: arrowStart, y: bounds.minY, width: Self.arrowWidth, height: bounds.height))
    }

    override var focusRingMaskBounds: NSRect { bounds }

    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds, xRadius: form.cornerRadius, yRadius: form.cornerRadius).fill()
    }

    // MARK: - The keyboard

    /// Space and Return press it.
    override func keyDown(with event: NSEvent) {
        switch BoardKey(event) {
        case .return, .space: openMenu()
        default: super.keyDown(with: event)
        }
    }
}
