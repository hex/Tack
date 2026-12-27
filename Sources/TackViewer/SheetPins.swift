import TackCore

/// The pins of the comments on one sheet. Each goes with its image alone, so it shows also while the label over that is out of
/// sight.
public struct SheetPins: Sendable {
    /// `index` is where the picture is among those of the sheet, which saves looking for it in each frame.
    private let pictures: [(index: Int, panel: Panel, pins: [CommentList.Badge])]

    /// The pins among `groups`, on a sheet laid out as `layout`.
    public init(_ groups: [PanelID: CommentList.Badges], layout: BoardLayout) {
        pictures = layout.placements.enumerated().compactMap { index, placement in
            let pins = groups[placement.panel.id]?.items.filter(\.isPin) ?? []
            return pins.isEmpty ? nil : (index, placement.panel, pins)
        }
    }

    /// In number order across the pictures, so that the highest can lie in front.
    public var badges: [CommentList.Badge] { pictures.flatMap(\.pins).sorted { $0.number < $1.number } }

    /// Adds to `shown` each pin whose pixel `drawn` shows where nothing covers the view.
    public func put(on drawn: DrawnBoard, into shown: inout [PinBadge]) {
        let visible = drawn.projection.visibleRect(in: drawn.viewport), placements = drawn.layout.placements
        for (index, panel, pins) in pictures {
            let placement = placements.indices.contains(index) && placements[index].panel.id == panel.id
                ? placements[index] : placements.first { $0.panel.id == panel.id }
            guard let placement, placement.panel.image == panel.image, placement.panel.size == panel.size,
                  overlaps(placement.imageFrame, visible) else { continue }
            for pin in pins {
                guard let pixel = pin.at, let badge = PinBadge(number: pin.number, at: pixel, on: placement, in: drawn) else { continue }
                shown.append(badge)
            }
        }
    }
}
