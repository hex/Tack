import Foundation
import TackCore

/// A click on one chosen picture. The pixel belongs to the frame shown at mouse down.
public struct PinAim: Sendable {
    /// The pixel and the parts of the comment target that must still match at Apply.
    public struct Pick: Equatable, Sendable {
        public let pixel: CommentPixel
        public let image: ImageRef
        public let size: PixelSize
    }

    private struct Press: Sendable {
        let start: ViewPoint
        let layout: BoardLayout
        let pick: Pick
    }

    public let panel: PanelID
    private var held: Press?
    public var isPressing: Bool { held != nil }
    /// The pixel under the button while that is down; nil once the press is given up.
    public var pixel: CommentPixel? { held?.pick.pixel }

    public init(panel: PanelID) {
        self.panel = panel
    }

    private func hitsPicture(at point: ViewPoint, in board: DrawnBoard) -> Bool {
        board.viewport.pinArea.contains(point) && board.layout.bounds.contains(board.scenePoint(at: point))
            && board.place(at: point) == .image(panel)
    }

    /// A miss leaves the same picture chosen for another try.
    @discardableResult
    public mutating func press(at point: ViewPoint, in board: DrawnBoard) -> String? {
        held = nil
        let miss = "Click inside the chosen picture."
        guard hitsPicture(at: point, in: board),
              let placement = board.layout.placements.first(where: { $0.panel.id == panel }),
              let native = placement.mapping.nativePoint(for: board.scenePoint(at: point)),
              placement.containsNativeEdge(native) else { return miss }
        // A mirrored near edge maps exactly to the far edge of the last pixel.
        let crop = placement.mapping.visibleSource
        let pixel = CommentPixel(x: min(Int(native.x), crop.x + crop.width - 1),
                                 y: min(Int(native.y), crop.y + crop.height - 1))
        guard board.layout.pinCentre(pixel, on: placement) != nil else { return miss }
        let pick = Pick(pixel: pixel, image: placement.panel.image, size: placement.panel.size)
        held = Press(start: point, layout: board.layout, pick: pick)
        return nil
    }

    /// A drag stays cancelled even when the pointer comes back.
    public mutating func drag(to point: ViewPoint) {
        guard let held else { return }
        if hypot(point.x - held.start.x, point.y - held.start.y) >= BoardSelection.dragDistance {
            self.held = nil
        }
    }

    /// Check each drawn frame, including frames with a stationary pointer.
    public mutating func follow(_ board: DrawnBoard) {
        guard let held else { return }
        if !board.layout.showsPicture(panel, as: held.layout) { self.held = nil }
    }

    public mutating func release(at point: ViewPoint, in board: DrawnBoard) -> Pick? {
        defer { held = nil }
        drag(to: point)
        follow(board)
        guard let held, hitsPicture(at: point, in: board) else { return nil }
        return held.pick
    }
}

/// The two pixel coordinates exactly as typed.
public struct PinEntry: Equatable, Sendable {
    public var x: String
    public var y: String

    public init(x: String, y: String) {
        self.x = x
        self.y = y
    }

    public init(_ pixel: CommentPixel) {
        self.init(x: String(pixel.x), y: String(pixel.y))
    }

    /// The first field to correct and its last allowed pixel.
    public enum Failure: Error, Equatable, Sendable {
        case x(Int), y(Int)

        public var message: String {
            switch self {
            case .x(let last): "X must be a whole number from 0 to \(last)."
            case .y(let last): "Y must be a whole number from 0 to \(last)."
            }
        }
    }

    public func pixel(in size: PixelSize) throws(Failure) -> CommentPixel {
        func coordinate(_ text: String, below limit: Int) -> Int? {
            guard text.utf8.allSatisfy({ (48...57).contains($0) }),
                  let value = Int(text), value < limit else { return nil }
            return value
        }
        guard let column = coordinate(x, below: size.width) else { throw .x(size.width - 1) }
        guard let row = coordinate(y, below: size.height) else { throw .y(size.height - 1) }
        return CommentPixel(x: column, y: row)
    }
}

