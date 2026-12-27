import AppKit
import TackViewer

/// The ways to show the sheets of a board, as radio buttons two by two: each a small drawing of a board's window that has
/// its sheets that way, with its name below. The one in force has a ring around it. A click or Space chooses one, which
/// acts at once. Tab stops at the one in force, and the arrow keys go to the others from there.
@MainActor
final class SheetStyleTiles: NSView {
    private static let columns = 2
    /// Between one tile and the next.
    private static let gap = NSSize(width: 6, height: 14)

    private let defaults: UserDefaults
    private var tiles: [SheetStyleTile] = []
    private lazy var settings = SheetSettings(in: defaults) { [weak self] in self?.update() }

    /// Shows and sets what is chosen in `defaults`. Assistive technology calls the group `name`.
    init(named name: String, in defaults: UserDefaults) {
        self.defaults = defaults
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.radioGroup)
        setAccessibilityLabel(name)
        for (index, style) in SheetStyle.allCases.enumerated() {
            let tile = SheetStyleTile(style) { [weak self] in self?.moveFocus(from: $0, by: $1) }
            tile.target = self
            tile.action = #selector(choose(_:))
            let (row, column) = index.quotientAndRemainder(dividingBy: Self.columns)
            tile.frame = NSRect(
                x: Double(column) * (SheetStyleTile.size.width + Self.gap.width),
                y: Double(row) * (SheetStyleTile.size.height + Self.gap.height),
                width: SheetStyleTile.size.width, height: SheetStyleTile.size.height)
            addSubview(tile)
            tiles.append(tile)
        }
        update()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the settings make their tiles themselves")
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: tiles.map(\.frame.maxX).max()!, height: tiles.map(\.frame.maxY).max()!)
    }

    /// Has Tab reach the tiles each time their pane is chosen: SwiftUI links its own controls to the others, and not these.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.recalculateKeyViewLoop()
    }

    private func update() {
        for tile in tiles { tile.isChosen = tile.style == settings.style }
    }

    @objc private func choose(_ sender: SheetStyleTile) {
        settings.style = sender.style
    }

    /// Gives the focus to the tile `step` tiles after `tile`; past the ends it stays.
    private func moveFocus(from tile: SheetStyleTile, by step: Int) {
        guard let index = tiles.firstIndex(of: tile), tiles.indices.contains(index + step) else { return }
        window?.makeFirstResponder(tiles[index + step])
    }

    /// One of the ways.
    @MainActor
    private final class SheetStyleTile: HoverButton {
        /// The size of the drawing.
        private static let drawing = NSSize(width: 184, height: 122)
        /// How much further the tile goes than its drawing, at the top and the sides: the ring lies there.
        private static let margin = 6.0
        private static let cornerRadius = 10.0
        /// Between the drawing and the ring around it.
        private static let ringGap = 2.5
        private static let ringWidth = 3.0
        private static let nameGap = 12.0
        private static let nameHeight = 16.0
        static let size = NSSize(width: drawing.width + 2 * margin, height: margin + drawing.height + nameGap + nameHeight)
        /// By how many tiles an arrow key moves the focus.
        private static let steps: [NSEvent.SpecialKey: Int] = [
            .leftArrow: -1, .rightArrow: 1, .upArrow: -columns, .downArrow: columns,
        ]

        let style: SheetStyle
        /// Whether it is the one in force.
        var isChosen = false {
            didSet {
                guard isChosen != oldValue else { return }
                describe()
                if let cell { NSAccessibility.post(element: cell, notification: .valueChanged) }
            }
        }
        private let onMove: (SheetStyleTile, Int) -> Void

        /// `onMove` moves the focus from this tile by a number of tiles.
        init(_ style: SheetStyle, onMove: @escaping (SheetStyleTile, Int) -> Void) {
            self.style = style
            self.onMove = onMove
            super.init(frame: .zero)
            isBordered = false
            title = style.name
            // A button of AppKit's radio type takes a click on its title alone. Assistive technology is shown a button's
            // cell, not its view.
            cell?.setAccessibilityRole(.radioButton)
            describe()
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) {
            fatalError("the settings make their tiles themselves")
        }

        private func describe() {
            cell?.setAccessibilityValue(isChosen ? 1 : 0)
            needsDisplay = true
            noteFocusRingMaskChanged()
        }

        // MARK: - Drawing

        override var isFlipped: Bool { true }
        override var wantsUpdateLayer: Bool { false }

        private var drawingFrame: NSRect { NSRect(origin: NSPoint(x: Self.margin, y: Self.margin), size: Self.drawing) }
        override var fillShape: ButtonShape { ButtonShape(frame: drawingFrame, radius: Self.cornerRadius) }
        /// As in System Settings, where a picture of a choice shows a press alone.
        override var tracksPointer: Bool { false }

        /// The corners of the drawing's frame, `distance` outside it.
        private func outline(_ distance: Double) -> NSBezierPath {
            let radius = Self.cornerRadius + distance
            return NSBezierPath(roundedRect: drawingFrame.insetBy(dx: -distance, dy: -distance), xRadius: radius, yRadius: radius)
        }

        override func draw(_ dirtyRect: NSRect) {
            NSGraphicsContext.saveGraphicsState()
            outline(0).addClip()
            drawWindow(showing: style, in: drawingFrame)
            NSGraphicsContext.restoreGraphicsState()
            let rim = outline(isChosen ? Self.ringGap + Self.ringWidth / 2 : 0.5)
            rim.lineWidth = isChosen ? Self.ringWidth : 1
            (isChosen ? NSColor.controlAccentColor : .separatorColor).setStroke()
            rim.stroke()

            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            NSAttributedString(string: title, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: isChosen ? .semibold : .regular), .paragraphStyle: paragraph,
                .foregroundColor: isChosen ? NSColor.labelColor : .secondaryLabelColor,
            ]).draw(in: NSRect(x: 0, y: drawingFrame.maxY + Self.nameGap, width: bounds.width, height: Self.nameHeight))
        }

        /// Around the drawing, or around the ring of the one in force.
        private var focusOutline: NSBezierPath { outline(isChosen ? Self.ringGap + Self.ringWidth : 0) }

        override var focusRingMaskBounds: NSRect { focusOutline.bounds }

        override func drawFocusRingMask() {
            focusOutline.fill()
        }

        // MARK: - The keyboard

        override var canBecomeKeyView: Bool { isChosen && super.canBecomeKeyView }

        override func keyDown(with event: NSEvent) {
            guard event.isPlainKey else { return super.keyDown(with: event) }
            if let step = event.specialKey.flatMap({ Self.steps[$0] }) {
                onMove(self, step)
            } else if event.charactersIgnoringModifiers == " " {
                performClick(nil)
            } else {
                super.keyDown(with: event)
            }
        }
    }
}

