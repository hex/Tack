import TackCore

/// Changes to selected band origins, keyed by picture. An unchanged picture keeps its place on the grid.
public enum PlaceArrange {
    public enum Axis: Sendable { case across, down }

    public enum Refusal: Error, Equatable, Sendable {
        case noLead, tooFew, overlap
        case position(SheetPosition.Refusal)

        public var message: String {
            switch self {
            case .noLead: "Select the picture to line up with."
            case .tooFew: "Select at least three pictures to space them evenly."
            case .overlap: "Move the outer pictures farther apart to leave room for all the pictures."
            case .position(let reason): reason.message
            }
        }
    }

    /// Match the lead's image edge, allowing for different label heights.
    public static func align(
        _ pictures: [PictureFrame], to lead: PanelID, edge: PictureFrame.Edge
    ) throws(Refusal) -> [PanelID: SheetPosition] {
        guard let reference = pictures.first(where: { $0.id == lead }) else { throw .noLead }
        var result: [PanelID: SheetPosition] = [:]
        for picture in pictures {
            let shift = reference.edge(edge) - picture.edge(edge)
            guard shift != 0 else { continue }
            do throws(SheetPosition.Refusal) {
                switch edge {
                case .left, .right: result[picture.id] = try picture.position(dx: shift, dy: 0)
                case .top, .bottom: result[picture.id] = try picture.position(dx: 0, dy: shift)
                }
            } catch { throw .position(error) }
        }
        return result
    }

    /// Keep the first and last image fixed. Equal starts keep reading order.
    public static func distribute(
        _ pictures: [PictureFrame], along axis: Axis
    ) throws(Refusal) -> [PanelID: SheetPosition] {
        guard pictures.count >= 3 else { throw .tooFew }
        let start: PictureFrame.Edge = axis == .across ? .left : .top
        let end: PictureFrame.Edge = axis == .across ? .right : .bottom
        let row = pictures.sorted { $0.edge(start) < $1.edge(start) }
        let first = row[0].edge(start)
        var space = row[row.count - 1].edge(end) - first
        for picture in row {
            let length = picture.edge(end) - picture.edge(start)
            guard space >= length else { throw .overlap }
            space -= length
        }

        var result: [PanelID: SheetPosition] = [:]
        let gaps = Int128(row.count - 1)
        var packed = row[0].edge(end)
        for index in 1..<(row.count - 1) {
            let picture = row[index]
            // Multiply at most 53 bits of free space by at most 63 bits of index. Round the total gap once.
            let offset = Int((Int128(space) * Int128(index) + gaps / 2) / gaps)
            let shift = packed + offset - picture.edge(start)
            packed += picture.edge(end) - picture.edge(start)
            guard shift != 0 else { continue }
            do throws(SheetPosition.Refusal) {
                result[picture.id] = try picture.position(dx: axis == .across ? shift : 0, dy: axis == .down ? shift : 0)
            } catch { throw .position(error) }
        }
        return result
    }
}