private extension Viewport {
    var pinArea: ViewRect {
        ViewRect(x: coveredLeft, y: coveredTop, width: size.width - coveredLeft, height: size.height - coveredTop)
    }
}

extension BoardLayout {
    /// Where the middle of a pixel of a picture lies on the sheet. Nil for one that is cropped away or covered.
    func pinCentre(_ pixel: CommentPixel, on placement: Placement) -> ScenePoint? {
        let crop = placement.mapping.visibleSource
        guard (crop.x..<(crop.x + crop.width)).contains(pixel.x),
              (crop.y..<(crop.y + crop.height)).contains(pixel.y),
              let centre = MarkPoint(x: Double(pixel.x) + 0.5, y: Double(pixel.y) + 0.5),
              let scene = placement.mapping.scenePoint(for: centre) else { return nil }
        if hasPictureEdits, exposure[placement.panel.id]?.image.contains(scene) != true { return nil }
        return scene
    }
}

extension DrawnBoard {
    /// The room around `pixel` of the picture `panel` that its pin has whichever way it leans, in sight or not. Nil when the
    /// pixel is cropped away, covered or missing.
    public func pinRoom(at pixel: CommentPixel, on panel: PanelID) -> ViewRect? {
        guard let placement = layout.placements.first(where: { $0.panel.id == panel }) else { return nil }
        guard let centre = layout.pinCentre(pixel, on: placement) else { return nil }
        let tip = viewPoint(of: centre)
        return ViewRect(x: tip.x - PinBadge.height, y: tip.y - PinBadge.height, width: 2 * PinBadge.height, height: 2 * PinBadge.height)
    }
}

/// A numbered bubble in view points. Only the corner at the tip is square.
public struct PinBadge: Sendable {
    fileprivate static let height = 22.0
    public let number: Int64
    public let tip: ViewPoint
    public let frame: ViewRect
    public var leansLeft: Bool { frame.x < tip.x }
    public var leansDown: Bool { frame.y == tip.y }

    /// Use the placement from this frame. A tip outside the uncovered view has no button.
    public init?(number: Int64, at pixel: CommentPixel, on placement: BoardLayout.Placement, in board: DrawnBoard) {
        guard let centre = board.layout.pinCentre(pixel, on: placement) else { return nil }
        let tip = board.viewPoint(of: centre)
        let area = board.viewport.pinArea
        guard area.contains(tip) else { return nil }
        let width = max(22, Double(String(number).count) * 8 + 6)
        let height = Self.height
        let left = tip.x - area.x, right = area.maxX - tip.x
        let up = tip.y - area.y, down = area.maxY - tip.y
        self.number = number
        self.tip = tip
        frame = ViewRect(x: right < width && left > right ? tip.x - width : tip.x,
                         y: up < height && down > up ? tip.y : tip.y - height,
                         width: width, height: height)
    }

    private func contains(_ point: ViewPoint) -> Bool {
        let x = leansLeft ? tip.x - point.x : point.x - tip.x
        let y = leansDown ? point.y - tip.y : tip.y - point.y
        guard x >= 0, x <= frame.width, y >= 0, y <= frame.height else { return false }
        let radius = frame.height / 2
        if x <= radius && y <= radius { return true }
        let dx = max(0, radius - x, x - (frame.width - radius))
        return hypot(dx, y - radius) <= radius
    }

    /// The chosen pin is on top. The other pins are stacked by number.
    public static func hit(_ point: ViewPoint, in pins: some Sequence<PinBadge>, chosen: Int64? = nil) -> Int64? {
        var highest: Int64?
        for pin in pins where pin.contains(point) {
            if pin.number == chosen { return pin.number }
            highest = max(highest ?? pin.number, pin.number)
        }
        return highest
    }
}