extension SheetStyle {
    fileprivate var name: String {
        switch self {
        case .titleRowNames: "Title Row, Names"
        case .titleRowPictures: "Title Row, Pictures"
        case .leftSide: "Left Side"
        case .bottomBar: "Bottom Bar"
        }
    }
}

// MARK: - The small window

/// The size of the window the drawings are measured in.
private let windowSize = NSSize(width: 130, height: 86)

/// Draws a board's window that shows its sheets as `style` says, as wide as `frame`. A board's window is dark whatever
/// the appearance, and so is this.
@MainActor
private func drawWindow(showing style: SheetStyle, in frame: NSRect) {
    color(0x1E1E1E).setFill()
    frame.fill()
    NSGraphicsContext.saveGraphicsState()
    defer { NSGraphicsContext.restoreGraphicsState() }
    let scale = NSAffineTransform()
    scale.translateX(by: frame.minX, yBy: frame.minY)
    scale.scale(by: frame.width / windowSize.width)
    scale.concat()

    let (rowHeight, left) = switch style {
    case .titleRowNames: (11.0, 0.0)
    case .titleRowPictures: (17.0, 0.0)
    case .leftSide: (9.0, 33.0)
    case .bottomBar: (9.0, 0.0)
    }
    let top = rowHeight + 6
    let width = (windowSize.width - left - 24) / 3 - 2
    // The images are above the row of sheets, or else in the middle.
    let height = min(width * 1.32, style == .bottomBar ? 34 : 52)
    let y = style == .bottomBar ? top + 1 : top + (windowSize.height - top - height) / 2 - 2
    for index in 0..<3 {
        drawPanel(NSRect(x: left + 11 + Double(index) * (width + 4), y: y, width: width, height: height), sheetColors[0])
    }

    fill(NSRect(x: 0, y: rowHeight, width: windowSize.width, height: 0.5), color(0xFFFFFF, 0.15))
    fill(NSRect(x: 0, y: 0, width: windowSize.width, height: rowHeight), color(0x2B2B2F))
    for (index, light) in [0xFF5F57, 0xFEBC2E, 0x28C840].enumerated() {
        fill(NSRect(x: 5 + Double(index) * 5.5, y: rowHeight / 2 - 1.75, width: 3.5, height: 3.5), color(light), radius: 1.75)
    }
    switch style {
    case .titleRowNames, .titleRowPictures: break
    case .leftSide: drawGlass(NSRect(x: 5, y: 13, width: 25, height: 68))
    case .bottomBar:
        drawGlass(NSRect(x: 17, y: 52, width: 96, height: 20))
        drawBar(NSRect(x: 35, y: 75.5, width: 60, height: 8))
    }
    for index in sheetColors.indices { drawSheet(index, as: style) }
}

/// Draws the glass that sheets or controls are on.
@MainActor
private func drawGlass(_ frame: NSRect) {
    fill(frame.insetBy(dx: -0.5, dy: -0.5), color(0xFFFFFF, 0.19), radius: 4.5)
    fill(frame, color(0x39393F), radius: 4)
}

