import AppKit

/// Text that can be selected and wraps at `wrapWidth`, or sooner where there is less room, and is no wider than its
/// longest line: what holds it closes up around it.
@MainActor
final class WrappingLabel: NSTextField {
    var wrapWidth: CGFloat = 560 {
        didSet { invalidateIntrinsicContentSize() }
    }

    convenience init(_ text: String, wrapWidth: CGFloat = 560) {
        self.init(wrappingLabelWithString: text)
        self.wrapWidth = wrapWidth
        // It gives way before the window would grow for it, and after what holds it closed up.
        setContentCompressionResistancePriority(.init(300), for: .horizontal)
    }

    override var intrinsicContentSize: NSSize {
        guard let cell else { preconditionFailure("a text field has a cell") }
        let wrapped = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: wrapWidth, height: .greatestFiniteMagnitude))
        return NSSize(width: wrapped.width, height: super.intrinsicContentSize.height)
    }
}
