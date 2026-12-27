import TackCore

/// Arrow-key landings on a sheet with freely placed pictures. Visibility belongs to the displayed frames.
public struct PictureStep: Sendable {
    private struct Centre: Sendable {
        let id: PanelID
        // Twice the centre keeps half pixels exact even at the far edge of the sheet.
        let x: Int
        let y: Int

        init(_ frame: PictureFrame) {
            id = frame.id
            x = frame.edge(.left) + frame.edge(.right)
            y = frame.edge(.top) + frame.edge(.bottom)
        }
    }

    private let centres: [PanelID: Centre]
    private let visible: [Centre]

    /// Pictures in reading order. Placed pictures paint over grid pictures, each group in reading order.
    public init(_ pictures: [PictureFrame]) {
        let order = pictures.filter { !$0.placed } + pictures.filter(\.placed)
        let frames = order.map { picture in
            // PictureFrame already checked this band and image at this origin.
            try! SheetFrames.Frame(id: picture.id, x: picture.origin.x, y: picture.origin.y,
                                   image: picture.image, band: picture.band)
        }
        self.init(pictures, exposure: ExposedRegion.visible(in: frames))
    }

    /// The pictures in reading order and the regions exposed in the same layout.
    public init(_ pictures: [PictureFrame], exposure: [PanelID: ExposedRegion.Picture]) {
        let all = pictures.map(Centre.init)
        centres = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        visible = all.filter { exposure[$0.id]?.image.isHidden == false }
    }

    public func neighbour(of picture: PanelID, toward direction: FlipDirection) -> PanelID? {
        search(from: picture, toward: direction).id
    }

    func search(from picture: PanelID, toward direction: FlipDirection) -> (id: PanelID?, compared: Int) {
        guard let start = centres[picture] else { return (nil, 0) }
        var best: (distance: Int128, side: Int)?
        var landing: PanelID?
        var compared = 0
        for other in visible where other.id != picture {
            compared += 1
            let dx = other.x - start.x, dy = other.y - start.y
            let (forward, side) = switch direction {
            case .left: (-dx, dy)
            case .right: (dx, dy)
            case .up: (-dy, dx)
            case .down: (dy, dx)
            }
            guard forward > 0 else { continue }
            // Each difference fits in 54 bits. The sum of the squares fits in 109.
            let distance = Int128(dx) * Int128(dx) + Int128(dy) * Int128(dy)
            let rank = (distance, abs(side))
            if best == nil || rank < best! {
                best = rank
                landing = other.id
            }
        }
        return (landing, compared)
    }
}
