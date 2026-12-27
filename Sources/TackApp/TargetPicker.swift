import AppKit
import TackCore
import TackViewer

/// Names what a mark of the board is on where its numbers are typed, and has it go onto another picture or the background.
@MainActor
final class TargetPicker: NSPopUpButton, NSMenuDelegate {
    private let places: () -> [MarkPlace]
    private let onChoose: (PanelID?) -> Void
    /// Those the menu has now, in its order.
    private var offered: [MarkPlace] = []
    private var picture: PanelID?

    /// `places` gives what a mark can be on as the menu opens, and `onChoose` runs with the picture chosen there, or nil for the
    /// background.
    init(places: @escaping () -> [MarkPlace], onChoose: @escaping (PanelID?) -> Void) {
        self.places = places
        self.onChoose = onChoose
        super.init(frame: .zero, pullsDown: false)
        isBordered = false
        font = .systemFont(ofSize: 11.5, weight: .medium)
        (cell as? NSPopUpButtonCell)?.lineBreakMode = .byTruncatingMiddle
        cell?.setAccessibilityLabel("Mark Target")
        menu?.delegate = self
        target = self
        action = #selector(choose)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("the numbers of a mark make the choice of its target")
    }

    /// Says `name`, what the mark is on by now: `picture`, or the background with nil.
    func show(_ name: String, on picture: PanelID?) {
        self.picture = picture
        toolTip = name
        fill(with: [MarkPlace(name: name, picture: picture)])
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        let all = places()
        // A picture that is gone leaves the menu with what was there.
        if all.contains(where: { $0.picture == picture }) { fill(with: all) }
    }

    private func fill(with places: [MarkPlace]) {
        guard places != offered, let menu else { return }
        offered = places
        menu.removeAllItems()
        for place in places { menu.addItem(withTitle: place.name, action: nil, keyEquivalent: "") }
        selectItem(at: places.firstIndex { $0.picture == picture } ?? 0)
    }

    @objc private func choose() {
        guard offered.indices.contains(indexOfSelectedItem) else { return }
        let place = offered[indexOfSelectedItem]
        if place.picture != picture { onChoose(place.picture) }
    }
}

extension CommentSurface {
    /// Names what a mark is on that is not on the board yet: it stays on that.
    static func targetLabel() -> NSTextField {
        let label = NSTextField(labelWithString: "")
        label.font = .systemFont(ofSize: 11.5, weight: .medium)
        label.textColor = quiet
        label.lineBreakMode = .byTruncatingMiddle
        label.cell?.setAccessibilityLabel("Mark Target")
        return label
    }

    /// Has `target`, that label or the choice, say `name` of `picture`, or of the background with nil.
    func say(_ name: String, on picture: PanelID?, in target: NSView) {
        switch target {
        case let picker as TargetPicker: picker.show(name, on: picture)
        case let label as NSTextField:
            label.stringValue = name
            label.toolTip = name
        default: preconditionFailure("\(target) names no target of a mark")
        }
    }

    /// Puts it at the top of the numbers, on the line of their name.
    func placeTarget(_ target: NSView, at x: CGFloat, width: CGFloat) {
        // The words of the choice begin further in than those of a label.
        target.frame = target is TargetPicker
            ? NSRect(x: x - 6, y: 9, width: min(target.fittingSize.width, width + 6), height: 22) : NSRect(x: x, y: 12.5, width: width, height: 15)
    }
}
