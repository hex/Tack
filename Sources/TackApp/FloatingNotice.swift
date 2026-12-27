import AppKit

/// Has glass over a board come and go: it fades in over 200 ms and out over 160, or 150 with Reduce Motion. Core Animation
/// does it all. Until it is first shown the glass is away.
@MainActor
final class GlassFade {
    private let glass: NSView
    /// What is hidden once the glass faded out, and so out of the Tab loop and of the pointer's way.
    private weak var view: NSView?
    /// How far to its right the glass comes from and goes to, in points. It stands still with Reduce Motion.
    private let drift: CGFloat
    private let slide = "Tack.glassSlide"
    private(set) var isShown = false

    init(_ glass: NSView, hiding view: NSView? = nil, drift: CGFloat = 0) {
        self.glass = glass
        self.view = view ?? glass
        self.drift = drift
        glass.alphaValue = 0
        self.view?.isHidden = true
    }

    /// `ended` runs once it is there or away as asked, but not when it was asked for the other meanwhile.
    func show(_ shown: Bool, then ended: @escaping @MainActor () -> Void = {}) {
        guard shown != isShown else { return }
        isShown = shown
        if shown { view?.isHidden = false }
        let standsStill = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        NSAnimationContext.runAnimationGroup { context in
            context.duration = standsStill ? 0.15 : shown ? 0.2 : 0.16
            context.timingFunction = CAMediaTimingFunction(name: shown ? .easeOut : .easeIn)
            glass.animator().alphaValue = shown ? 1 : 0
            if drift != 0, !standsStill { move(shown, over: context) }
        } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                // What was asked for last, whichever fade ends.
                self.view?.isHidden = !self.isShown
                if self.isShown == shown { ended() }
            }
        }
    }

    /// Goes on from where the glass is when it was still moving.
    private func move(_ shown: Bool, over context: NSAnimationContext) {
        guard let layer = glass.layer else { return }
        let path = "transform.translation.x"
        let move = CABasicAnimation(keyPath: path)
        move.fromValue = layer.animation(forKey: slide) == nil
            ? (shown ? drift : 0) : layer.presentation()?.value(forKeyPath: path)
        move.toValue = shown ? 0 : drift
        move.duration = context.duration
        move.timingFunction = context.timingFunction
        layer.add(move, forKey: slide)
    }

    /// Has it there or away at once, as when something else covers the board.
    func jump(to shown: Bool) {
        isShown = shown
        glass.layer?.removeAnimation(forKey: slide)
        // This also ends a fade under way.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            glass.animator().alphaValue = shown ? 1 : 0
        }
        view?.isHidden = !shown
    }
}

/// Glass over a board that comes and goes with what it holds.
@MainActor
final class FloatingNotice {
    let glass: NSGlassEffectView
    private let fade: GlassFade

    init(holding content: NSView, insets: NSEdgeInsets, cornerRadius: CGFloat) {
        glass = glassSurface(holding: content, insets: insets, cornerRadius: cornerRadius)
        fade = GlassFade(glass)
    }

    func show(_ shown: Bool) {
        fade.show(shown)
    }
}

/// A view that takes the mouse only where a view in it is, and leaves the space beside them to what is below.
@MainActor
class FloatingView: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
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
