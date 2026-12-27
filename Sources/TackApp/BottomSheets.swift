import AppKit

/// A board's sheets at the bottom edge of its window: the button of the sheet shown, at the left end of the bar of controls
/// or above it, and the row of cells it opens, right above it in the window's middle. Each is in glass of its own.
@MainActor
final class BottomSheets {
    private static let gap = 6.0
    private static let sideGap = 8.0
    private static let buttonHeight = ShownSheetButton.height

    let tabs: SheetTabs
    /// One over the other and both as large as the view they are in, so that Tab goes from the button to the cells and on to
    /// what is below them, wherever the button is.
    private let layers = [FloatingView(), FloatingView()]
    private let button: SheetGlass
    private let row: SheetGlass
    private let buttonWidth: NSLayoutConstraint
    private let inBar: [NSLayoutConstraint]
    private let overBar: [NSLayoutConstraint]

    /// Puts them over `canvas` in `container`, right under `upper` there, with the button in `bar` until `fit` says otherwise.
    init(holding tabs: SheetTabs, over canvas: CanvasView, in container: NSView, under upper: NSView, beside bar: NSView) {
        guard let shownButton = tabs.shownButton else { preconditionFailure("the tabs of the bottom edge have a button") }
        self.tabs = tabs
        for layer in layers {
            layer.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(layer, positioned: .below, relativeTo: upper)
            layer.nextResponder = canvas
        }
        // The glass cuts what it holds at its corners, and the focus ring goes beyond the button.
        let holder = NSView()
        holder.addSubview(shownButton)
        button = SheetGlass(holding: holder, cornerRadius: Self.buttonHeight / 2, over: canvas, in: layers[0])
        row = SheetGlass(holding: tabs, cornerRadius: 18, over: canvas, in: layers[1])
        buttonWidth = button.widthAnchor.constraint(equalToConstant: 0)
        inBar = [
            button.leadingAnchor.constraint(equalTo: bar.leadingAnchor), button.bottomAnchor.constraint(equalTo: bar.bottomAnchor),
        ]
        overBar = [
            button.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            button.bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -Self.gap),
        ]
        NSLayoutConstraint.activate(layers.flatMap { layer in
            [
                layer.leadingAnchor.constraint(equalTo: container.leadingAnchor),
                layer.trailingAnchor.constraint(equalTo: container.trailingAnchor),
                layer.topAnchor.constraint(equalTo: container.topAnchor),
                layer.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            ]
        } + inBar + [
            shownButton.leadingAnchor.constraint(equalTo: holder.leadingAnchor),
            shownButton.trailingAnchor.constraint(equalTo: holder.trailingAnchor),
            shownButton.topAnchor.constraint(equalTo: holder.topAnchor),
            shownButton.bottomAnchor.constraint(equalTo: holder.bottomAnchor),
            buttonWidth,
            button.heightAnchor.constraint(equalToConstant: Self.buttonHeight),
            row.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            row.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: Self.sideGap),
            row.bottomAnchor.constraint(equalTo: button.topAnchor, constant: -Self.gap),
        ])
    }

    /// Makes the button `width` wide and puts it in the bar, or above it when `isStacked`.
    func fit(_ width: Double, isStacked: Bool) {
        buttonWidth.constant = width
        NSLayoutConstraint.deactivate(isStacked ? inBar : overBar)
        NSLayoutConstraint.activate(isStacked ? overBar : inBar)
    }

    /// Has them there or away. The row is there while it is open.
    func show(_ shown: Bool) {
        button.isHidden = !shown
        row.isHidden = !shown || !tabs.isOpen
    }

    func remove() {
        for layer in layers { layer.removeFromSuperview() }
    }

    /// How much higher the button reaches than the bar when it is above it, and the row than the button.
    static let buttonRoom = gap + buttonHeight
    static let rowRoom = gap + SheetTabs.rowHeight
}
