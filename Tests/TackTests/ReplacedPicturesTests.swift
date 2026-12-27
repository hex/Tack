@testable import TackCore
@testable import TackViewer
import Testing

/// What a layout says of its pictures, all of it.
private struct Said: Equatable {
    struct Picture: Equatable {
        let panel: Panel
        let round: RoundID
        let cell: [Int]
        let frames: [SceneRect]
        let mapping: TransformedPlace
    }

    let pictures: [Picture]
    let pitches: [SceneSize]
    let bounds: SceneRect
    let isEdited: Bool
    let paintOrder: [SheetFrames.Frame]
    let exposure: [PanelID: ExposedRegion.Picture]

    init(_ layout: BoardLayout) {
        pictures = layout.placements.map {
            Picture(
                panel: $0.panel, round: $0.roundID, cell: [$0.row, $0.column], frames: [$0.slot, $0.labelFrame, $0.imageFrame],
                mapping: $0.mapping)
        }
        pitches = layout.rounds.map(\.cellPitch)
        bounds = layout.bounds
        isEdited = layout.hasPictureEdits
        paintOrder = layout.paintOrder
        exposure = layout.exposure
    }
}

private func said(_ layout: () throws -> BoardLayout) -> Result<Said, SheetFrames.Refusal> {
    do { return .success(Said(try layout())) } catch { return .failure(error as! SheetFrames.Refusal) }
}

@Test("Pictures replaced in a layout lie as in one made of all the rounds, over several steps and back to their cells, and what does not fit is refused alike")
func replacedPictures() throws -> Void {
    var numbers = Numbers(state: 627)
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "c", count: 64))!, fileExtension: "png")!
    var refused = 0, edited = 0, plain = 0
    for _ in 0..<200 {
        var rounds = (0..<(1 + numbers.below(4))).map { _ in
            Round(id: .generate(), columns: ColumnCount(1 + numbers.below(3))!, panels: (0..<(1 + numbers.below(5))).map { _ in
                Panel(id: .generate(), label: nil, image: image,
                      size: PixelSize(width: 10 + numbers.below(1500), height: 10 + numbers.below(400))!)
            })!
        }
        let floor = SheetSize(width: numbers.below(3000), height: numbers.below(3000))!
        var layout = BoardLayout(rounds: rounds)
        for _ in 0..<4 {
            var changed: [PanelID: Panel] = [:]
            for panel in rounds.flatMap(\.panels) where numbers.chance(30) {
                var next = panel
                if numbers.chance(60) {
                    // Now and then so far out that a round below, or the picture itself, has no room left.
                    let far = numbers.chance(4) ? SheetSize.maxSide - 2500 : 0
                    next = next.placed(at: try? SheetPosition(
                        x: numbers.below(2000), y: far + numbers.below(1500), image: next.transform.displayed, band: 200))
                } else if numbers.chance(50) {
                    next = next.placed(at: nil)
                }
                if numbers.chance(40) {
                    next = next.transformed(by: try PictureTransform(
                        source: next.size, crop: .init(x: 1, y: 2, width: next.size.width - 3, height: next.size.height - 4),
                        flipX: numbers.chance(50), quarterTurns: numbers.below(4), scale: numbers.pick([0.5, 1, 1.75])))
                }
                changed[panel.id] = next
            }
            let next = rounds.map { round in
                Round(id: round.id, columns: round.columns, panels: round.panels.map { changed[$0.id] ?? $0 })!
            }
            let whole = said { try BoardLayout(checking: next, atLeast: floor) }
            #expect(said { try layout.replacing(Array(changed.values), atLeast: floor) } == whole)
            guard case .success(let said) = whole else {
                refused += 1
                continue
            }
            if said.isEdited { edited += 1 } else { plain += 1 }
            // The next step starts from a layout made of all the rounds too, with some of them placed.
            layout = numbers.chance(40) ? try BoardLayout(checking: next) : try layout.replacing(Array(changed.values), atLeast: floor)
            rounds = next
        }
    }
    #expect(refused > 10 && edited > 100 && plain > 10)
}
