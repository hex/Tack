import Synchronization

/// A point on the board in sheet pixels. Y grows downward.
public struct ScenePoint: Hashable, Sendable {
    public var x: Double
    public var y: Double

    public init(x: Double, y: Double) {
        self.x = x
        self.y = y
    }
}

public struct SceneSize: Hashable, Sendable {
    public var width: Double
    public var height: Double

    public init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }
}

public struct SceneRect: Hashable, Sendable {
    public var origin: ScenePoint
    public var size: SceneSize

    public init(x: Double, y: Double, width: Double, height: Double) {
        origin = ScenePoint(x: x, y: y)
        size = SceneSize(width: width, height: height)
    }

    public var minX: Double { origin.x }
    public var minY: Double { origin.y }
    public var maxX: Double { origin.x + size.width }
    public var maxY: Double { origin.y + size.height }
}

/// Where every panel of some rounds sits, derived from the rounds alone, and how large the sheet they are on is.
///
/// Each round is a grid of uniform cells: as wide as its widest panel, as tall as the label band
/// plus its tallest panel. A placed picture keeps its cell vacant and carries its band with it.
/// Cells and rounds are `gap` apart; rounds stack top to bottom in the order given.
public struct BoardLayout: Sendable {
    public static let gap = 80

    public struct Placement: Sendable {
        public let panel: Panel
        public let roundID: RoundID
        public let row: Int
        public let column: Int
        public let slot: SceneRect
        public let imageFrame: SceneRect
        public let labelFrame: SceneRect
        /// The original pixel edges and where they land on the sheet.
        public let mapping: TransformedPlace

        public var scaleX: Double { imageFrame.size.width / Double(panel.transform.oriented.width) }
        public var scaleY: Double { imageFrame.size.height / Double(panel.transform.oriented.height) }

        /// The same picture, showing the same part of its original the same way round, at the same image and band edges.
        /// Which file it is read from does not count.
        public func liesAs(_ other: Placement) -> Bool {
            panel.id == other.panel.id && mapping == other.mapping && labelFrame == other.labelFrame
        }

        package var nativeSize: SceneSize {
            SceneSize(width: Double(panel.size.width), height: Double(panel.size.height))
        }

        package var nativeCrop: SceneRect {
            let crop = mapping.visibleSource
            return SceneRect(x: Double(crop.x), y: Double(crop.y), width: Double(crop.width), height: Double(crop.height))
        }

        /// Native drawing edges include the far side of the crop.
        public func containsNativeEdge(_ point: MarkPoint) -> Bool {
            let crop = mapping.visibleSource
            return point.x >= Double(crop.x) && point.x <= Double(crop.x + crop.width)
                && point.y >= Double(crop.y) && point.y <= Double(crop.y + crop.height)
        }
    }

    /// The pictures of the sheet, each with where it lies. What a layout has of them besides that is kept once for all the layouts
    /// `replacing` makes of it.
    public struct Placements: RandomAccessCollection, Sendable {
        fileprivate let pictures: Pictures
        /// The pictures that show or lie otherwise than `pictures` has them, by their number.
        fileprivate let replaced: [Int: Panel]
        fileprivate let places: [SheetGeometry.Place]

        public var startIndex: Int { 0 }
        public var endIndex: Int { places.count }

        public subscript(number: Int) -> Placement {
            let place = places[number], panel = panel(at: number)
            return Placement(
                panel: panel, roundID: pictures.rounds[place.round].id, row: place.row, column: place.column, slot: place.slot,
                imageFrame: place.imageFrame, labelFrame: place.labelFrame,
                mapping: TransformedPlace(checked: panel.transform, frame: place.imageFrame))
        }

        fileprivate func panel(at number: Int) -> Panel { replaced[number] ?? pictures.panels[number] }

        /// Reading a frame alone costs no more than that, on a sheet of many pictures too.
        package func imageFrame(at number: Int) -> SceneRect { places[number].imageFrame }
        package func labelFrame(at number: Int) -> SceneRect { places[number].labelFrame }
        package func isPlaced(at number: Int) -> Bool {
            if let panel = replaced[number] { panel.position != nil } else { pictures.shapes[number].position != nil }
        }

