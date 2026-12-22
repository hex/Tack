import AppKit

/// A small dark window saying why a URL event opened nothing, its words selectable.
@MainActor
final class ProblemWindow: NSObject, NSWindowDelegate {
    let window: NSWindow
    private let onClose: () -> Void

    init(message: String, onClose: @escaping () -> Void) {
        self.onClose = onClose
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 480, height: 120),
            styleMask: [.titled, .closable], backing: .buffered, defer: false)
        super.init()
        window.title = "Tack"
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        window.delegate = self
        let text = NSTextField(wrappingLabelWithString: message)
        text.isSelectable = true
        text.font = .systemFont(ofSize: 13)
        text.preferredMaxLayoutWidth = 370
        text.translatesAutoresizingMaskIntoConstraints = false
        let icon = PanelArt.picture(PanelArt.symbol("exclamationmark.triangle.fill"), side: 40)
        icon.contentTintColor = .systemOrange
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        let words = TopDownStackView(views: [text])
        words.orientation = .vertical
        words.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = words
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        let bench = BenchSession.shared != nil
        icon.isHidden = bench
        content.addSubview(icon)
        content.addSubview(scroll)
        window.contentView = content
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            icon.topAnchor.constraint(equalTo: content.topAnchor, constant: 20),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: bench ? 20 : 76),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            words.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            words.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            words.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            text.widthAnchor.constraint(equalTo: words.widthAnchor),
        ])
        content.layoutSubtreeIfNeeded()
        guard let screen = NSScreen.main else { preconditionFailure("the app opens windows only while a screen is attached") }
        let height = min(max(100, ceil(text.fittingSize.height) + 48), screen.visibleFrame.height - 80)
        window.setContentSize(NSSize(width: 480, height: height))
        window.center()
    }

    func windowWillClose(_ notification: Notification) {
        onClose()
    }
}

/// The panels use system symbols beside their own text.
@MainActor
enum PanelArt {
    static func symbol(_ name: String) -> NSImage {
        guard let image = NSImage(systemSymbolName: name, accessibilityDescription: nil) else {
            preconditionFailure("Missing panel symbol: \(name)")
        }
        return image
    }

    static func picture(_ image: NSImage, side: CGFloat) -> NSImageView {
        let view = NSImageView(image: image)
        view.translatesAutoresizingMaskIntoConstraints = false
        view.imageScaling = .scaleProportionallyUpOrDown
        view.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: side * 0.85, weight: .regular)
        view.widthAnchor.constraint(equalToConstant: side).isActive = true
        view.heightAnchor.constraint(equalToConstant: side).isActive = true
        view.setAccessibilityElement(false)
        return view
    }

    static func heading(_ title: String) -> NSTextField {
        let text = NSTextField(wrappingLabelWithString: title)
        text.font = .systemFont(ofSize: 18, weight: .semibold)
        text.isSelectable = true
        return text
    }
}
