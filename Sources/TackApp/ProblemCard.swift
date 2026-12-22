import AppKit

/// What a window cannot show, for glass over the board: how many things, a line for each of the first, a button that
/// copies them all and one that closes it. The lines scroll in a window with no room for them.
@MainActor
final class ProblemCard: NSView {
    private let title = NSTextField(labelWithString: "")
    private let lines = WrappingLabel("", wrapWidth: 620)

    init(copy: @escaping () -> Void, close: @escaping () -> Void) {
        super.init(frame: .zero)
        let symbol = PanelArt.picture(PanelArt.symbol("exclamationmark.triangle.fill"), side: 19)
        symbol.contentTintColor = .systemOrange
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.isSelectable = true
        // Selected, the lines keep their styles.
        lines.allowsEditingTextAttributes = true
        let copyButton = ActionButton(title: "Copy", onPress: copy)
        copyButton.image = PanelArt.symbol("doc.on.doc")
        copyButton.imagePosition = .imageLeading
        copyButton.makeCapsule()
        let header = NSStackView(views: [symbol, title])
        header.spacing = 9
        header.addView(copyButton, in: .trailing)
        header.addView(ActionButton(symbol: "xmark", named: "Close", onPress: close), in: .trailing)
        let scroll = scrollView(of: lines)
        for view in [header, scroll] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor),
            header.leadingAnchor.constraint(equalTo: leadingAnchor),
            header.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 7),
            scroll.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            scroll.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a window makes its problem card itself")
    }

    /// Shows `title` over `found`, each `code: message` with its code bold, or the count of the rest.
    func show(_ title: String, lines found: [String]) {
        self.title.stringValue = title
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4
        let styled = NSMutableAttributedString(
            string: found.joined(separator: "\n"),
            attributes: [
                .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor.secondaryLabelColor,
                .paragraphStyle: paragraph,
            ])
        var start = 0
        for line in found {
            if let code = line.firstIndex(of: ":") {
                styled.addAttributes(
                    [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.labelColor],
                    range: NSRange(location: start, length: line[..<code].utf16.count))
            }
            start += line.utf16.count + 1
        }
        lines.attributedStringValue = styled
    }
}
