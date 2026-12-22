import AppKit

/// Glass over a board that comes and goes: it fades in over 200 ms and out over 160, or 150 with Reduce Motion.
@MainActor
final class FloatingNotice {
    let glass: NSGlassEffectView
    private var isShown = false

    init(holding content: NSView, insets: NSEdgeInsets, cornerRadius: CGFloat) {
        glass = glassSurface(holding: content, insets: insets, cornerRadius: cornerRadius)
        glass.isHidden = true
        glass.alphaValue = 0
    }

    func show(_ shown: Bool) {
        guard shown != isShown else { return }
        isShown = shown
        if shown { glass.isHidden = false }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.15 : shown ? 0.2 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: shown ? .easeOut : .easeIn)
            glass.animator().alphaValue = shown ? 1 : 0
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // What was asked for last, whichever fade ends.
                self.glass.isHidden = !self.isShown
            }
        }
    }
}

/// A stack that takes the mouse only where a view of it is, and leaves the space beside them to what is below.
@MainActor
final class FloatingStackView: NSStackView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// `text` in a scroll view of its size, or a lower one where there is no room for all of it.
@MainActor
func scrollView(of text: WrappingLabel) -> NSScrollView {
    let scroll = NSScrollView()
    scroll.drawsBackground = false
    scroll.hasVerticalScroller = true
    scroll.autohidesScrollers = true
    scroll.documentView = text
    text.translatesAutoresizingMaskIntoConstraints = false
    let height = scroll.heightAnchor.constraint(equalTo: text.heightAnchor)
    // Before a stack beside it stretches, at 250, and after the window's edges, at 490.
    height.priority = .init(400)
    NSLayoutConstraint.activate([
        text.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
        text.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
        text.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
        height,
    ])
    return scroll
}
