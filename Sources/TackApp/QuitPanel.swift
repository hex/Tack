import AppKit

/// Shown while a quit waits on work that has not ended, with Cancel Quit, which keeps Tack open.
@MainActor
final class QuitPanel: NSObject {
    let window: NSPanel
    private let onCancel: () -> Void

    init(onCancel: @escaping () -> Void) {
        self.onCancel = onCancel
        window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 430, height: 160), styleMask: [.titled], backing: .buffered,
            defer: false)
        super.init()
        window.title = "Tack"
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        // A quit can wait while another app is in front.
        window.hidesOnDeactivate = false
        // AppKit runs the app as for a modal window while a quit waits for its answer.
        window.worksWhenModal = true
        let icon = PanelArt.picture(NSApp.applicationIconImage, side: 58)
        let heading = PanelArt.heading("Finishing your boards")
        let text = NSTextField(wrappingLabelWithString: "Tack waits for its work on your boards to end.")
        text.font = .systemFont(ofSize: 13)
        text.textColor = .secondaryLabelColor
        let progress = NSProgressIndicator()
        progress.style = .bar
        progress.isIndeterminate = true
        progress.startAnimation(nil)
        let cancel = NSButton(title: "Cancel Quit", target: self, action: #selector(cancelQuit(_:)))
        cancel.keyEquivalent = "\u{1b}"
        let content = NSView()
        window.contentView = content
        for view in [icon, heading, text, progress, cancel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            icon.topAnchor.constraint(equalTo: content.topAnchor, constant: 16),
            heading.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 16),
            heading.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            text.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            text.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            text.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 6),
            progress.leadingAnchor.constraint(equalTo: text.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: text.trailingAnchor),
            progress.topAnchor.constraint(equalTo: text.bottomAnchor, constant: 12),
            cancel.trailingAnchor.constraint(equalTo: text.trailingAnchor),
            cancel.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -16),
        ])
        window.center()
    }

    @objc private func cancelQuit(_ sender: Any?) {
        onCancel()
    }
}
