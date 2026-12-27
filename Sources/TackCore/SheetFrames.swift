/// Reserved cells and displayed pictures in reading order, measured from the top left of the sheet.
public struct SheetFrames: Sendable {
    public struct Picture: Sendable {
        public let id: PanelID
        public let image: SheetSize
        public let position: SheetPosition?

        public init(id: PanelID, image: SheetSize, position: SheetPosition? = nil) {
            self.id = id
            self.image = image
            self.position = position
        }
    }

    public struct Round: Sendable {
        public let columns: ColumnCount
        public let pictures: [Picture]

        public init(columns: ColumnCount, pictures: [Picture]) {
            self.columns = columns
            self.pictures = pictures
        }
    }

    /// The displayed image and the band touching its top edge, including an unlabelled band.
    public struct Frame: Equatable, Sendable {
        public let id: PanelID
        public let labelFrame: SceneRect
        public let imageFrame: SceneRect

        public init(id: PanelID, x: Int, y: Int, image: SheetSize, band: Int) throws(SheetPosition.Refusal) {
            self.id = id
            (labelFrame, imageFrame) = try SheetGeometry.frames(x: x, y: y, image: image, band: band)
        }

        init(id: PanelID, label: SceneRect, image: SceneRect) {
            self.id = id
            labelFrame = label
            imageFrame = image
        }

        func relative(to origin: ScenePoint) -> Self {
            func shifted(_ rect: SceneRect) -> SceneRect {
                SceneRect(x: rect.minX - origin.x, y: rect.minY - origin.y, width: rect.size.width, height: rect.size.height)
            }
            return Self(id: id, label: shifted(labelFrame), image: shifted(imageFrame))
        }
    }

    public struct Placement: Sendable {
        public let round: Int
        public let row: Int
        public let column: Int
        public let slot: SceneRect
        public let frame: Frame
        public let placed: Bool
    }

    public enum Refusal: Error, Equatable, Sendable {
        case emptyRound
        case limit
        case picture(PanelID, SheetPosition.Refusal)

        public var message: String {
            switch self {
            case .emptyRound: "Add a picture to the empty round or remove the round."
            case .limit: "The sheet must fit within \(SheetSize.maxSide) pixels on each side. Move pictures nearer the top left or reduce their size."
            case .picture(let id, let reason): "Picture \(id). \(reason.message)"
            }
        }
    }

    public let placements: [Placement]
    public let pitches: [SceneSize]
    public let bounds: SceneRect

    /// A free position keeps its cell vacant. Only actual bands and images enlarge the sheet.
    public init(rounds: [Round], atLeast minimum: SheetSize = .zero) throws(Refusal) {
        let pictures = rounds.flatMap(\.pictures)
        let geometry: SheetGeometry
        do throws(SheetGeometry.Refusal) {
            geometry = try SheetGeometry(
                of: pictures.map { SheetGeometry.Picture(image: $0.image, position: $0.position) },
                in: rounds.map { SheetGeometry.Round(columns: $0.columns.value, count: $0.pictures.count) }, atLeast: minimum)
        } catch { throw Refusal(error) { pictures[$0].id } }
        placements = zip(pictures, geometry.places).map { picture, place in
            Placement(round: place.round, row: place.row, column: place.column, slot: place.slot,
                      frame: Frame(id: picture.id, label: place.labelFrame, image: place.imageFrame), placed: picture.position != nil)
        }
        pitches = geometry.pitches
        bounds = geometry.bounds
    }

    /// Grid pictures first, then freely placed pictures. Both keep their reading order.
    public var paintOrder: [Frame] {
        placements.filter { !$0.placed }.map(\.frame) + placements.filter(\.placed).map(\.frame)
    }
}
