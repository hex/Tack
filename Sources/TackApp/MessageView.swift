import AppKit
import TackViewer

/// What a window says came of what was asked from it: words that wrap and can be selected, the buttons it
/// offers with them, and Details, which shows the paths and the errors behind the words. What it says takes the
/// place of what it said before, and is announced to assistive technology. Hidden while it says nothing.
@MainActor
class MessageView: NSStackView {
    fileprivate let text = WrappingLabel("")
    fileprivate let details = WrappingLabel("")
    fileprivate let buttons = NSStackView()
    /// What Details shows and hides.
    fileprivate var detailsView: NSView { details }

    /// Its words aligned to `alignment`, `padding` points inside its edges.
    init(alignment: NSTextAlignment, padding: CGFloat) {
        super.init(frame: .zero)
        orientation = .vertical
        self.alignment = alignment == .center ? .centerX : .leading
        spacing = 8
        text.isSelectable = true
        text.alignment = alignment
        details.isSelectable = true
        details.alignment = alignment
        details.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        details.textColor = .secondaryLabelColor
        for view in [text, details, buttons] {
            addArrangedSubview(view)
            view.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, constant: -2 * padding).isActive = true
        }
        // As wide as its buttons, so that they line up with the words.
        buttons.setHuggingPriority(.defaultHigh, for: .horizontal)
        edgeInsets = NSEdgeInsets(top: padding, left: padding, bottom: padding, right: padding)
        isHidden = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a window makes its message view itself")
    }

    /// Says `message`, with a button for each of `offers`, given to `take` when it is pressed. Only a capsule shows its
    /// `kind`.
    func show(
        _ message: String, details found: String?, offers: [NewsOffer], kind: WindowNews.Kind = .notice,
        take: @escaping (NewsOffer) -> Void
    ) {
        text.stringValue = message
        details.stringValue = found ?? ""
        detailsView.isHidden = true
        for button in buttons.arrangedSubviews { button.removeFromSuperview() }
        for offer in offers {
            buttons.addArrangedSubview(ActionButton(title: offer.title) { take(offer) })
        }
        if found != nil {
            buttons.addArrangedSubview(ActionButton(title: "Details") { [weak self] in self?.detailsView.isHidden.toggle() })
        }
        buttons.isHidden = buttons.arrangedSubviews.isEmpty
        isHidden = false
        announce(message)
    }

    /// Says nothing from now on.
    func clear() {
        isHidden = true
    }
}

/// What a board's window says, for glass over the board: a triangle when something went wrong, the first sentence
/// and, quieter below it, the rest, then Details, the offers and a button that closes it. Details opens below them.
@MainActor
final class MessageCapsule: MessageView {
    /// Shows the glass around it, or hides it.
    private let appear: (Bool) -> Void
    private let symbol = PanelArt.picture(PanelArt.symbol("exclamationmark.triangle.fill"), side: 22)
    private let words = NSStackView()
    private lazy var scroll = scrollView(of: details)
    override fileprivate var detailsView: NSView { scroll }

    /// Whether the buttons go below the words, for a window with no room for them beside.
    var isNarrow = false {
        didSet {
            words.orientation = isNarrow ? .vertical : .horizontal
            words.alignment = isNarrow ? .leading : .centerY
        }
    }

    init(appear: @escaping (Bool) -> Void) {
        self.appear = appear
        super.init(alignment: .left, padding: 0)
        isHidden = false
        symbol.contentTintColor = .systemOrange
        text.wrapWidth = 440
        // Selected, the words keep their two styles.
        text.allowsEditingTextAttributes = true
        for view in [text, buttons] { words.addArrangedSubview(view) }
        words.spacing = 14
        isNarrow = false
        let row = NSStackView(views: [symbol, words])
        row.spacing = 9
        row.addView(ActionButton(symbol: "xmark", named: "Close") { [weak self] in self?.clear() }, in: .trailing)
        addArrangedSubview(row)
        addArrangedSubview(scroll)
        NSLayoutConstraint.activate([
            row.widthAnchor.constraint(equalTo: widthAnchor),
            row.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
            scroll.heightAnchor.constraint(lessThanOrEqualToConstant: 200),
        ])
    }

    override func show(
        _ message: String, details found: String?, offers: [NewsOffer], kind: WindowNews.Kind = .notice,
        take: @escaping (NewsOffer) -> Void
    ) {
        super.show(message, details: found, offers: offers, kind: kind, take: take)
        if found != nil, let toggle = buttons.arrangedSubviews.last { buttons.insertArrangedSubview(toggle, at: 0) }
        for case let button as ActionButton in buttons.arrangedSubviews { button.makeCapsule() }
        symbol.isHidden = kind == .notice
        let (first, rest) = headline(of: message)
        let styled = NSMutableAttributedString(
            string: first, attributes: [.font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.labelColor])
        if !rest.isEmpty {
            styled.append(NSAttributedString(
                string: "\n\(rest)", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.secondaryLabelColor]))
        }
        text.attributedStringValue = styled
        appear(true)
    }

    override func clear() {
        appear(false)
    }
}

/// A button that runs `onPress` each time it is pressed.
@MainActor
class ActionButton: HoverButton {
    private let onPress: () -> Void

    init(title: String, onPress: @escaping () -> Void) {
        self.onPress = onPress
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .push
        target = self
        action = #selector(press(_:))
    }

    /// A button of `size` that shows `symbol` alone; `name` is its help and what assistive technology calls it.
    convenience init(
        symbol: String, named name: String, size: NSSize = NSSize(width: 28, height: 28), onPress: @escaping () -> Void
    ) {
        self.init(title: "", onPress: onPress)
        image = PanelArt.symbol(symbol)
        imagePosition = .imageOnly
        isBordered = false
        toolTip = name
        // Assistive technology is shown a button's cell, not its view.
        cell?.setAccessibilityLabel(name)
        widthAnchor.constraint(equalToConstant: size.width).isActive = true
        heightAnchor.constraint(equalToConstant: size.height).isActive = true
    }

    /// Shows `symbol` before its title, which stays what assistive technology calls it.
    func lead(with symbol: String) {
        image = PanelArt.symbol(symbol)
        imagePosition = .imageLeading
        // Or else it is called by the symbol's own description.
        cell?.setAccessibilityLabel(title)
    }

    /// Gives it the size and shape of a button on glass or on the canvas.
    func makeCapsule() {
        controlSize = .large
        borderShape = .capsule
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a window makes its buttons itself")
    }

    @objc private func press(_ sender: Any?) {
        onPress()
    }
}
