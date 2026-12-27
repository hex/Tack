import TackCore

/// Where pictures being moved go in: in a round, before its first picture, between two or after its last.
struct PictureGap: Equatable, Sendable {
    /// The round's place from the top, from 0.
    let round: Int
    /// How many of its pictures come before the gap, those being moved among them.
    let index: Int
    /// The upright line drawn in the gap, on the board: as high as the cells of the row, and of no width.
    let bar: SceneRect
}

/// Where a round being moved goes in: above the sheet's first round, between two or below its last.
struct RoundGap: Equatable, Sendable {
    /// How many rounds are above the gap, the one being moved among them.
    let index: Int
    /// The level line drawn in the gap, on the board: as wide as all the rounds, and of no height.
    let bar: SceneRect
}

extension CellGrid {
    /// The gap for pictures let go at `point`: in the row of cells nearest to it, the upper one of two as near, right after
    /// those whose middle is at or left of it. Above all rows it is before the first picture, and below them all after the
    /// last. Nil on an empty board.
    func pictureGap(at point: ScenePoint) -> PictureGap? {
        guard let top = frames.first?.first?.first?.minY, let last = frames.last?.last, let bottom = last.last?.maxY else { return nil }
        if point.y < top { return pictureGap(round: 0, row: 0, after: 0) }
        if point.y > bottom { return pictureGap(round: frames.count - 1, row: frames[frames.count - 1].count - 1, after: last.count) }
        var nearest = (round: 0, row: 0, distance: Double.infinity)
        for (round, rows) in frames.enumerated() {
            for (row, cells) in rows.enumerated() {
                let distance = max(cells[0].minY - point.y, 0, point.y - cells[0].maxY)
                if distance < nearest.distance { nearest = (round, row, distance) }
            }
        }
        let cells = frames[nearest.round][nearest.row]
        return pictureGap(round: nearest.round, row: nearest.row, after: cells.count { ($0.minX + $0.maxX) / 2 <= point.x })
    }

    /// The gap in this row, after its first `count` cells.
    private func pictureGap(round: Int, row: Int, after count: Int) -> PictureGap {
        let cells = frames[round][row]
        let x = switch count {
        case 0: cells[0].minX
        case cells.count: cells[count - 1].maxX
        default: (cells[count - 1].maxX + cells[count].minX) / 2
        }
        return PictureGap(
            round: round, index: frames[round][..<row].map(\.count).reduce(count, +),
            bar: SceneRect(x: x, y: cells[0].minY, width: 0, height: cells[0].size.height))
    }

    /// The gap for a round let go at `y`: below the rounds whose middle is at or above it. Nil on an empty board.
    func roundGap(at y: Double) -> RoundGap? {
        let spans = frames.map { (top: $0[0][0].minY, bottom: $0[$0.count - 1][0].maxY) }
        guard let first = spans.first, let last = spans.last else { return nil }
        let count = spans.count { ($0.top + $0.bottom) / 2 <= y }
        let level = switch count {
        case 0: first.top
        case spans.count: last.bottom
        default: (spans[count - 1].bottom + spans[count].top) / 2
        }
        // A round's first row is as long as any other of its rows.
        let right = frames.map { $0[0][$0[0].count - 1].maxX }.max()!
        return RoundGap(index: count, bar: SceneRect(x: frames[0][0][0].minX, y: level, width: right - frames[0][0][0].minX, height: 0))
    }
}

extension LocalMove {
    /// `pictures` going into `gap` of a sheet with these `rounds`. Nil when that leaves every picture where it is.
    init?(of pictures: Set<PanelID>, into gap: PictureGap, of rounds: [Round]) {
        let round = rounds[gap.round]
        self = .pictures(pictures, round: round.id, before: round.panels[gap.index...].first { !pictures.contains($0.id) }?.id)
        if isIdle(on: rounds) { return nil }
    }

    /// `round` going into `gap` of a sheet with these `rounds`. Nil when that leaves it where it is.
    init?(of round: RoundID, into gap: RoundGap, of rounds: [Round]) {
        self = .round(round, before: rounds[gap.index...].first { $0.id != round }?.id)
        if isIdle(on: rounds) { return nil }
    }

    /// The one gap that leaves the movers where they are, if any. Inserting a placed picture frees its position.
    static func idleGap(for movers: Movers, on rounds: [Round]) -> LocalMove? {
        switch movers {
        case .pictures(let ids):
            guard let round = rounds.first(where: { $0.panels.contains { ids.contains($0.id) } }) else { return nil }
            let panels = round.panels
            // Pictures that are all in this round, side by side, stay when the one after them is the one they go before.
            guard let first = panels.firstIndex(where: { ids.contains($0.id) }), ids.count <= panels.count - first else { return nil }
            let end = first + ids.count
            guard panels[first..<end].allSatisfy({ ids.contains($0.id) && $0.position == nil }) else { return nil }
            return .pictures(ids, round: round.id, before: panels[end...].first?.id)
        case .round(let id):
            guard let place = rounds.firstIndex(where: { $0.id == id }) else { return nil }
            return .round(id, before: rounds[(place + 1)...].first?.id)
        }
    }

    /// Whether the move leaves every picture where it is on a sheet with these `rounds`.
    func isIdle(on rounds: [Round]) -> Bool {
        switch self {
        case .pictures(let ids, _, _): self == Self.idleGap(for: .pictures(ids), on: rounds)
        case .round(let id, _): self == Self.idleGap(for: .round(id), on: rounds)
        case .gather: false
        }
    }
}
