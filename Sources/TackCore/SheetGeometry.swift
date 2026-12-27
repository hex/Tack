/// Where the cells and pictures of a sheet lie, by the sizes of the pictures and nothing else of them. A picture has the number it comes
/// at in reading order.
struct SheetGeometry: Sendable {
    struct Picture: Sendable {
        /// The image as it shows.
        let image: SheetSize
        let position: SheetPosition?
    }

    struct Round: Sendable {
        let columns: Int
        let count: Int
    }

    struct Place: Sendable {
        let round: Int
        let row: Int
        let column: Int
        let slot: SceneRect
        let labelFrame: SceneRect
        let imageFrame: SceneRect
    }

    enum Refusal: Error {
        case emptyRound
        case limit
        /// The picture of this number does not fit.
        case picture(Int, SheetPosition.Refusal)
    }

    let places: [Place]
    let pitches: [SceneSize]
    let bounds: SceneRect

    /// The band of a picture whose top left lies there, and the image below it.
    static func frames(
        x: Int, y: Int, image: SheetSize, band: Int
    ) throws(SheetPosition.Refusal) -> (label: SceneRect, image: SceneRect) {
        _ = try SheetPosition(x: x, y: y, image: image, band: band)
        let label = SceneRect(x: Double(x), y: Double(y), width: Double(image.width), height: Double(band))
        return (label, SceneRect(x: Double(x), y: label.maxY, width: Double(image.width), height: Double(image.height)))
    }

    /// Lays out `pictures`, which `rounds` take one after the other.
    init(of pictures: [Picture], in rounds: [Round], atLeast minimum: SheetSize) throws(Refusal) {
        let limit = SheetSize.maxSide
        let gap = BoardLayout.gap
        var places: [Place] = []
        var pitches: [SceneSize] = []
        places.reserveCapacity(pictures.count)
        pitches.reserveCapacity(rounds.count)
        var right = 0, bottom = 0, reservedBottom = 0, first = 0
        for (index, round) in rounds.enumerated() {
            guard round.count > 0 else { throw .emptyRound }
            var width = 0, tallest = 0
            for number in first..<(first + round.count) {
                width = max(width, pictures[number].image.width)
                tallest = max(tallest, pictures[number].image.height)
            }
            let band = BoardLayout.labelBandHeight(cellWidth: width)
            guard width <= limit - gap, tallest <= limit - band - gap else { throw .limit }
            let height = tallest + band
            let across = width + gap, down = height + gap
            pitches.append(SceneSize(width: Double(across), height: Double(down)))

            let previous = max(bottom, reservedBottom)
            guard previous <= limit - gap else { throw .limit }
            let top = index == 0 ? 0 : previous + gap
            guard top <= limit - height else { throw .limit }
            let lastColumn = (limit - width) / across
            let lastRow = (limit - top - height) / down
            for offset in 0..<round.count {
                let picture = pictures[first + offset]
                let row = offset / round.columns, column = offset % round.columns
                guard column <= lastColumn, row <= lastRow else { throw .limit }
                let x = column * across, y = top + row * down
                reservedBottom = y + height
                let frames: (label: SceneRect, image: SceneRect)
                do throws(SheetPosition.Refusal) {
                    frames = try Self.frames(x: picture.position?.x ?? x, y: picture.position?.y ?? y, image: picture.image, band: band)
                } catch {
                    throw .picture(first + offset, error)
                }
                places.append(Place(
                    round: index, row: row, column: column,
                    slot: SceneRect(x: Double(x), y: Double(y), width: Double(width), height: Double(height)),
                    labelFrame: frames.label, imageFrame: frames.image))
                right = max(right, Int(frames.image.maxX))
                bottom = max(bottom, Int(frames.image.maxY))
            }
            first += round.count
        }
        self.places = places
        self.pitches = pitches
        bounds = SceneRect(x: 0, y: 0, width: Double(max(right, minimum.width)), height: Double(max(bottom, minimum.height)))
    }
}

extension SheetFrames.Refusal {
    /// `id` gives the picture of a number.
    init(_ refusal: SheetGeometry.Refusal, id: (Int) -> PanelID) {
        self = switch refusal {
        case .emptyRound: .emptyRound
        case .limit: .limit
        case .picture(let number, let reason): .picture(id(number), reason)
        }
    }
}
