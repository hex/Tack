/// A picture's visible source pixels and how they face and fit on the sheet.
public struct PictureTransform: Hashable, Sendable {
    public struct Crop: Hashable, Sendable {
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    public enum Refusal: Error, Equatable, Sendable {
        case crop(PixelSize), quarterTurns, scale, frame

        public var field: String {
            switch self {
            case .crop: "crop"
            case .quarterTurns: "quarterTurns"
            case .scale: "scale"
            case .frame: "position"
            }
        }

        public var limit: String {
            switch self {
            case .crop(let size): "The crop must fit inside \(size.width) × \(size.height) pixels."
            case .quarterTurns: "A picture can have 0 to 3 quarter turns."
            case .scale: "Each displayed side must round to between 1 and \(PictureTransform.maxSide) pixels."
            case .frame: "Each image edge must be between 0 and \(SheetSize.maxSide) sheet pixels."
            }
        }

        public var remedy: String {
            switch self {
            case .crop: "Choose whole pixel edges with at least one pixel across and down."
            case .quarterTurns: "Enter a whole number from 0 to 3."
            case .scale: "Enter a positive, finite scale that fits both sides."
            case .frame: "Move the picture to a whole pixel inside the sheet."
            }
        }

        public var message: String { "\(limit) \(remedy)" }
    }

    public static let maxSide = 65536
    public let source: PixelSize
    public let crop: Crop
    public private(set) var flipX: Bool
    public private(set) var flipY: Bool
    public private(set) var quarterTurns: Int
    public let scale: Double
    public private(set) var displayed: SheetSize

    public var storedCrop: Crop? {
        crop.width == source.width && crop.height == source.height ? nil : crop
    }

    public var isIdentity: Bool {
        storedCrop == nil && !flipX && !flipY && quarterTurns == 0 && scale == 1
    }

    /// The dimensions of a picture PNG, before display scaling.
    public var oriented: PixelSize {
        quarterTurns.isMultiple(of: 2)
            ? PixelSize(width: crop.width, height: crop.height)!
            : PixelSize(width: crop.height, height: crop.width)!
    }

    public init(
        source: PixelSize, crop: Crop? = nil, flipX: Bool = false, flipY: Bool = false,
        quarterTurns: Int = 0, scale: Double = 1
    ) throws(Refusal) {
        let area = crop ?? Crop(x: 0, y: 0, width: source.width, height: source.height)
        guard area.x >= 0, area.y >= 0, area.width > 0, area.height > 0,
              area.width <= source.width - area.x, area.height <= source.height - area.y else { throw .crop(source) }
        guard (0...3).contains(quarterTurns) else { throw .quarterTurns }
        // Even a single source pixel is too wide above this bound. Both products are below 2^31.
        guard scale > 0, scale < Double(Self.maxSide) + 0.5 else { throw .scale }
        let width = (Double(area.width) * scale).rounded(.toNearestOrAwayFromZero)
        let height = (Double(area.height) * scale).rounded(.toNearestOrAwayFromZero)
        guard (1...Double(Self.maxSide)).contains(width), (1...Double(Self.maxSide)).contains(height) else { throw .scale }
        self.source = source
        self.crop = area
        self.flipX = flipX
        self.flipY = flipY
        self.quarterTurns = quarterTurns
        self.scale = scale
        displayed = quarterTurns.isMultiple(of: 2)
            ? SheetSize(width: Int(width), height: Int(height))!
            : SheetSize(width: Int(height), height: Int(width))!
    }

    public func turnedRight() -> Self {
        var result = self
        result.quarterTurns = (quarterTurns + 1) % 4
        result.displayed = SheetSize(width: displayed.height, height: displayed.width)!
        return result
    }

    public func mirroredHorizontally() -> Self {
        var result = self
        if quarterTurns.isMultiple(of: 2) { result.flipX.toggle() } else { result.flipY.toggle() }
        return result
    }

    public func mirroredVertically() -> Self {
        var result = self
        if quarterTurns.isMultiple(of: 2) { result.flipY.toggle() } else { result.flipX.toggle() }
        return result
    }

    public func cropped(to area: Crop) throws(Refusal) -> Self {
        try Self(source: source, crop: area, flipX: flipX, flipY: flipY, quarterTurns: quarterTurns, scale: scale)
    }

    public func scaled(to factor: Double) throws(Refusal) -> Self {
        try Self(source: source, crop: crop, flipX: flipX, flipY: flipY, quarterTurns: quarterTurns, scale: factor)
    }

    public enum Side: Sendable { case width, height }

    public func matching(_ side: Side, of lead: Self) throws(Refusal) -> Self {
        let desired = side == .width ? lead.displayed.width : lead.displayed.height
        if desired == (side == .width ? displayed.width : displayed.height) { return self }
        return try scaled(to: Double(desired) / Double(side == .width ? oriented.width : oriented.height))
    }

    public func reset() -> Self {
        // Every source size fits at unit scale.
        try! Self(source: source)
    }

    public enum Edge: Int, Sendable {
        case left, top, right, bottom
    }

    /// Which source edge lies at a given side of the displayed picture.
    public func nativeEdge(for edge: Edge) -> Edge {
        let unturned = Edge(rawValue: (edge.rawValue + 4 - quarterTurns) % 4)!
        switch unturned {
        case .left: return flipX ? .right : .left
        case .right: return flipX ? .left : .right
        case .top: return flipY ? .bottom : .top
        case .bottom: return flipY ? .top : .bottom
        }
    }
}
