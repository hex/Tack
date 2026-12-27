import AppKit
import TackViewer

/// The row along the top of a board's window, one dark colour from side to side: the board's sheets as tabs beside the
/// window buttons, unless they are elsewhere in the window, and at its right end what says that the board is temporary. It
/// is lower without small pictures in the tabs. It is as high as the title bar, which lies over it, draws nothing and lets
/// everything through but its buttons. That height is the top of the content's safe area, which the board is fitted below,
/// and the content keeps it in full screen, where the title bar is away. A part of the row stays free of controls: the
/// window is dragged by it, as by the rest of a board.
@MainActor
final class TitleRow: NSView {
    /// The colour of the names of the tabs not shown, and of what is as quiet as they are: on the row's own, and on a tab
    /// under the pointer, it has eight times the light of what is behind it.
    static let quietColor = NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.72)
    private static let ground = NSColor(srgbRed: 0.102, green: 0.102, blue: 0.11, alpha: 1)
    /// The least room between the tabs with their plus, or the window buttons where there are no tabs, and what is beside
    /// them, or the window's side.
    private static let free = 40.0
    private static let sideGap = 16.0
    /// Between the window buttons and the tabs.
    private static let tabsGap = 20.0
    /// With less room than this for the tabs there are, the board is said to be temporary without words.
    private static let leastForTabs = 112.0

    private let canvas: CanvasView
    private let pill: TemporaryPill?
    /// The tabs in it, and where they begin; nil while it has none.
    private var tabs: (view: SheetTabs, start: NSLayoutConstraint)?
    /// Where the last of the window buttons ends, which is further right in a higher row.
    private var buttonsEnd = 0.0

    /// Puts it over `canvas` in `content`, where both lie, in `window`, whose title bar gets the height for it. It has no tabs
    /// until `show` gives it some.
    init(with pill: TemporaryPill?, over canvas: CanvasView, in content: NSView, of window: NSWindow) {
        self.canvas = canvas
        self.pill = pill
        super.init(frame: .zero)
        window.toolbar = SpaceToolbar()
        translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(self)
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: content.leadingAnchor),
            trailingAnchor.constraint(equalTo: content.trailingAnchor),
            topAnchor.constraint(equalTo: content.topAnchor),
            bottomAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor),
        ])
        if let pill {
            hold(pill)
            NSLayoutConstraint.activate([
                pill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Self.sideGap),
                pill.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("a board's window makes its title row itself")
    }

    /// Has `tabs` beside the window buttons in place of those there are, or none, and the title bar, and with it the row, as
    /// high as pictures in them need or as names alone do.
    func show(_ tabs: SheetTabs?, withPictures: Bool) {
        window?.toolbarStyle = withPictures ? .unified : .unifiedCompact
        buttonsEnd = withPictures ? 80 : 72
        if tabs !== self.tabs?.view {
            self.tabs?.view.removeFromSuperview()
            self.tabs = tabs.map { ($0, start: install($0)) }
        }
        self.tabs?.start.constant = buttonsEnd + Self.tabsGap
        needsLayout = true
    }

    /// Puts `tabs` in it, and gives the constraint that says where they begin.
    private func install(_ tabs: SheetTabs) -> NSLayoutConstraint {
        hold(tabs)
        let start = tabs.leadingAnchor.constraint(equalTo: leadingAnchor)
        let end = pill.map { tabs.trailingAnchor.constraint(lessThanOrEqualTo: $0.leadingAnchor, constant: -Self.free) }
            ?? tabs.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -Self.free)
        end.priority = .dragThatCannotResizeWindow
        NSLayoutConstraint.activate([
            start, tabs.topAnchor.constraint(equalTo: topAnchor), tabs.bottomAnchor.constraint(equalTo: bottomAnchor), end,
        ])
        return start
    }

    /// What `view` does not take goes to the canvas, as with the controls: the View commands act while the focus is inside
    /// it.
    private func hold(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        view.nextResponder = canvas
    }

    override func layout() {
        super.layout()
        keepHeight()
        guard let pill else { return }
        let room = bounds.width - buttonsEnd - Self.free - pill.wholeWidth - Self.sideGap
        pill.isBrief = room < (tabs == nil ? 0 : Self.tabsGap + Self.leastForTabs + SheetTabs.plusRoom)
    }

    /// Has the content keep the title bar's height free at its top where no title bar lies over it, as in full screen.
    private func keepHeight() {
        guard let content = superview, let titleBar = window?.standardWindowButton(.closeButton)?.superview else { return }
        let isCovered = content.safeAreaInsets.top > content.additionalSafeAreaInsets.top
        let height = isCovered ? 0 : titleBar.frame.height
        if content.additionalSafeAreaInsets.top != height { content.additionalSafeAreaInsets.top = height }
    }

    override func draw(_ dirtyRect: NSRect) {
        Self.ground.setFill()
        bounds.fill()
        NSColor.white.withAlphaComponent(0.1).setFill()
        NSRect(x: 0, y: 0, width: bounds.width, height: 1).fill()
    }

    /// The mouse is taken only where a control is. The rest is the board's: a drag there moves the window, a double-click
    /// does what it does on a title bar, and scrolling moves the board.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        return hit === self ? nil : hit
    }
}

/// A toolbar with nothing to see: a window's title bar gets the height of one with a toolbar, and its buttons the middle
/// of that.
@MainActor
final class SpaceToolbar: NSToolbar, NSToolbarDelegate {
    init() {
        super.init(identifier: "Title Row")
        allowsUserCustomization = false
        allowsDisplayModeCustomization = false
        displayMode = .iconOnly
        delegate = self
    }

    /// With no item at all, a unified title bar is higher than its buttons are in the middle of.
    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.space] }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] { [.space] }
}
