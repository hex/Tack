/// The top left of a picture's label band, in whole sheet pixels.
public struct SheetPosition: Hashable, Sendable {
    public let x: Int
    public let y: Int

    public enum Axis: String, Sendable {
        case x = "X", y = "Y"

        public var index: Int { self == .x ? 0 : 1 }
    }

    public enum Refusal: Error, Equatable, Sendable {
        case size
        case origin(Axis, minimum: Int = 0, maximum: Int)

        public var limit: Int { SheetSize.maxSide }

        public var remedy: String {
            switch self {
            case .size: "Choose a smaller picture with room for its label band."
            case .origin(let axis, let minimum, let maximum):
                "Enter a whole number from \(minimum) to \(maximum) for \(axis.rawValue)."
            }
        }

        /// A least number above zero is there only with other pictures that go along.
        public var message: String {
            let isOfSeveral = if case .origin(_, let minimum, _) = self { minimum > 0 } else { false }
            return message(ofSeveral: isOfSeveral)
        }

        /// The same for one who knows whether several pictures are to fit.
        public func message(ofSeveral isOfSeveral: Bool) -> String {
            "\(isOfSeveral ? "All the pictures selected" : "The picture and its label band") must fit between 0 and \(limit) on each axis. \(remedy)"
        }
    }

    /// The displayed image and the band above it must both fit on the sheet.
    public init(x: Int, y: Int, image: SheetSize, band: Int) throws(Refusal) {
        guard image.width > 0, image.height > 0, band >= 0, band <= SheetSize.maxSide - image.height else {
            throw .size
        }
        let lastX = SheetSize.maxSide - image.width
        let lastY = SheetSize.maxSide - image.height - band
        guard (0...lastX).contains(x) else { throw .origin(.x, maximum: lastX) }
        guard (0...lastY).contains(y) else { throw .origin(.y, maximum: lastY) }
        self.x = x
        self.y = y
    }

    /// An absolute scene point rounds to the nearest pixel, halves up. Stored coordinates are already whole.
    public init(rounding point: ScenePoint, image: SheetSize, band: Int) throws(Refusal) {
        let x = point.x >= 0 ? Int(exactly: point.x.rounded(.toNearestOrAwayFromZero)) : nil
        let y = point.y >= 0 ? Int(exactly: point.y.rounded(.toNearestOrAwayFromZero)) : nil
        try self.init(x: x ?? -1, y: y ?? -1, image: image, band: band)
    }
}
