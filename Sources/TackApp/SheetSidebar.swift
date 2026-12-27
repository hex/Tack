import AppKit

/// What holds a board's sheets as cells down the left side of its window: glass below the title row, as high as the cells
/// need. It ends above the controls at the window's bottom edge, whether those show or not, and the cells scroll in it then.
@MainActor
final class SheetSidebar: SheetGlass {
    private static let sideGap = 12.0
    private static let width = SheetTabs.columnWidth
    /// How much of the window's left side it takes.
    static let covered = sideGap + width

    /// Puts it over `canvas` in `content`, where both lie, right above `lower`.
    init(holding tabs: SheetTabs, over canvas: CanvasView, in content: NSView, above lower: NSView) {
        super.init(holding: tabs, cornerRadius: 16, over: canvas, in: content, above: lower)
        let end = bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -78)
        end.priority = .dragThatCannotResizeWindow
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: Self.sideGap),
            topAnchor.constraint(equalTo: content.safeAreaLayoutGuide.topAnchor, constant: 8),
            end,
        ])
    }
}
