import TackCore

extension BoardSheet {
    /// The least size of the sheet, laid out as `layout`, while pictures on it are changed: a mark on the background keeps all of it.
    func previewFloor(of layout: BoardLayout) -> SheetSize {
        guard marks.contains(where: { $0.panel == nil }) else { return minimumSize }
        return SheetSize(width: Int(layout.bounds.size.width), height: Int(layout.bounds.size.height))!
    }

    /// Its layout with pictures of it changed, as `BoardLayout.preview`.
    func picturePreview(
        positions: [PanelID: SheetPosition] = [:], grid: Set<PanelID> = [], transforms: [PanelID: PictureTransform] = [:]
    ) throws(SheetFrames.Refusal) -> BoardLayout {
        let layout = BoardLayout(self)
        return try layout.preview(positions: positions, grid: grid, transforms: transforms, floor: previewFloor(of: layout))
    }
}

extension BoardLayout {
    /// Reflow the rounds with pictures of them changed, without publishing a change or recalculating exposure. `floor` is the
    /// `previewFloor` of the sheet, worked out once for a gesture.
    func preview(
        positions: [PanelID: SheetPosition] = [:], grid: Set<PanelID> = [], transforms: [PanelID: PictureTransform] = [:],
        floor: SheetSize
    ) throws(SheetFrames.Refusal) -> BoardLayout {
        let changed = grid.union(positions.keys).union(transforms.keys).compactMap { placements[picture: $0]?.panel }
        return try replacing(changed.map { panel in
            Panel(id: panel.id, label: panel.label, image: panel.image, size: panel.size,
                  position: grid.contains(panel.id) ? nil : (positions[panel.id] ?? panel.position),
                  transform: transforms[panel.id] ?? panel.transform)
        }, atLeast: floor)
    }
}

/// A selection and the visible targets fixed at the start of one placement.
public struct PlaceGesture: Sendable {
    private let sheet: BoardSheet
    private let layout: BoardLayout
    private let selected: Set<PanelID>
    private let lead: PanelID
    private let floor: SheetSize
    private let pictures: [PictureFrame]
    private let drag: PlaceDrag
    private let partialX: VisibleAxis?
    private let partialY: VisibleAxis?
    private var positions: [PanelID: SheetPosition] = [:]
    private var grid: Set<PanelID> = []
    private var active = true
    public private(set) var preview: BoardLayout?
    public private(set) var horizontal: PlaceDrag.Guide?
    public private(set) var vertical: PlaceDrag.Guide?

    /// Pass the image IDs in the viewport when snapping is limited to the view, and the layout of the sheet when there is one.
    public init?(
        on sheet: BoardSheet, laidOut: BoardLayout? = nil, selected: Set<PanelID>, lead: PanelID, visible: Set<PanelID>? = nil
    ) {
        let layout = laidOut ?? BoardLayout(sheet)
        let regions = layout.exposure
        var pictures: [PictureFrame] = [], targets: [PictureFrame] = []
        // Rounds below the first one that a picture leaves go down as that does, so no edge there stays level with one of it.
        var first: RoundID?, pushed: Set<PanelID> = []
        for place in layout.placements {
            let id = place.panel.id
            let member = selected.contains(id)
            if member, first == nil { first = place.roundID }
            if let first, place.roundID != first, place.panel.position == nil { pushed.insert(id) }
            guard member || ((visible?.contains(id) ?? true) && regions[id]?.image.isHidden == false) else { continue }
            let size = place.panel.transform.displayed
            guard let frame = try? PictureFrame(
                id: id, x: Int(place.labelFrame.minX), y: Int(place.labelFrame.minY),
                width: size.width, height: size.height, band: Int(place.labelFrame.size.height),
                placed: place.panel.position != nil
            ) else { return nil }
            if member { pictures.append(frame) } else { targets.append(frame) }
        }
        guard pictures.count == selected.count, let drag = PlaceDrag(pictures, lead: lead, visible: targets, pushed: pushed)
        else { return nil }
        self.sheet = sheet
        self.layout = layout
        self.lead = lead
        floor = sheet.previewFloor(of: layout)
        self.selected = selected
        self.pictures = pictures
        self.drag = drag
        if targets.contains(where: { regions[$0.id]?.image.isWhole == false }) {
            partialX = VisibleAxis(pictures, targets, regions, edges: [.left, .right])
            partialY = VisibleAxis(pictures, targets.filter { !pushed.contains($0.id) }, regions, edges: [.top, .bottom])
        } else {
            partialX = nil
            partialY = nil
        }
    }

    /// The displacement is always measured from the press, including when Option changes.
    public mutating func move(by delta: SceneVector, option: Bool, viewPointsPerPixel zoom: Double) throws -> Void {
        guard active else { return }
        do {
            let next: [PanelID: SheetPosition], guides: (PlaceDrag.Guide?, PlaceDrag.Guide?)
            if option, zoom.isFinite, zoom > 0, delta.dx.isFinite, delta.dy.isFinite, let partialX, let partialY {
                let dx = max(partialX.minimum, delta.dx.rounded(.toNearestOrAwayFromZero))
                let dy = max(partialY.minimum, delta.dy.rounded(.toNearestOrAwayFromZero))
                guard dx != 0 || dy != 0 else { return clear() }
                let x = partialX.snap(dx, zoom: zoom), y = partialY.snap(dy, zoom: zoom)
                next = try drag.move(by: SceneVector(dx: x.step, dy: y.step)).positions
                guides = (x.guide, y.guide)
            } else {
                let move = try drag.move(by: delta, viewPointsPerPixel: option ? zoom : nil)
                next = move.positions
                guides = (move.horizontal, move.vertical)
            }
            // Most moves of the mouse are by less than a pixel of a sheet shown small, and change nothing.
            if preview == nil || !grid.isEmpty || next != positions { try show(next) }
            (horizontal, vertical) = guides
        } catch {
            clear()
            throw error
        }
    }