/// Draws the bar over the board's bottom edge: the picture and the name of the sheet shown, and three controls.
@MainActor
private func drawBar(_ frame: NSRect) {
    drawGlass(frame)
    drawPicture(NSRect(x: frame.minX + 3, y: frame.minY + 1.5, width: 8, height: 5), sheetColors[0], isShown: false)
    fill(NSRect(x: frame.minX + 13, y: frame.minY + 3.2, width: 12, height: 1.7), color(0xFFFFFF), radius: 0.85)
    for x in [31.0, 39, 47] {
        fill(NSRect(x: frame.minX + x, y: frame.minY + 3.2, width: 5, height: 1.7), color(0xFFFFFF, 0.5), radius: 0.85)
    }
}

/// Draws one of the board's four sheets, the first of which is the one shown, where `style` has it.
@MainActor
private func drawSheet(_ index: Int, as style: SheetStyle) {
    let (isShown, step) = (index == 0, Double(index))
    let nameColor = color(0xFFFFFF, isShown ? 1 : 0.5)
    switch style {
    case .titleRowNames:
        if isShown { fill(NSRect(x: 25, y: 2, width: 21, height: 7), color(0xFFFFFF, 0.19), radius: 2) }
        fill(NSRect(x: 28 + step * 23, y: 4.5, width: 15, height: 2), nameColor, radius: 1)
    case .titleRowPictures:
        if isShown { fill(NSRect(x: 23, y: 2, width: 26, height: 13), color(0xFFFFFF, 0.17), radius: 3) }
        drawPicture(NSRect(x: 25 + step * 26, y: 4, width: 13, height: 9), sheetColors[index], isShown: isShown)
        fill(NSRect(x: 40.5 + step * 26, y: 7.5, width: 7, height: 2), nameColor, radius: 1)
    case .leftSide:
        drawPicture(NSRect(x: 8.5, y: 16.5 + step * 16, width: 18, height: 10.5), sheetColors[index], isShown: isShown)
        fill(NSRect(x: 13, y: 28.7 + step * 16, width: 9, height: 1.4), nameColor, radius: 0.7)
    case .bottomBar:
        drawPicture(NSRect(x: 21 + step * 23, y: 55.5, width: 19, height: 11), sheetColors[index], isShown: isShown)
        fill(NSRect(x: 26 + step * 23, y: 68.6, width: 9, height: 1.4), nameColor, radius: 0.7)
    }
}

/// The colours of the images on a sheet: their ground, their head, and the rest.
private typealias PanelColors = (ground: Int, head: Int, rest: Int)

/// Those of each of the board's sheets.
private let sheetColors: [PanelColors] = [
    (0xFFF4E8, 0xFF7A45, 0xFFD9BD), (0xEAFAF4, 0x16B98A, 0xC4F0E1), (0x12141C, 0x6F7DFF, 0x39406A), (0xECECEC, 0xA9A9A9, 0xCFCFCF),
]

/// Draws the small picture of a sheet: three images side by side, and the line around the picture.
@MainActor
private func drawPicture(_ frame: NSRect, _ colors: PanelColors, isShown: Bool) {
    let (radius, line) = (frame.height * 0.14, isShown ? frame.height * 0.045 + 0.5 : 0.5)
    fill(frame.insetBy(dx: -line, dy: -line), color(0xFFFFFF, isShown ? 1 : 0.25), radius: radius + line)
    fill(frame, color(0x141414), radius: radius)
    for index in 0..<3 {
        drawPanel(
            NSRect(
                x: frame.minX + frame.width * (0.1 + Double(index) * 0.28), y: frame.minY + frame.height * 0.16,
                width: frame.width * 0.24, height: frame.height * 0.68),
            colors)
    }
}

/// Draws one image of a board, itself a picture of a page.
@MainActor
private func drawPanel(_ frame: NSRect, _ colors: PanelColors) {
    func part(_ y: Double, _ width: Double, _ height: Double) -> NSRect {
        NSRect(
            x: frame.minX + frame.width * 0.1, y: frame.minY + frame.height * y, width: frame.width * width,
            height: frame.height * height)
    }
    fill(frame, color(colors.ground), radius: frame.height * 0.05)
    fill(part(0.1, 0.8, 0.34), color(colors.head), radius: frame.height * 0.03)
    fill(part(0.52, 0.6, 0.06), color(colors.rest), radius: frame.height * 0.03)
    fill(part(0.64, 0.8, 0.24), color(colors.rest), radius: frame.height * 0.03)
}

@MainActor
private func fill(_ frame: NSRect, _ color: NSColor, radius: Double = 0) {
    color.setFill()
    NSBezierPath(roundedRect: frame, xRadius: radius, yRadius: radius).fill()
}

private func color(_ hex: Int, _ alpha: Double = 1) -> NSColor {
    NSColor(
        srgbRed: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: alpha)
}