        /// The picture of this id has this number; nil when the sheet does not have it.
        package func number(of picture: PanelID) -> Int? { pictures.numbers[picture] }
        package subscript(picture picture: PanelID) -> Placement? { number(of: picture).map { self[$0] } }

        /// Whether the pictures are those of `other`, in the same order.
        package func arePictures(of other: Placements) -> Bool {
            pictures === other.pictures || elementsEqual(other) { $0.panel.id == $1.panel.id }
        }

        /// Whether every band and image has the edges the one of its number has in `other`.
        fileprivate func haveFrames(of other: Placements) -> Bool {
            places.count == other.places.count && places.indices.allSatisfy {
                places[$0].imageFrame == other.places[$0].imageFrame && places[$0].labelFrame == other.places[$0].labelFrame
            }
        }
    }

    /// The pictures of some rounds, before any of them is replaced.
    fileprivate final class Pictures: Sendable {
        let panels: [Panel]
        let rounds: [Round]
        let shapes: [SheetGeometry.Picture]
        let cells: [SheetGeometry.Round]
        /// How many are placed or show otherwise than their image is stored.
        let edits: Int
        private let index = Mutex<[PanelID: Int]?>(nil)

        init(of rounds: [Round]) {
            self.rounds = rounds
            panels = rounds.flatMap(\.panels)
            shapes = panels.map(\.shape)
            cells = rounds.map { SheetGeometry.Round(columns: $0.columns.value, count: $0.panels.count) }
            edits = panels.count { $0.isEdited }
        }

        var numbers: [PanelID: Int] {
            index.withLock { made in
                if let made { return made }
                let numbers = Dictionary(panels.enumerated().map { ($1.id, $0) }) { first, _ in first }
                made = numbers
                return numbers
            }
        }
    }

    public struct RoundLayout: Sendable {
        public let id: RoundID
        /// From one cell's top left to the next one's, across and down.
        public let cellPitch: SceneSize
    }

    /// In the rounds' order: round by round, each round's panels in order.
    public let placements: Placements
    public let rounds: [RoundLayout]
    /// The smallest rectangle from the origin that holds every label band and image and is of the least size given:
    /// empty when there are no rounds and none is.
    public let bounds: SceneRect

    /// Whether the sheet has no size: there is nothing of it to see, and no place on it for a mark.
    public var isEmpty: Bool { bounds.size.width == 0 || bounds.size.height == 0 }

    /// clamp(cell width / 12, 48, 200), rounded to the nearest whole pixel.
    public static func labelBandHeight(cellWidth: Int) -> Int {
        Int(min(max(Double(cellWidth) / 12, 48), 200).rounded())
    }

    /// Lays out the rounds of `sheet` within the size it has at least.
    public init(_ sheet: BoardSheet) {
        self.init(rounds: sheet.rounds, atLeast: sheet.minimumSize)
    }

    /// Lays out rounds known to fit on the sheet. The minimum size moves no picture.
    public init(rounds: [Round], atLeast size: SheetSize = .zero) {
        try! self.init(checking: rounds, atLeast: size)
    }

    /// Checks the picture edges and the room each round leaves for the next one.
    public init(checking rounds: [Round], atLeast size: SheetSize = .zero) throws(SheetFrames.Refusal) {
        try self.init(Pictures(of: rounds), replaced: [:], atLeast: size, rounds: [])
    }

    /// The same rounds with `panels` in the place of the pictures of those ids, which this has: what `init(checking:atLeast:)` makes of
    /// them, without going through what stays the same. An id or an image is not to change.
    package func replacing(_ panels: [Panel], atLeast size: SheetSize) throws(SheetFrames.Refusal) -> BoardLayout {
        var replaced = placements.replaced
        for panel in panels {
            guard let number = placements.number(of: panel.id) else { preconditionFailure("\(panel.id) is not on the sheet") }
            replaced[number] = panel
        }
        return try BoardLayout(placements.pictures, replaced: replaced, atLeast: size, rounds: rounds)
    }

