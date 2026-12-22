/// A point in the board's view, in points: x grows right and y grows down from the view's top-left
/// corner. Scene points (board pixels) and device points (drawable pixels) are separate types.
public struct ViewPoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// How far a gesture moved, in points: dx right, dy down.
public struct ViewVector: Hashable, Sendable {
    public var dx: Double
    public var dy: Double

    public init(dx: Double, dy: Double) {
        self.dx = dx
        self.dy = dy
    }
}

/// How far to move across the board, in scene pixels: dx right, dy down.
public struct SceneVector: Hashable, Sendable {
    public var dx: Double
    public var dy: Double

    public init(dx: Double, dy: Double) {
        self.dx = dx
        self.dy = dy
    }
}

public struct ViewSize: Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

/// A point on the drawable, in device pixels: x grows right and y grows down from its top-left corner.
public struct DevicePoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

/// A rectangle on the drawable, in device pixels.
public struct DeviceRect: Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

/// The view a board is drawn in: its size in points and the device pixels per point of its screen.
public struct Viewport: Hashable, Sendable {
    public let size: ViewSize
    public let backingScale: Double

    public init(size: ViewSize, backingScale: Double) {
        precondition(backingScale > 0, "a screen has at least one device pixel per point, got \(backingScale)")
        self.size = size
        self.backingScale = backingScale
    }

    public var deviceWidth: Double { size.width * backingScale }
    public var deviceHeight: Double { size.height * backingScale }

    public var center: ViewPoint { ViewPoint(x: size.width / 2, y: size.height / 2) }

    func devicePoint(_ point: ViewPoint) -> DevicePoint {
        DevicePoint(x: point.x * backingScale, y: point.y * backingScale)
    }
}
