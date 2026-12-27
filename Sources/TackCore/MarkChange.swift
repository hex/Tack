/// One mark added, changed in place or removed, with the information to undo it.
public struct MarkChange: Hashable, Sendable {
    public let sheet: SheetID
    public private(set) var from: Mark?
    public private(set) var to: Mark?

    private struct Picture: Hashable, Sendable {
        let image: ImageRef
        let size: PixelSize

        init?(_ id: PanelID, on sheet: BoardSheet) {
            guard let panel = sheet.rounds.lazy.flatMap(\.panels).first(where: { $0.id == id }) else { return nil }
            image = panel.image
            size = panel.size
        }
    }

    private let pictures: [PanelID: Picture]
    /// Only insertion needs neighbours. A replacement keeps the mark's current place.
    private let layer: Run<Mark>?
    private let minimumSize: SheetSize

    /// What the coordinates of a mark were worked out from.
    private struct Basis: Hashable, Sendable {
        /// How the picture shows its pixels; nil for the background.
        let transform: PictureTransform?
        /// Where that lay on the sheet, and what covered it. Nil for a mark changed in place, whose pixels go where their picture goes.
        let frame: SceneRect?
        let covers: Set<SceneRect>

        init?(_ panel: PanelID?, in layout: BoardLayout, isInPlace: Bool) {
            guard let panel else {
                transform = nil
                frame = isInPlace ? nil : layout.bounds
                covers = []
                return
            }
            guard let place = layout.placements.first(where: { $0.panel.id == panel }) else { return nil }
            transform = place.panel.transform
            frame = isInPlace ? nil : place.imageFrame
            covers = isInPlace || !layout.hasPictureEdits ? [] : layout.covers(of: place)
        }
    }

    /// Of the space the mark is in, and with another target of the one it comes from. None for a removal and a step of the history,
    /// which follow the picture by identity.
    private var bases: [Basis] = []

    /// This change as a step of the history.
    var historical: MarkChange {
        var step = self
        step.bases = []
        return step
    }

    /// A fresh change of target uses the sheet on which the coordinates were converted.
    public init?(retargeting from: Mark, to: Mark, on sheet: BoardSheet) {
        guard from.panel != to.panel else { return nil }
        self.init(from: from, to: to, on: sheet)
    }

    /// A stroke on the picture shown at the press, or on the background when panel is nil.
    public init?(adding shape: MarkShape, to panel: PanelID?, on sheet: BoardSheet) {
        let added = Mark(id: .generate(), panel: panel, shape: shape)
        self.init(from: nil, to: added, on: sheet)
    }

    private func matchesPictures(on sheet: BoardSheet) -> Bool {
        pictures.allSatisfy { Picture($0.key, on: sheet) == $0.value }
    }

    /// A fresh stroke goes above all the marks on the locked sheet, including any added during the drag.
    func adding(on board: Board, to current: BoardSheet) -> MarkChange? {
        guard let to, matchesPictures(on: current), matchesBases(on: current) else { return nil }
        var id = to.id
        while board.sheets.contains(where: { $0.marks.contains { $0.id == id } }) { id = .generate() }
        return MarkChange(from: nil, to: Mark(id: id, panel: to.panel, shape: to.shape), on: current)
    }

    /// Capture the neighbours and picture identities on the sheet being changed.
    /// A nil original adds a mark at the front. A nil replacement removes one.
    public init?(from: Mark?, to: Mark?, on sheet: BoardSheet) {
        self.sheet = sheet.id
        self.from = from
        self.to = to
        switch (from, to) {
        case (nil, nil): return nil
        case (nil, let added?):
            guard !sheet.marks.contains(where: { $0.id == added.id }) else { return nil }
            layer = Run(elements: [added], before: sheet.marks.last?.id, after: nil)
        case (let removed?, nil):
            guard let run = sheet.marks.runs(where: { $0.id == removed.id }).first,
                  run.elements[0].isExactly(removed) else { return nil }
            layer = run
        case (let old?, let new?):
            guard old.id == new.id, !old.isExactly(new), sheet.marks.contains(where: { $0.isExactly(old) }) else { return nil }
            layer = nil
        }

        var pictures: [PanelID: Picture] = [:]
        for id in [from?.panel, to?.panel].compactMap({ $0 }) where pictures[id] == nil {
            guard let picture = Picture(id, on: sheet) else { return nil }
            pictures[id] = picture
        }
        self.pictures = pictures
        // Only the loss of the last background mark releases the sheet's minimum size.
        if let from, from.panel == nil, to == nil || to?.panel != nil,
           !sheet.marks.contains(where: { $0.id != from.id && $0.panel == nil }) {
            minimumSize = sheet.minimumSize
        } else {
            minimumSize = .zero
        }
        guard let bases = currentBases(on: sheet) else { return nil }
        self.bases = bases
    }

    private func currentBases(on sheet: BoardSheet) -> [Basis]? {
        guard let to else { return [] }
        let layout = BoardLayout(sheet)
        let isInPlace = from.map { $0.panel == to.panel } ?? false
        guard let target = Basis(to.panel, in: layout, isInPlace: isInPlace) else { return nil }
        guard let from, !isInPlace else { return [target] }
        guard let source = Basis(from.panel, in: layout, isInPlace: false) else { return nil }
        return [target, source]
    }

    private func matchesBases(on sheet: BoardSheet) -> Bool { bases.isEmpty || currentBases(on: sheet) == bases }

    public var reversed: MarkChange {
        var inverse = historical
        inverse.from = to
        inverse.to = from
        return inverse
    }

    /// The changed sheet, or nil if the record, its pictures or its place cannot be recovered.
    public func made(on board: Board) -> BoardSheet? {
        guard let current = board.sheets.first(where: { $0.id == sheet }),
              matchesPictures(on: current), matchesBases(on: current) else { return nil }
        var marks = current.marks
        if let from {
            guard let index = marks.firstIndex(where: { $0.id == from.id }), marks[index].isExactly(from) else { return nil }
            if let to { marks[index] = to }
            else { marks.remove(at: index) }
        } else {
            guard let to, let layer,
                  !board.sheets.contains(where: { $0.marks.contains(where: { $0.id == to.id }) }),
                  let restored = marks.puttingBack([layer]) else { return nil }
            marks = restored
        }
        guard let to, to.panel == nil, minimumSize != .zero else { return current.with(marks: marks) }
        let size = SheetSize(width: max(current.minimumSize.width, minimumSize.width),
                             height: max(current.minimumSize.height, minimumSize.height))!
        return current.with(marks: marks, minimumSize: size)
    }

    /// Whether this change can be taken back on the board as it stands.
    public func isMade(on board: Board) -> Bool { reversed.made(on: board) != nil }
}
