/// One hand edit of the positions or displays of pictures on a sheet.
public struct PictureChange: Hashable, Sendable {
    public let sheet: SheetID
    private let edits: [PanelID: Edit]
    private let fresh: [PanelID: Dependency]?

    /// The original and the geometry used to decide a gesture. A mirror, a turn or a scale is of the picture alone,
    /// wherever it lies. A crop of a placed picture also depends on its place.
    private struct Dependency: Hashable, Sendable {
        /// Where a picture lies. A snap also depends on the uncovered image.
        struct Spot: Hashable, Sendable {
            let round: RoundID
            let position: SheetPosition?
            let frame: SceneRect
            let slot: SceneRect
            let band: SceneRect
            let exposed: [SceneRect]?
        }

        let image: ImageRef
        let transform: PictureTransform
        /// Nil for a gesture that leaves every picture in its place.
        let spot: Spot?

        init(_ place: BoardLayout.Placement, isPlacing: Bool, exposed: [SceneRect]?) {
            image = place.panel.image
            transform = place.panel.transform
            spot = isPlacing ? Spot(
                round: place.roundID, position: place.panel.position, frame: place.imageFrame, slot: place.slot, band: place.labelFrame,
                exposed: exposed) : nil
        }
    }

    /// Equal fields on the two sides are independent of this edit.
    private struct Edit: Hashable, Sendable {
        let image: ImageRef
        let from: PictureTransform
        let to: PictureTransform
        let start: SheetPosition?
        let end: SheetPosition?

        var reversed: Self { Self(image: image, from: to, to: from, start: end, end: start) }

        func matches(_ panel: Panel) -> Bool {
            let current = panel.transform
            return panel.image == image && current.source == from.source
                && (start == end || panel.position == start)
                && (from.crop == to.crop || current.crop == from.crop)
                && (from.flipX == to.flipX || current.flipX == from.flipX)
                && (from.flipY == to.flipY || current.flipY == from.flipY)
                && (from.quarterTurns == to.quarterTurns || current.quarterTurns == from.quarterTurns)
                && (from.scale == to.scale || current.scale == from.scale)
        }

        func applied(to panel: Panel) -> Panel? {
            guard matches(panel) else { return nil }
            let current = panel.transform
            guard let display = try? PictureTransform(
                source: panel.size, crop: from.crop == to.crop ? current.crop : to.crop,
                flipX: from.flipX == to.flipX ? current.flipX : to.flipX,
                flipY: from.flipY == to.flipY ? current.flipY : to.flipY,
                quarterTurns: from.quarterTurns == to.quarterTurns ? current.quarterTurns : to.quarterTurns,
                scale: from.scale == to.scale ? current.scale : to.scale
            ) else { return nil }
            return panel.transformed(by: display).placed(at: start == end ? panel.position : end)
        }
    }

    /// Capture the sheet the gesture began on. Include unchanged members used in the calculation
    /// and only the targets that supplied a snap. An idle gesture has no change.
    public init?(
        on sheet: BoardSheet, lead: PanelID, members: Set<PanelID> = [],
        positions: [PanelID: SheetPosition] = [:], returningToGrid: Set<PanelID> = [],
        transforms: [PanelID: PictureTransform] = [:], snapTargets: Set<PanelID> = []
    ) {
        let group = members.union([lead]).union(positions.keys).union(returningToGrid).union(transforms.keys)
        guard group.isDisjoint(with: snapTargets), returningToGrid.isDisjoint(with: positions.keys) else { return nil }
        let isPlacing = !(positions.isEmpty && returningToGrid.isEmpty && snapTargets.isEmpty)
        let layout = BoardLayout(sheet)
        let exposure = snapTargets.isEmpty ? [:] : layout.exposure
        var dependencies: [PanelID: Dependency] = [:]
        var edits: [PanelID: Edit] = [:]
        for place in layout.placements {
            let panel = place.panel
            let id = panel.id
            if snapTargets.contains(id) {
                guard let image = exposure[id]?.image, !image.isHidden else { return nil }
                dependencies[id] = Dependency(place, isPlacing: isPlacing, exposed: image.rectangles)
            } else if group.contains(id) {
                dependencies[id] = Dependency(place, isPlacing: isPlacing, exposed: nil)
                let end = returningToGrid.contains(id) ? nil : (positions[id] ?? panel.position)
                let to = transforms[id] ?? panel.transform
                guard to.source == panel.size else { return nil }
                guard panel.position != end || panel.transform != to else { continue }
                edits[id] = Edit(image: panel.image, from: panel.transform, to: to, start: panel.position, end: end)
            }
        }
        guard !edits.isEmpty, dependencies.count == group.count + snapTargets.count else { return nil }
        self.sheet = sheet.id
        self.edits = edits
        fresh = dependencies
    }

    private init(sheet: SheetID, edits: [PanelID: Edit]) {
        self.sheet = sheet
        self.edits = edits
        fresh = nil
    }

    /// The fields to keep in history, independent of the gesture's surroundings.
    var recorded: Self { Self(sheet: sheet, edits: edits) }
    public var reversed: Self { Self(sheet: sheet, edits: edits.mapValues(\.reversed)) }

    public func isMade(on sheet: BoardSheet) -> Bool {
        guard sheet.id == self.sheet else { return false }
        var found = 0
        for round in sheet.rounds {
            for panel in round.panels {
                guard let edit = edits[panel.id] else { continue }
                guard edit.reversed.matches(panel) else { return false }
                found += 1
            }
        }
        return found == edits.count
    }

    private func agrees(with sheet: BoardSheet) -> Bool {
        guard let fresh else { return true }
        let layout = BoardLayout(sheet)
        let exposure = fresh.values.contains { $0.spot?.exposed != nil } ? layout.exposure : [:]
        var found = 0
        for place in layout.placements {
            guard let expected = fresh[place.panel.id] else { continue }
            let exposed = expected.spot?.exposed == nil ? nil : exposure[place.panel.id]?.image.rectangles
            guard Dependency(place, isPlacing: expected.spot != nil, exposed: exposed) == expected else { return false }
            found += 1
        }
        return found == fresh.count
    }

    func made(on sheet: BoardSheet) -> BoardSheet? {
        guard sheet.id == self.sheet, agrees(with: sheet) else { return nil }
        var rounds = sheet.rounds
        var found = 0
        for i in rounds.indices {
            let round = rounds[i]
            var panels = round.panels
            let prior = found
            for j in panels.indices {
                guard let edit = edits[panels[j].id] else { continue }
                guard let next = edit.applied(to: panels[j]) else { return nil }
                panels[j] = next
                found += 1
            }
            if found != prior {
                rounds[i] = Round(id: round.id, label: round.label, columns: round.columns, panels: panels)!
            }
        }
        return found == edits.count ? sheet.with(rounds: rounds) : nil
    }
}
