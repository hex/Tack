import TackViewer

extension PictureAdjustment {
    /// Those of the Picture menu, in its order.
    static let inMenu: [PictureAdjustment] = [
        .turnRight, .mirrorHorizontally, .mirrorVertically, .match(.width), .match(.height), .reset,
    ]

    var name: String {
        switch self {
        case .turnRight: "Turn Right"
        case .mirrorHorizontally: "Mirror Horizontal"
        case .mirrorVertically: "Mirror Vertical"
        case .match(.width): "Match Width"
        case .match(.height): "Match Height"
        case .reset: "Reset"
        }
    }

    var symbol: String {
        switch self {
        case .turnRight: "rotate.right"
        case .mirrorHorizontally: "arrow.trianglehead.left.and.right.righttriangle.left.righttriangle.right"
        case .mirrorVertically: "arrow.trianglehead.up.and.down.righttriangle.up.righttriangle.down"
        case .match(.width): "arrow.left.and.right.square"
        case .match(.height): "arrow.up.and.down.square"
        case .reset: "arrow.counterclockwise"
        }
    }
}

extension PictureArrangement {
    /// Those of the Picture menu, in its order.
    static let inMenu: [PictureArrangement] = [
        .align(.left), .align(.right), .align(.top), .align(.bottom), .distribute(.across), .distribute(.down),
    ]

    var name: String {
        switch self {
        case .align(.left): "Align Left"
        case .align(.right): "Align Right"
        case .align(.top): "Align Top"
        case .align(.bottom): "Align Bottom"
        case .distribute(.across): "Distribute Horizontally"
        case .distribute(.down): "Distribute Vertically"
        }
    }

    var symbol: String {
        switch self {
        case .align(.left): "align.horizontal.left"
        case .align(.right): "align.horizontal.right"
        case .align(.top): "align.vertical.top"
        case .align(.bottom): "align.vertical.bottom"
        case .distribute(.across): "distribute.horizontal"
        case .distribute(.down): "distribute.vertical"
        }
    }
}
