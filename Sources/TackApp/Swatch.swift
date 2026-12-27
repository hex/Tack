import AppKit
import TackCore
import TackViewer

/// A colour to choose with one press.
@MainActor
final class Swatch: ActionButton {
    /// Those a stroke is seen best in, the one it starts with first.
    static let colours = [
        ("Red", MarkDefaults.strokeColor), ("Orange", MarkColor("#ff9500")!), ("Yellow", MarkColor("#ffcc00")!), ("Green", MarkColor("#34c759")!),
        ("Blue", MarkColor("#007aff")!), ("Purple", MarkColor("#af52de")!), ("White", MarkColor("#ffffff")!), ("Black", MarkColor("#000000")!),
    ]
    static let side = 24.0
    /// Around the dot, where the ring of the one chosen lies.
    static let edge = 4.0

    let colour: MarkColor

    init(_ colour: MarkColor, named name: String, onPress: @escaping () -> Void) {
        self.colour = colour
        super.init(title: "", onPress: onPress)
        isBordered = false
        imagePosition = .imageOnly
        toolTip = name
        // Assistive technology is shown a button's cell, not its view.
        cell?.setAccessibilityLabel(name)
        image = dot
    }

    var isChosen = false {
        didSet {
            guard isChosen != oldValue else { return }
            image = dot
            cell?.setAccessibilitySelected(isChosen)
        }
    }

    private var dot: NSImage {
        NSImage(size: NSSize(width: Self.side, height: Self.side), flipped: false) { [colour, isChosen] frame in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.setFillColor(colour.cgColor)
            context.fillEllipse(in: frame.insetBy(dx: Self.edge, dy: Self.edge))
            // The edge keeps a black one apart from the ground.
            context.setStrokeColor(CGColor(gray: 1, alpha: 0.35))
            context.strokeEllipse(in: frame.insetBy(dx: Self.edge + 0.5, dy: Self.edge + 0.5))
            if isChosen {
                context.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
                context.setLineWidth(1.5)
                context.strokeEllipse(in: frame.insetBy(dx: 1.75, dy: 1.75))
            }
            return true
        }
    }
}
