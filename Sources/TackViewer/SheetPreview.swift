import CoreGraphics
import Foundation
import TackCore

/// What a small picture of a sheet is drawn from: the whole sheet, each panel in its place and the room of the labels left
/// empty.
public struct SheetPreview: Sendable {
    /// The size of the picture in a sheet's tab, in points.
    public static let size = CGSize(width: 46, height: 28)
    /// How many pixels a picture has for each point.
    public static let pixelsPerPoint = 2
    /// The most images read for one picture.
    public static let mostImages = 32

    public struct Place: Equatable, Sendable {
        public let image: ImageRef
        /// In points from the picture's top left corner, y growing downward.
        public let frame: CGRect
        /// Paint this band even if the picture has no label.
        public let band: CGRect
        public let transform: PictureTransform
        public var key: PictureSource { PictureSource(image: image, crop: transform.storedCrop) }

        /// Draw once per place, back to front, in a transparent preview whose point coordinates grow upward.
        /// The image is the isolated crop in native orientation. A missing read leaves a plain rectangle.
        public func draw(_ pixels: CGImage?, in context: CGContext, height: CGFloat) -> Void {
            func upright(_ rect: CGRect) -> CGRect {
                CGRect(x: rect.minX, y: height - rect.maxY, width: rect.width, height: rect.height)
            }
            context.saveGState()
            defer { context.restoreGState() }
            context.clear(upright(band))
            let box = upright(frame)
            context.setBlendMode(.copy)
            guard let pixels else {
                context.setFillColor(red: 1, green: 1, blue: 1, alpha: 0.3)
                context.fill(box)
                return
            }
            SheetPreview.draw(pixels, as: transform, in: box, of: context)
        }
    }

    /// What an image is read from.
    public enum Source: Equatable, Sendable {
        /// Its thumbnail, which has the pixels its places in the picture need.
        case thumbnail
        /// The stored image cropped before reducing its longest side to this many pixels.
        case stored(longestSide: Int)
    }

    /// `pixels`, the part of an image that a panel shows, as it is stored, turned and mirrored as `transform` has it.
    public static func upright(_ pixels: CGImage, as transform: PictureTransform) -> CGImage? {
        guard transform.quarterTurns != 0 || transform.flipX || transform.flipY else { return pixels }
        let isOnItsSide = !transform.quarterTurns.isMultiple(of: 2)
        let size = isOnItsSide ? CGSize(width: pixels.height, height: pixels.width) : CGSize(width: pixels.width, height: pixels.height)
        guard let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        draw(pixels, as: transform, in: CGRect(origin: .zero, size: size), of: context)
        return context.makeImage()
    }

    /// Draws `pixels` in `box` of `context`, whose coordinates grow upward, turned and mirrored as `transform` has it.
    private static func draw(_ pixels: CGImage, as transform: PictureTransform, in box: CGRect, of context: CGContext) {
        context.translateBy(x: box.midX, y: box.midY)
        let odd = !transform.quarterTurns.isMultiple(of: 2)
        let width = odd ? box.height : box.width
        let nativeHeight = odd ? box.width : box.height
        context.rotate(by: -CGFloat(transform.quarterTurns) * .pi / 2)
        context.scaleBy(x: transform.flipX ? -1 : 1, y: transform.flipY ? -1 : 1)
        context.draw(pixels, in: CGRect(x: -width / 2, y: -nativeHeight / 2, width: width, height: nativeHeight))
    }

    /// Back to front, grid first. A panel whose image is not read is a plain rectangle.
    public let places: [Place]
    /// The panels to read the images of, one for each source crop, the one largest in the picture first. Panels as large as each
    /// other are in the board's order.
    public let toRead: [Panel]

    /// Lays `rounds` out as their sheet is, as large as a picture of `size` points has room for and in its middle.
    public init(of rounds: [Round], size: CGSize = Self.size) {
        guard !rounds.isEmpty else {
            places = []
            toRead = []
            return
        }
        let layout = BoardLayout(rounds: rounds)
        // The least room between the panels and the picture's edges: 2 points in a tab, and more in a larger picture.
        let margin = min(size.height / 14, 8)
        let room = CGRect(origin: .zero, size: size).insetBy(dx: margin, dy: margin)
        let sheet = layout.bounds.size
        let scale = min(room.width / sheet.width, room.height / sheet.height)
        let (left, top) = (room.midX - sheet.width * scale / 2, room.midY - sheet.height * scale / 2)
        func rect(_ frame: SceneRect) -> CGRect {
            CGRect(x: left + frame.minX * scale, y: top + frame.minY * scale,
                   width: frame.size.width * scale, height: frame.size.height * scale)
        }
        let grid = layout.placements.filter { $0.panel.position == nil }
        let placed = layout.placements.filter { $0.panel.position != nil }
        places = (grid + placed).map {
            Place(image: $0.panel.image, frame: rect($0.imageFrame), band: rect($0.labelFrame), transform: $0.panel.transform)
        }
        func area(_ panel: Panel) -> Int { panel.transform.displayed.width * panel.transform.displayed.height }
        let largestFirst = layout.placements.map(\.panel).enumerated().sorted {
            let (first, second) = (area($0.element), area($1.element))
            return first == second ? $0.offset < $1.offset : first > second
        }
        var seen: Set<PictureSource> = []
        toRead = Array(largestFirst.map(\.element).filter { seen.insert(PictureSource($0)).inserted }.prefix(Self.mostImages))
    }

