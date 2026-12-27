import AppKit

/// Glass over a canvas that holds a board's sheets, dark enough to read their names on. What it holds is cut at its round
/// corners.
@MainActor
class SheetGlass: NSView {
    /// What lies on the glass. A name in `TitleRow.quietColor` on it has 5 times the light of what is behind it over a white
    /// image too, whatever the glass makes of that.
    private static let ground = CGColor(srgbRed: 0.149, green: 0.149, blue: 0.165, alpha: 0.8)

    /// Puts it over `canvas` in `container`, right above `lower`, or above all that is there.
    init(holding view: NSView, cornerRadius: Double, over canvas: CanvasView, in container: NSView, above lower: NSView? = nil) {
        super.init(frame: .zero)
        view.wantsLayer = true
        view.layer?.backgroundColor = Self.ground
        view.layer?.cornerRadius = cornerRadius
        view.layer?.masksToBounds = true
        let glass = glassSurface(holding: view, insets: NSEdgeInsetsZero, cornerRadius: cornerRadius)
        addSubview(glass)
        translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(self, positioned: .above, relativeTo: lower)
        // What is held in it and does not take an event leaves it to the canvas, as with the controls.
        nextResponder = canvas
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes its glass itself")
    }
}