    /// A partly covered target can expose just one of its two edges on an axis.
    /// Sort these individual edges at the press and scan both lists once per move.
    private struct VisibleAxis: Sendable {
        private struct Side: Sendable {
            let id: PanelID
            let edge: PictureFrame.Edge
            let coordinate: Int
            let order: Int
        }

        private let moving: [Side]
        private let fixed: [Side]
        let minimum: Double

        init(_ pictures: [PictureFrame], _ targets: [PictureFrame],
             _ regions: [PanelID: ExposedRegion.Picture], edges: [PictureFrame.Edge]) {
            func sides(_ frames: [PictureFrame], visibleOnly: Bool) -> [Side] {
                var result: [Side] = []
                for frame in frames {
                    for edge in edges {
                        let value = frame.edge(edge)
                        if visibleOnly {
                            guard let image = regions[frame.id]?.image, image.rectangles.contains(where: { rect in
                                switch edge {
                                case .left: rect.minX == Double(value)
                                case .right: rect.maxX == Double(value)
                                case .top: rect.minY == Double(value)
                                case .bottom: rect.maxY == Double(value)
                                }
                            }) else { continue }
                        }
                        result.append(Side(id: frame.id, edge: edge, coordinate: value, order: result.count))
                    }
                }
                return result.sorted { $0.coordinate < $1.coordinate }
            }
            moving = sides(pictures, visibleOnly: false)
            fixed = sides(targets, visibleOnly: true)
            minimum = -Double(pictures.map { edges[0] == .left ? $0.origin.x : $0.origin.y }.min()!)
        }

        func snap(_ delta: Double, zoom: Double) -> (step: Double, guide: PlaceDrag.Guide?) {
            guard let step = Int(exactly: delta), step <= SheetSize.maxSide else { return (delta, nil) }
            var best: (Int, Int, Int)?
            var answer: (Double, PlaceDrag.Guide?) = (delta, nil)
            var i = 0, j = 0
            while i < moving.count && j < fixed.count {
                let a = moving[i], b = fixed[j]
                let shift = b.coordinate - a.coordinate
                let rank = (abs(shift - step), b.order, a.order)
                if Double(rank.0) <= 6 / zoom && (best == nil || rank < best!) {
                    best = rank
                    let guide = PlaceDrag.Guide(moving: a.id, movingEdge: a.edge, target: b.id,
                                                targetEdge: b.edge, coordinate: b.coordinate)
                    answer = (max(minimum, Double(shift)), Double(shift) < minimum ? nil : guide)
                }
                if shift > step { i += 1 } else { j += 1 }
            }
            return answer
        }
    }

    /// Says where the lead can lie on `axis`.
    func refusal(on axis: SheetPosition.Axis) -> SheetPosition.Refusal { drag.refusal(on: axis) }

    public mutating func move(x: Int, y: Int) throws -> Void {
        guard active else { return }
        clear()
        try show(drag.move(x: x, y: y).positions)
    }

    public mutating func align(_ edge: PictureFrame.Edge) throws -> Void {
        guard active else { return }
        clear()
        try showArranged(PlaceArrange.align(pictures, to: lead, edge: edge))
    }

    public mutating func distribute(_ axis: PlaceArrange.Axis) throws -> Void {
        guard active else { return }
        clear()
        try showArranged(PlaceArrange.distribute(pictures, along: axis))
    }

    public mutating func returnToGrid() throws(SheetFrames.Refusal) -> Void {
        guard active else { return }
        clear()
        preview = try layout.preview(grid: selected, floor: floor)
        grid = selected
    }

    /// Shows `next`. A picture selected that it leaves out keeps its cell, unless the others push that down: then it is placed where it is.
    private mutating func showArranged(_ next: [PanelID: SheetPosition]) throws(SheetFrames.Refusal) -> Void {
        try show(next)
        guard let preview else { return }
        let bands = Dictionary(uniqueKeysWithValues: preview.placements.map { ($0.panel.id, $0.labelFrame) })
        var held = next
        for picture in pictures where next[picture.id] == nil && bands[picture.id]!.minY != Double(picture.origin.y) {
            held[picture.id] = picture.origin
        }
        if held.count > next.count { try show(held) }
    }

    private mutating func show(_ next: [PanelID: SheetPosition]) throws(SheetFrames.Refusal) -> Void {
        preview = try layout.preview(positions: next, floor: floor)
        positions = next
        grid = []
    }

    private mutating func clear() -> Void {
        preview = nil
        horizontal = nil
        vertical = nil
        positions = [:]
        grid = []
    }

    public mutating func cancel() -> Void {
        active = false
        clear()
    }

    /// Call after the final move on the canvas. A cancelled or idle release has no write.
    public mutating func release() -> PictureChange? {
        defer { cancel() }
        guard active, preview != nil, !positions.isEmpty || !grid.isEmpty else { return nil }
        return PictureChange(on: sheet, lead: lead, members: selected, positions: positions, returningToGrid: grid,
                             snapTargets: Set([horizontal?.target, vertical?.target].compactMap { $0 }))
    }
}