    /// `rounds` are those of a layout of the same pictures, which stay when the cells are as large.
    private init(
        _ pictures: Pictures, replaced: [Int: Panel], atLeast size: SheetSize, rounds: [RoundLayout]
    ) throws(SheetFrames.Refusal) {
        var shapes = pictures.shapes, edits = pictures.edits
        for (number, panel) in replaced {
            shapes[number] = panel.shape
            edits += (panel.isEdited ? 1 : 0) - (pictures.panels[number].isEdited ? 1 : 0)
        }
        let geometry: SheetGeometry
        do throws(SheetGeometry.Refusal) {
            geometry = try SheetGeometry(of: shapes, in: pictures.cells, atLeast: size)
        } catch { throw SheetFrames.Refusal(error) { pictures.panels[$0].id } }
        placements = Placements(pictures: pictures, replaced: replaced, places: geometry.places)
        let pitches = geometry.pitches
        self.rounds = rounds.count == pitches.count && pitches.indices.allSatisfy({ rounds[$0].cellPitch == pitches[$0] })
            ? rounds : zip(pictures.rounds, pitches).map { RoundLayout(id: $0.0.id, cellPitch: $0.1) }
        hasPictureEdits = edits > 0
        bounds = geometry.bounds
    }

    /// Whether a picture can cover another or show a different part of its original.
    package let hasPictureEdits: Bool

    /// Copies of the same layout share its immutable geometry and visibility cache.
    package func sharesGeometry(with other: BoardLayout) -> Bool {
        visibility === other.visibility
    }

    /// Whether every band and image has the same edges as in `other`. Which pictures they are of does not count.
    package func hasFrames(of other: BoardLayout) -> Bool { bounds == other.bounds && placements.haveFrames(of: other.placements) }

    /// Grid pictures first, then placed pictures, each group in reading order.
    public var paintOrder: [SheetFrames.Frame] {
        let numbers = placements.indices.filter { !placements.isPlaced(at: $0) } + placements.indices.filter(placements.isPlaced)
        return numbers.map {
            SheetFrames.Frame(id: placements.panel(at: $0).id, label: placements.labelFrame(at: $0), image: placements.imageFrame(at: $0))
        }
    }

    /// Parts of this image covered by later pictures or their bands. A pointer sample only needs this one image.
    package func covers(of picture: Placement) -> Set<SceneRect> {
        let image = picture.imageFrame
        var covers = Set<SceneRect>()
        for frame in paintOrder.reversed() {
            if frame.id == picture.panel.id { break }
            let left = max(image.minX, frame.imageFrame.minX), top = max(image.minY, frame.labelFrame.minY)
            let right = min(image.maxX, frame.imageFrame.maxX), bottom = min(image.maxY, frame.imageFrame.maxY)
            if left < right, top < bottom {
                covers.insert(SceneRect(x: left, y: top, width: right - left, height: bottom - top))
            }
        }
        return covers
    }

    /// Tiles and presses on one immutable layout share the same visibility calculation.
    private final class Visibility: Sendable {
        let regions = Mutex<[PanelID: ExposedRegion.Picture]?>(nil)
    }

    private let visibility = Visibility()

    /// The parts of each picture and band left visible by those in front of it.
    public var exposure: [PanelID: ExposedRegion.Picture] {
        visibility.regions.withLock { cached in
            if let cached { return cached }
            let result = ExposedRegion.visible(in: paintOrder)
            cached = result
            return result
        }
    }

    static func frames(for rounds: [Round], atLeast size: SheetSize = .zero) throws(SheetFrames.Refusal) -> SheetFrames {
        let rows = rounds.map { round in
            SheetFrames.Round(columns: round.columns, pictures: round.panels.map { panel in
                SheetFrames.Picture(id: panel.id, image: panel.transform.displayed,
                                    position: panel.position)
            })
        }
        return try SheetFrames(rounds: rows, atLeast: size)
    }
}

extension BoardSheet {
    /// A placed picture can leave too little room for a later round, even when it fits by itself.
    func checkLayout(source: String, at path: String) throws(TackError) -> Void {
        guard rounds.contains(where: { $0.panels.contains { $0.position != nil || !$0.transform.isIdentity } }) else { return }
        do throws(SheetFrames.Refusal) {
            _ = try BoardLayout.frames(for: rounds)
        } catch {
            throw .invalidTransform(source: source, at: path, problem: error.message)
        }
    }
}

extension Panel {
    fileprivate var shape: SheetGeometry.Picture { SheetGeometry.Picture(image: transform.displayed, position: position) }

    /// Whether it is placed, or shows otherwise than its image is stored.
    fileprivate var isEdited: Bool { position != nil || !transform.isIdentity }
}