    /// What the image of `panel`, one of those to read, is read from: its thumbnail while that has as many pixels as the
    /// largest place of the image in the picture, or as the image itself.
    public func source(of panel: Panel) -> Source {
        let key = PictureSource(panel)
        let longest = places.filter { $0.key == key }.map { max($0.frame.width, $0.frame.height) }.max() ?? 0
        let crop = panel.transform.crop
        let needed = min(max(1, Int((longest * Double(Self.pixelsPerPoint)).rounded())), max(crop.width, crop.height))
        if key.crop != nil { return .stored(longestSide: needed) }
        return needed > ThumbnailFile.longestSide ? .stored(longestSide: needed) : .thumbnail
    }
}

/// What of a sheet its picture shows: the images, where its rounds place them. No label and no id is part of it.
private struct PicturedRounds: Equatable, Sendable {
    private struct PicturedRound: Equatable, Sendable {
        let columns: ColumnCount
        let images: [ImageRef]
        let transforms: [PictureTransform]
        let positions: [SheetPosition?]
    }

    private let rounds: [PicturedRound]

    init(_ rounds: [Round]) {
        self.rounds = rounds.map {
            PicturedRound(columns: $0.columns, images: $0.panels.map(\.image),
                          transforms: $0.panels.map(\.transform), positions: $0.panels.map(\.position))
        }
    }

    /// Whether these are `other` with nothing taken away or moved: others at most were added below.
    func goOn(from other: PicturedRounds) -> Bool { rounds.starts(with: other.rounds) }
}

/// The small pictures of a board's sheets, and which of them to draw next. A picture is of the panels alone: a mark, a
/// name, a label and the sheet shown change none. While images are added to its sheet, and while it is of another size than the
/// one wanted now, a picture stays until the next is drawn. It goes at once when one of the panels it shows is taken away or
/// moved, and none that was being drawn then is shown, also when the panels are back. None of another board's is ever shown.
public struct SheetPreviews<Picture: Sendable>: Sendable {
    /// A picture to draw.
    public struct Request: Sendable {
        public let sheet: SheetID
        public let rounds: [Round]
        /// In points.
        public let size: CGSize
        /// The board to read the images of.
        public let folder: BoardFolder
        fileprivate let folderID: FileID
        fileprivate let losses: Int
    }

    private struct Drawn: Sendable {
        let picture: Picture
        let rounds: PicturedRounds
        let size: CGSize
    }

    private var board: BoardSnapshot?
    private var drawn: [SheetID: Drawn] = [:]
    /// How many times panels of each sheet were taken away or moved.
    private var losses: [SheetID: Int] = [:]

    public init() {}

    /// The window shows `snapshot` now. A board in another folder starts over.
    public mutating func read(_ snapshot: BoardSnapshot) {
        let before = board
        board = snapshot
        guard let before, before.folderID == snapshot.folderID else {
            drawn = [:]
            return
        }
        guard before.board.revision != snapshot.board.revision else { return }
        for sheet in before.board.sheets {
            let now = rounds(of: sheet.id).map(PicturedRounds.init)
            if now?.goOn(from: PicturedRounds(sheet.rounds)) != true { losses[sheet.id, default: 0] += 1 }
            if let drawn = drawn[sheet.id], now?.goOn(from: drawn.rounds) != true { self.drawn[sheet.id] = nil }
        }
    }

    /// The last picture drawn of `sheet`; nil when there is none.
    public func picture(of sheet: SheetID) -> Picture? { drawn[sheet]?.picture }

    /// The picture to draw next: of the first of `sheets` that has none of its panels as they are, `size` points large.
    public func next(among sheets: [SheetID], size: CGSize = SheetPreview.size) -> Request? {
        guard let board else { return nil }
        for id in sheets {
            guard let rounds = rounds(of: id) else { continue }
            if let drawn = drawn[id], drawn.size == size, drawn.rounds == PicturedRounds(rounds) { continue }
            return Request(
                sheet: id, rounds: rounds, size: size, folder: board.folder, folderID: board.folderID, losses: losses[id, default: 0])
        }
        return nil
    }

    /// Takes `picture`, drawn for `request`, unless the sheet has other panels by now, or had since, or the board is another
    /// one.
    public mutating func take(_ picture: Picture, for request: Request) {
        let drawn = PicturedRounds(request.rounds)
        guard board?.folderID == request.folderID, losses[request.sheet, default: 0] == request.losses,
              rounds(of: request.sheet).map(PicturedRounds.init) == drawn
        else { return }
        self.drawn[request.sheet] = Drawn(picture: picture, rounds: drawn, size: request.size)
    }

    private func rounds(of id: SheetID) -> [Round]? { board?.board.sheets.first { $0.id == id }?.rounds }
}
