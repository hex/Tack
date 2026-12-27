import CoreGraphics

extension MarkColor {
    public var cgColor: CGColor { TackCore.cgColor(self) }
}

/// A stroke as `MarkPainter` draws it, for a view to show over the board: its path in points of the view, y growing down from the
/// top left corner, and what is painted along it.
public struct StrokeInk {
    /// Only what a view makes for itself has no mark of its own to name in an error.
    private static let mark = MarkID.generate()

    public let path: CGPath
    /// How wide the path is stroked, with round caps and joins; nil when it is filled by the nonzero winding rule.
    public let width: Double?
    /// The lengths painted and left alternately from the start of the path; empty for all of it.
    public let dash: [CGFloat]
    public let color: CGColor
    /// Nothing is painted outside it.
    public let clip: CGRect

    /// The ink of `shape` on `picture`, or with none on a sheet of these `bounds`, in a view of this size that shows `origin` at its
    /// corner and `scale` points for each pixel of the sheet. Nil where it misses the view or reaches too far to draw.
    public init?(
        _ shape: MarkShape, on picture: BoardLayout.Placement?, bounds: SceneRect, origin: ScenePoint, scale: Double, width: Double,
        height: Double
    ) {
        let context = MarkSpaceInContext(
            mark: Self.mark, placement: picture, region: nil, origin: origin, scale: scale, background: bounds)
        var work = MarkWork()
        guard let clip = context.clip, let paint = try? Paint(
            shape, in: context, width: Int(width.rounded(.up)), height: Int(height.rounded(.up)), lines: .fresh, work: &work)
        else { return nil }
        self.clip = clip
        switch paint.ink {
        case .stroke(let path, let width, let dash, let color): (self.path, self.width, self.dash, self.color) = (path, width, dash, color)
        case .fill(let path, let color): (self.path, self.width, self.dash, self.color) = (path, nil, [], color)
        case .note: return nil
        }
    }
}
