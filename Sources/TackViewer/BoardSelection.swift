import Foundation
import TackCore

/// The key held as the button goes down on a picture. Shift wins over Command where both are.
public enum PressKey: Sendable {
    case none, command, shift
}

/// What is selected of the sheet a window shows: pictures with a lead, one round or one mark. It holds ids
/// and no places, so it stays with the pictures as others are added or taken away, and is over with another sheet or
/// another board. It takes the mouse from the button going down until it comes up, and changes nothing of the board.
public struct BoardSelection: Sendable {
    /// What the chip of a round says of it, and the label band it lies on.
    public struct RoundTag: Equatable, Sendable {
        public let id: RoundID
        /// Its place among the sheet's rounds from the top, the first of which is 1.
        public let number: Int
        public let label: BoardLabel?
        /// How many pictures it has.
        public let count: Int
        public let isSelected: Bool
        /// The label of its first picture, which the chip leaves in sight.
        public let labelOfFirst: String?
        /// The label band of its first picture.
        public let band: SceneRect
        /// Which picture of the sheet that is, in reading order.
        public let first: Int

        /// What the round is called by its place, whether it has a label or not.
        public var place: String { "Round \(number)" }
        /// Its label, or else its place.
        public var name: String { label?.text ?? place }
        /// What assistive technology calls it: by its label too, when it has one.
        public var spokenName: String { label.map { "\($0), \(place)" } ?? place }

        /// Whether the same is said of the round as of `other`, on a label band as large, wherever that lies.
        public func reads(as other: RoundTag) -> Bool {
            id == other.id && number == other.number && label == other.label && count == other.count && isSelected == other.isSelected
                && labelOfFirst == other.labelOfFirst && band.size == other.band.size
        }
    }

    /// How far the pointer goes with the button down before that drags, in points.
    public static let dragDistance = 4.0

    fileprivate enum Content: Hashable {
        case nothing
        /// At least one picture, and one of them.
        case pictures(Set<PanelID>, lead: PanelID)
        case round(RoundID)
        case mark(MarkID, SheetID, FileID)
    }

    fileprivate struct Choice: Hashable {
        var content = Content.nothing
        /// The picture last selected by a plain click or key: where Shift selects from. It need not be selected.
        var anchor: PanelID?
    }

    /// What is selected of a sheet, kept to be selected there again.
    public struct Kept: Hashable, Sendable {
        fileprivate let choice: Choice

        fileprivate init(_ choice: Choice) {
            self.choice = choice
        }

        /// A mark belongs to the sheet and folder where it was selected.
        public init(mark: MarkID, on sheet: SheetID, in folder: FileID) {
            choice = Choice(content: .mark(mark, sheet, folder))
        }

        public var mark: MarkID? {
            if case .mark(let id, _, _) = choice.content { id } else { nil }
        }

        /// With `object` alone selected, or nothing.
        public init(_ object: BoardObject? = nil) {
            choice = switch object {
            case .round(let round): Choice(content: .round(round))
            case .picture(let picture): Choice(content: .pictures([picture], lead: picture), anchor: picture)
            case nil: Choice()
            }
        }
    }

    /// A press of the button, until it comes up or is given up.
    private struct Press {
        enum Target: Equatable {
            case place(BoardPlace)
            /// The chip of this round.
            case chip(RoundID)
        }

        /// What was selected before.
        let before: Choice
        /// The sheet as it was then.
        let sheet: BoardSheet
        let target: Target
        let key: PressKey
        let clicks: Int
        let start: ViewPoint
        let startOnBoard: ScenePoint
        /// Set once the pointer went `dragDistance` away, also when it is back.
        var isDrag = false
        /// Up to where the board went with the pointer.
        var pannedTo: ViewPoint
        /// From the start to the pointer, of a drag that selects.
        var rectangle: SceneRect?
        /// Where the view was before what led then filled it, as `viewBefore` has it.
        var viewBefore: SheetView?
    }

    /// The sheet shown, of the board in one folder.
    private struct Sheet {
        let folder: FileID
        /// All of it, as it was read last.
        var shown: BoardSheet
        let rounds: [Round]
        let layout: BoardLayout
        let grid: CellGrid
        /// The rectangle around each round's pictures with their label bands.
        let frames: [RoundID: SceneRect]
        private let positions: [PanelID: Int]
        private let positionsInGrid: [CellGrid.Cell: Int]

        init(_ sheet: BoardSheet, in folder: FileID) {
            self.folder = folder
            shown = sheet
            rounds = sheet.rounds
            layout = BoardLayout(rounds: rounds)
            grid = CellGrid(layout: layout)
            frames = Dictionary(layout.placements.map { ($0.roundID, $0.frame) }) { $0.union($1) }
            positions = Dictionary(uniqueKeysWithValues: layout.placements.enumerated().map { ($1.panel.id, $0) })
            let order = Dictionary(uniqueKeysWithValues: rounds.enumerated().map { ($1.id, $0) })
            positionsInGrid = Dictionary(uniqueKeysWithValues: layout.placements.enumerated().map {
                (CellGrid.Cell(round: order[$1.roundID]!, row: $1.row, column: $1.column), $0)
            })
        }

        var pictures: [PanelID] { layout.placements.map(\.panel.id) }

        /// `other` when it lays out the pictures of the sheet, or else the sheet's own layout: a frame can be of the sheet before.
        func layout(or other: BoardLayout?) -> BoardLayout {
            guard let other, other.placements.arePictures(of: layout.placements) else { return layout }
            return other
        }

        /// The rectangle around the pictures of `round` while they lie as `layout` has them, or as the sheet does.
        func frame(of round: RoundID, in layout: BoardLayout?) -> SceneRect? {
            guard let layout else { return frames[round] }
            return layout.placements.filter { $0.roundID == round }.map(\.frame).reduce(nil) { all, next in all?.union(next) ?? next }
        }

        /// The place of `picture` in reading order; nil when the sheet does not have it.
        func position(of picture: PanelID) -> Int? { positions[picture] }

        /// The picture beside, above or below `picture`; nil at the board's edge.
        func neighbour(of picture: PanelID, toward direction: FlipDirection) -> PanelID? {
            if let placed = grid.placed { return placed.steps.neighbour(of: picture, toward: direction) }
            guard let position = positions[picture] else { return nil }
            let place = layout.placements[position]
            let cell = CellGrid.Cell(round: rounds.firstIndex { $0.id == place.roundID }!, row: place.row, column: place.column)
            // The grid's cells are those of the same layout, each of which holds a picture.
            return grid.neighbour(of: cell, toward: direction).map { layout.placements[positionsInGrid[$0]!].panel.id }
        }

        /// The round above or below `round`; nil beside it and past the ends.
        func neighbour(of round: RoundID, toward direction: FlipDirection) -> RoundID? {
            let step = switch direction {
            case .up: -1
            case .down: 1
            case .left, .right: 0
            }
            guard step != 0, let index = rounds.firstIndex(where: { $0.id == round }), rounds.indices.contains(index + step)
            else { return nil }
            return rounds[index + step].id
        }

        /// Whether every picture lies where it does in `other` and shows the same part of its image the same way round.
        func liesAs(_ other: Sheet) -> Bool {
            layout.placements.elementsEqual(other.layout.placements) {
                $0.panel.id == $1.panel.id && $0.roundID == $1.roundID && $0.slot == $1.slot
                    && $0.panel.position == $1.panel.position && $0.panel.transform == $1.panel.transform
                    && $0.imageFrame == $1.imageFrame && $0.labelFrame == $1.labelFrame
            }
        }
    }

    private var sheet: Sheet?
    private var choice = Choice() {
        didSet { if Self.lead(of: choice) != Self.lead(of: oldValue) { viewBefore = nil } }
    }
    private var press: Press?
    /// Where the view was before what leads filled it; nil once it was moved since, and once something else leads.
    private var viewBefore: SheetView?
    /// Where the click that came last takes the view back to, until `goBack` says so.
    private var wayBack: SheetView?
    /// Whether that click took the view back: the next one of a double-click is on a board that moved under it.
    private var isBack = false

    public init() {}

    // MARK: - What is selected

    public var isEmpty: Bool { choice.content == .nothing }

    /// The pictures selected, in reading order: round by round, row by row, left to right. None while a round is.
    public var pictures: [PanelID] {
        guard let sheet, case .pictures(let selected, _) = choice.content else { return [] }
        return sheet.pictures.filter(selected.contains)
    }

    /// The selected pictures in reading order, or the pictures of the selected round on the sheet shown.
    /// A mark, an empty selection or a selection that no longer belongs to the sheet gives none.
    public func picturesForExport(in status: BoardStatus) -> [PanelID]? {
        guard let sheet, sheet.folder == status.shown?.folderID,
              let shown = status.shownSheet, shown.id == sheet.shown.id else { return nil }
        switch choice.content {
        case .nothing, .mark: return nil
        case .round(let id):
            return shown.rounds.first { $0.id == id }?.panels.map(\.id)
        case .pictures(let selected, _):
            var ids: [PanelID] = []
            for round in shown.rounds {
                for panel in round.panels where selected.contains(panel.id) { ids.append(panel.id) }
            }
            return ids.count == selected.count && !ids.isEmpty ? ids : nil
        }
    }

    /// The mark selected, without a picture anchor.
    public var mark: MarkID? { kept.mark }

    /// The round selected.
    public var round: RoundID? {
        if case .round(let round) = choice.content { round } else { nil }
    }

    /// The picture an arrow key goes on from, or the round selected.
    public var lead: BoardObject? { Self.lead(of: choice) }

    private static func lead(of choice: Choice) -> BoardObject? {
        switch choice.content {
        case .nothing, .mark: nil
        case .pictures(_, let lead): .picture(lead)
        case .round(let round): .round(round)
        }
    }

    /// The round selected, or else that of the picture that leads; nil with nothing selected.
    var roundOfLead: RoundID? {
        switch lead {
        case .round(let round): round
        case .picture(let picture): sheet.flatMap { sheet in sheet.position(of: picture).map { sheet.layout.placements[$0].roundID } }
        case nil: nil
        }
    }

    /// The one picture or the round selected; nil with several pictures, and with nothing.
    public var single: BoardObject? {
        if case .pictures(let selected, _) = choice.content, selected.count > 1 { nil } else { lead }
    }

    /// The box around the ink of the mark selected; nil without one, and when none of it shows.
    private var markFrame: SceneRect? {
        guard let sheet, let mark, let record = sheet.shown.marks.first(where: { $0.id == mark }) else { return nil }
        return (try? MarkReshape(record, in: sheet.layout))?.frame
    }

    /// Where the line around each thing selected goes: around the image of a picture, and around all of a round. What shows of a mark
    /// moves with it: `HeldMark` has that.
    public var outlines: [SceneRect] { outlines(in: nil) }

    /// The same while the pictures of the sheet lie as `layout` has them.
    public func outlines(in layout: BoardLayout?) -> [SceneRect] {
        guard let sheet else { return [] }
        return switch choice.content {
        case .nothing, .mark: []
        case .pictures(let selected, _):
            selected.compactMap(sheet.position).sorted().map(sheet.layout(or: layout).placements.imageFrame)
        case .round(let round): [sheet.frame(of: round, in: layout)].compactMap { $0 }
        }
    }

    /// What is to be in view as it is selected: the picture that leads with its label band, the mark, or the round.
    public var leadFrame: SceneRect? { leadFrame(in: nil) }

    /// The same while the pictures of the sheet lie as `layout` has them.
    public func leadFrame(in layout: BoardLayout?) -> SceneRect? {
        guard let sheet else { return nil }
        return switch choice.content {
        case .nothing: nil
        case .mark: markFrame
        case .pictures(_, let lead): sheet.position(of: lead).map { sheet.layout(or: layout).placements[$0].frame }
        case .round(let round): sheet.frame(of: round, in: layout)
        }
    }

    /// Whether `layout` is of the pictures of the sheet shown.
    public func isLaidOut(by layout: BoardLayout) -> Bool { sheet.map { layout.placements.arePictures(of: $0.layout.placements) } ?? false }

    /// `sheet` laid out, from the layout of the one shown when that has the same rounds: what is laid out from it is known to be of the
    /// same pictures at a glance.
    func layout(of sheet: BoardSheet) -> BoardLayout {
        guard let own = self.sheet, showTheSame(own.rounds, sheet.rounds) else { return BoardLayout(sheet) }
        // They fit already.
        return try! own.layout.replacing([], atLeast: sheet.minimumSize)
    }

    /// The rounds of the sheet from the top.
    public var rounds: [RoundTag] { rounds(in: nil) }

    /// The same while the pictures of the sheet lie as `layout` has them.
    public func rounds(in layout: BoardLayout?) -> [RoundTag] {
        guard let sheet else { return [] }
        let layout = sheet.layout(or: layout)
        var first = 0
        return sheet.rounds.enumerated().map { index, round in
            defer { first += round.panels.count }
            return RoundTag(
                id: round.id, number: index + 1, label: round.label, count: round.panels.count,
                isSelected: self.round == round.id, labelOfFirst: round.panels[0].label,
                band: layout.placements.labelFrame(at: first), first: first)
        }
    }

    /// Says what is selected to assistive technology: what leads, its place and its label, and how many are.
    public var summary: String {
        if let sheet, let mark, let row = MarkList(sheet.shown, selected: mark).rows.first(where: { $0.selected }) {
            return row.accessibilityLabel
        }
        guard let sheet, let lead else { return "Nothing selected" }
        switch lead {
        case .picture(let picture):
            // What leads is on the sheet.
            let position = sheet.position(of: picture)!
            let label = sheet.layout.placements[position].panel.label.map { ", \($0)" } ?? ""
            return "Picture \(position + 1) of \(sheet.pictures.count)\(label), \(pictures.count) selected"
        case .round(let round):
            let tag = rounds.first { $0.id == round }!
            return "\(tag.spokenName) of \(sheet.rounds.count), \(tag.count) \(tag.count == 1 ? "picture" : "pictures"), selected"
        }
    }

    /// What is selected now.
    public var kept: Kept { Kept(choice) }

    /// Whether what is selected is `kept`, but for what is no longer on the sheet.
    public func isStill(_ kept: Kept) -> Bool { choice == remaining(of: kept.choice) }

    /// Selects what `kept` has selected and the sheet has.
    public mutating func restore(_ kept: Kept) {
        cancelPress()
        choice = remaining(of: kept.choice)
    }

    // MARK: - Where it can go

    /// What is selected, to be moved; nil with nothing selected.
    private var movers: Movers? {
        switch choice.content {
        case .nothing, .mark: nil
        case .pictures(let selected, _): .pictures(selected)
        case .round(let round): .round(round)
        }
    }

    /// Whether a picture selected lies where it was placed, and not in its cell.
    var hasPlaced: Bool {
        guard let sheet, case .pictures(let selected, _) = choice.content else { return false }
        return sheet.layout.placements.contains { $0.panel.position != nil && selected.contains($0.panel.id) }
    }

    /// Whether a picture selected shows otherwise than its image is stored.
    var hasTransformed: Bool {
        guard let sheet, case .pictures(let selected, _) = choice.content else { return false }
        return sheet.layout.placements.contains { !$0.panel.transform.isIdentity && selected.contains($0.panel.id) }
    }

    /// Whether there is another place on the sheet for what is selected.
    var hasOtherPlaces: Bool {
        guard let sheet, let movers else { return false }
        if sheet.rounds.count > 1 { return true }
        guard case .pictures(let selected) = movers else { return false }
        return selected.count < sheet.layout.placements.count || sheet.layout.placements.contains { $0.panel.position != nil }
    }

    /// The places on the sheet to move what is selected to; nil with nothing selected.
    public var places: MoveChoices? {
        guard let sheet, let movers else { return nil }
        return MoveChoices(placesFor: movers, on: sheet.shown, in: sheet.folder, selected: kept)
    }

    /// The other sheets of `board` to move what is selected to, by the names `tabs` have for them; nil with nothing selected.
    public func sheets(among tabs: [SheetTab], of board: Board) -> MoveChoices? {
        guard let sheet, let movers else { return nil }
        return MoveChoices(sheetsFor: movers, on: sheet.shown, among: tabs, of: board, in: sheet.folder, selected: kept)
    }

    // MARK: - The columns of a round

    /// The columns that show the round selected, or else that of the picture that leads, largest by itself in `viewport`. Nil
    /// with nothing selected, and when the round lies as it does with them already.
    public func repack(in viewport: Viewport) -> BoardEditing.Repack? {
        guard let sheet, let round = sheet.shown.rounds.first(where: { $0.id == roundOfLead }) else { return nil }
        let columns = ColumnCount(showing: round.panels, largestIn: viewport)
        // With more columns than pictures they lie in one row too.
        guard columns.value != min(round.columns.value, round.panels.count) else { return nil }
        return BoardEditing.Repack(
            change: ColumnsChange(of: round, on: sheet.shown.id, to: columns), seen: sheet.shown, folder: sheet.folder, selected: kept)
    }

    // MARK: - A round of the pictures

    /// The pictures selected, as a round of their own with the columns it is largest with by itself in `viewport`. Nil when no
    /// picture is.
    public func roundOfPictures(in viewport: Viewport) -> BoardEditing.Move? {
        let ids = Set(pictures)
        guard let sheet, let first = sheet.shown.rounds.firstIndex(where: { $0.panels.contains { ids.contains($0.id) } }) else { return nil }
        let rounds = sheet.shown.rounds, panels = rounds.flatMap(\.panels).filter { ids.contains($0.id) }
        let gather = LocalMove.gather(
            ids, into: .generate(), columns: ColumnCount(showing: panels, largestIn: viewport), before: rounds[(first + 1)...].first?.id)
        return SheetMove(.within(gather), of: sheet.shown).map { BoardEditing.Move(move: $0, folder: sheet.folder, selected: kept) }
    }

    // MARK: - The board

    /// Takes the sheet the window shows now, and the folder its board is in. What is selected stays while it is the same
    /// sheet of the same board, but for what is no longer on it. A press is given up when the pictures lie elsewhere.
    public mutating func read(_ shown: BoardSheet?, in folder: FileID?) {
        read(shown, in: folder, objects: false)
    }

    /// In Objects a removed mark gives its place to a surviving row from the old list.
    public mutating func read(_ shown: BoardSheet?, in folder: FileID?, objects: Bool) {
        guard let shown, let folder else {
            self = BoardSelection()
            return
        }
        guard let sheet, sheet.folder == folder, sheet.shown.id == shown.id else {
            self = BoardSelection()
            sheet = Sheet(shown, in: folder)
            return
        }
        if let mark, !shown.marks.contains(where: { $0.id == mark }) {
            let old = sheet.shown
            if objects, let next = MarkList(old, selected: mark).selection(in: MarkList(shown)) {
                choice = Choice(content: .mark(next, shown.id, folder))
            } else {
                choice = Choice()
            }
        }
        guard !showTheSame(shown.rounds, sheet.rounds) else {
            self.sheet?.shown = shown
            return
        }
        let next = Sheet(shown, in: folder)
        self.sheet = next
        if !next.liesAs(sheet) { cancelPress() }
        choice = remaining(of: choice)
    }

    /// What of `choice` is still on the sheet. The last picture in reading order leads when the one that did is gone.
    private func remaining(of choice: Choice) -> Choice {
        guard let sheet else { return Choice() }
        var left = choice
        switch choice.content {
        case .nothing: break
        case .mark(let id, let origin, let folder):
            guard origin == sheet.shown.id, folder == sheet.folder,
                  sheet.shown.marks.contains(where: { $0.id == id }) else { return Choice() }
        case .pictures(let selected, let lead):
            left.content = pictures(selected.filter { sheet.position(of: $0) != nil }, lead: lead)
        case .round(let round):
            if !sheet.rounds.contains(where: { $0.id == round }) { left.content = .nothing }
        }
        if let anchor = left.anchor, sheet.position(of: anchor) == nil { left.anchor = nil }
        return left
    }

    /// `selected`, led by `lead` when that is among them, or else by the last of them in reading order.
    private func pictures(_ selected: Set<PanelID>, lead: PanelID?) -> Content {
        guard let sheet, let last = sheet.pictures.last(where: selected.contains) else { return .nothing }
        return .pictures(selected, lead: lead.flatMap { selected.contains($0) ? $0 : nil } ?? last)
    }

    // MARK: - The mouse

    /// The button went down at `point` of what `drawn` shows, for the `clicks`th time there. On a picture not selected,
    /// that one is selected alone at once.
    public mutating func press(at point: ViewPoint, in drawn: DrawnBoard, holding key: PressKey, clicks: Int) {
        cancelPress()
        isBack = isBack && clicks > 1
        guard !isBack else { return }
        let place = drawn.place(at: point)
        // A picture that is gone from the sheet, and still on the screen, takes no press.
        guard let sheet, place.picture.map({ sheet.position(of: $0) != nil }) ?? true else { return }
        press = Press(
            before: choice, sheet: sheet.shown, target: .place(place), key: key, clicks: clicks, start: point,
            startOnBoard: drawn.scenePoint(at: point), pannedTo: point, viewBefore: viewBefore)
        guard let picture = place.picture else { return }
        let selected: Set<PanelID> = if case .pictures(let selected, _) = choice.content { selected } else { [] }
        switch key {
        case .none:
            if !selected.contains(picture) { choice.content = .pictures([picture], lead: picture) }
        case .command:
            choice.content = pictures(selected.symmetricDifference([picture]), lead: selected.contains(picture) ? nil : picture)
        case .shift:
            choice.content = range(from: choice.anchor ?? picture, to: picture)
        }
    }

    /// The button went down at `point` of what `drawn` shows, on the chip of `round`, for the `clicks`th time there. That round is
    /// selected at once.
    public mutating func press(on round: RoundID, at point: ViewPoint, in drawn: DrawnBoard, clicks: Int) {
        cancelPress()
        isBack = isBack && clicks > 1
        guard !isBack else { return }
        guard let sheet, sheet.rounds.contains(where: { $0.id == round }) else { return }
        press = Press(
            before: choice, sheet: sheet.shown, target: .chip(round), key: .none, clicks: 1, start: point,
            startOnBoard: drawn.scenePoint(at: point), pannedTo: point)
        choice = Kept(.round(round)).choice
    }

    /// The pictures from `first` to `last` in reading order, whichever comes first, led by `last`.
    private func range(from first: PanelID, to last: PanelID) -> Content {
        guard let sheet, let from = sheet.position(of: first), let to = sheet.position(of: last) else {
            preconditionFailure("a range is between two pictures of the sheet, got \(first) and \(last)")
        }
        return .pictures(Set(sheet.pictures[min(from, to)...max(from, to)]), lead: last)
    }

    /// The pointer went to `point` with the button down. A drag of the ground moves the board with it, by what this returns,
    /// or with Shift draws `rectangle`: the pictures that touches, by their image or their label band, are selected beside
    /// those selected before, and once it touches none, those alone. A drag of a picture moves nothing before `drop`.
    public mutating func drag(to point: ViewPoint, in drawn: DrawnBoard) -> ViewVector? {
        guard var press else { return nil }
        guard press.isDrag || hypot(point.x - press.start.x, point.y - press.start.y) >= Self.dragDistance else { return nil }
        press.isDrag = true
        defer { self.press = press }
        guard press.target == .place(.ground) else { return nil }
        guard press.key == .shift else {
            defer { press.pannedTo = point }
            return ViewVector(dx: point.x - press.pannedTo.x, dy: point.y - press.pannedTo.y)
        }
        let (start, end) = (press.startOnBoard, drawn.scenePoint(at: point))
        let rectangle = SceneRect(
            x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        press.rectangle = rectangle
        choice = adding(rectangle, to: remaining(of: press.before))
        return nil
    }

    /// `before` with the pictures `rectangle` touches, led by the last of those.
    private func adding(_ rectangle: SceneRect, to before: Choice) -> Choice {
        guard let sheet else { return before }
        let touched = sheet.layout.placements.filter { sheet.grid.touches($0, in: rectangle) }.map(\.panel.id)
        guard let first = touched.first, let last = touched.last else { return before }
        let selected: Set<PanelID> = if case .pictures(let selected, _) = before.content { selected } else { [] }
        return Choice(content: .pictures(selected.union(touched), lead: last), anchor: before.anchor ?? first)
    }

    /// The rectangle being drawn with the mouse, on the board; nil while there is none.
    public var rectangle: SceneRect? { press?.rectangle }

    /// Whether the button is down on the board.
    public var isPressing: Bool { press != nil }

    /// What a drag moves: the round whose chip was pressed, or the pictures selected while the one pressed is among them. Nil
    /// before the pointer went `dragDistance` away, and when it moves none.
    private var carried: Movers? {
        guard let press, press.isDrag else { return nil }
        switch (press.target, choice.content) {
        case (.chip(let round), _): return .round(round)
        case (.place(let place), .pictures(let selected, _)) where place.picture.map(selected.contains) == true: return .pictures(selected)
        case (.place, _): return nil
        }
    }

    /// Whether the mouse moves pictures or a round now.
    public var isCarrying: Bool { carried != nil }

    /// The images of the pictures the mouse moves now, on the board; none while it moves nothing.
    public var carriedImages: [SceneRect] {
        guard let sheet, let carried else { return [] }
        let ids = switch carried {
        case .pictures(let pictures): pictures
        case .round(let id): Set(sheet.rounds.first { $0.id == id }?.panels.map(\.id) ?? [])
        }
        return sheet.layout.placements.filter { ids.contains($0.panel.id) }.map(\.imageFrame)
    }

    /// The line where what the mouse moves goes in when it is let go at `point`, over `spot`, on the board: upright between
    /// pictures, level between rounds. Nil when it moves nothing, and where it goes to no other place of the sheet.
    public func gapBar(at point: ViewPoint, in drawn: DrawnBoard, over spot: MoveSpot) -> SceneRect? {
        guard spot == .board else { return nil }
        return carried.flatMap { gap(for: $0, at: point, in: drawn) }?.bar
    }

    /// What of the window is under the pointer as it moves pictures or a round.
    public enum MoveSpot: Hashable, Sendable {
        case board
        /// The tab of this sheet, as the window shows that one, offered by `name`.
        case sheet(BoardSheet, name: SheetName)
        /// A control, or what is outside of the window.
        case elsewhere
    }

    /// The button came up at `point`, over `spot`, as the mouse moved pictures or a round: gives where they go, from the sheet as
    /// it was when the button went down, and leaves them selected. Nil when it moved none, and where they go nowhere: the
    /// press is under way then, for `release` to end.
    public mutating func drop(at point: ViewPoint, in drawn: DrawnBoard, over spot: MoveSpot) -> BoardEditing.Move? {
        _ = drag(to: point, in: drawn)
        guard let sheet, let press, let carried, let way = way(of: carried, to: point, in: drawn, over: spot),
              let move = SheetMove(way, of: press.sheet)
        else { return nil }
        self.press = nil
        return BoardEditing.Move(move: move, folder: sheet.folder, selected: kept)
    }

    /// Where `movers` go from `point`. Nil where that leaves them as they are, which it does over one of them.
    private func way(of movers: Movers, to point: ViewPoint, in drawn: DrawnBoard, over spot: MoveSpot) -> SheetMove.Way? {
        switch spot {
        case .elsewhere: nil
        case .sheet(let sheet, let name): .away(movers, to: sheet, name: name)
        case .board: gap(for: movers, at: point, in: drawn).map { .within($0.move) }
        }
    }

    /// The gap `movers` go into from `point`, as the pictures lay when the button went down: nothing makes room meanwhile. Nil
    /// where that leaves them as they are. Pictures stay where they are over one of them, whichever gap is near.
    private func gap(for movers: Movers, at point: ViewPoint, in drawn: DrawnBoard) -> (move: LocalMove, bar: SceneRect)? {
        guard let sheet else { return nil }
        let place = drawn.scenePoint(at: point)
        switch movers {
        case .pictures(let pictures):
            guard drawn.place(at: point).picture.map(pictures.contains) != true, let gap = sheet.grid.pictureGap(at: place)
            else { return nil }
            return LocalMove(of: pictures, into: gap, of: sheet.rounds).map { ($0, gap.bar) }
        case .round(let round):
            guard let gap = sheet.grid.roundGap(at: place.y) else { return nil }
            return LocalMove(of: round, into: gap, of: sheet.rounds).map { ($0, gap.bar) }
        }
    }

    /// Whether the button coming up at `point` ends a click on the board.
    public func isClick(at point: ViewPoint) -> Bool {
        press.map { !$0.isDrag && hypot(point.x - $0.start.x, point.y - $0.start.y) < Self.dragDistance } ?? false
    }

    /// The button came up at `point`. A plain click selects the picture it is on alone, or the round of the chip, and one on the
    /// ground nothing. Outside what fills the view it has `goBack` go back. A drag that moved nothing leaves selected what was
    /// before. Gives where on a picture it was the second of a double-click.
    @discardableResult
    public mutating func release(at point: ViewPoint, in drawn: DrawnBoard) -> BoardPlace? {
        _ = drag(to: point, in: drawn)
        guard let press else { return nil }
        guard !press.isDrag || press.target == .place(.ground) else {
            cancelPress()
            return nil
        }
        self.press = nil
        guard !press.isDrag, case .place(let place) = press.target else { return nil }
        guard let picture = place.picture else {
            // One with Shift is a rectangle that never got anywhere.
            if press.key != .shift {
                choice = Choice()
                leaveFit(of: press)
            }
            return nil
        }
        guard press.key == .none else { return nil }
        choice = Choice(content: .pictures([picture], lead: picture), anchor: picture)
        if !isIn(picture, Self.lead(of: press.before)) { leaveFit(of: press) }
        return press.clicks.isMultiple(of: 2) ? place : nil
    }

    /// Whether `picture` is `object`, or a picture of that round.
    private func isIn(_ picture: PanelID, _ object: BoardObject?) -> Bool {
        switch object {
        case .picture(let other): picture == other
        case .round(let round): sheet.flatMap { sheet in sheet.position(of: picture).map { sheet.layout.placements[$0].roundID } } == round
        case nil: false
        }
    }

    /// Has the view go back to where it was before what led as `press` began filled it, if it still does.
    private mutating func leaveFit(of press: Press) {
        wayBack = press.viewBefore
        isBack = wayBack != nil
    }

    /// Gives up a press: what was selected before it is again, but for what is no longer on the sheet.
    public mutating func cancelPress() {
        guard let press else { return }
        self.press = nil
        choice = remaining(of: press.before)
    }

    // MARK: - The keys

    /// Selects nothing.
    public mutating func clear() {
        cancelPress()
        choice = Choice()
    }

    /// Selects this mark alone if the sheet still has it.
    public mutating func select(mark: MarkID) {
        cancelPress()
        guard let sheet, sheet.shown.marks.contains(where: { $0.id == mark }) else { return }
        choice = Choice(content: .mark(mark, sheet.shown.id, sheet.folder))
    }

    /// Selects `round` in place of everything else.
    public mutating func select(_ round: RoundID) {
        cancelPress()
        guard let sheet, sheet.rounds.contains(where: { $0.id == round }) else { return }
        choice = Kept(.round(round)).choice
    }

    /// What is selected once `round` is, for a command of its chip to ask what it does. Nil while the button is down, which only
    /// Escape gives up, and when the round is not on the sheet.
    public func selecting(_ round: RoundID) -> BoardSelection? {
        guard !isPressing else { return nil }
        var next = self
        next.select(round)
        return next.round == round ? next : nil
    }

    /// Selects `object` in place of everything else, when it is on the sheet.
    public mutating func select(_ object: BoardObject) {
        switch object {
        case .round(let round): select(round)
        case .picture(let picture):
            cancelPress()
            guard sheet?.position(of: picture) != nil else { return }
            choice = Kept(object).choice
        }
    }

    /// The label band that `object` has its label on, or a round its chip; nil when it is not on the sheet.
    public func band(of object: BoardObject) -> SceneRect? {
        switch object {
        case .round(let round): rounds.first { $0.id == round }?.band
        case .picture(let picture):
            sheet.flatMap { sheet in sheet.position(of: picture).map { sheet.layout.placements[$0].labelFrame } }
        }
    }

    /// Selects the round of the picture that leads.
    public mutating func selectRound() {
        cancelPress()
        if let round = roundOfLead { select(round) }
    }

    /// Selects every picture of the sheet. The first leads.
    public mutating func selectAll() {
        cancelPress()
        guard let all = sheet?.pictures, let first = all.first else { return }
        choice = Choice(content: .pictures(Set(all), lead: first), anchor: first)
    }

    /// Goes from the picture that leads to the one `direction` of it, or from a round to the one above or below. `extending`
    /// selects the pictures from the one last selected plainly up to there. Nothing changes at the board's edge.
    public mutating func move(_ direction: FlipDirection, extending: Bool) {
        cancelPress()
        guard let sheet else { return }
        switch choice.content {
        case .nothing, .mark: return
        case .round(let round):
            guard let next = sheet.neighbour(of: round, toward: direction) else { return }
            choice = Choice(content: .round(next))
        case .pictures(_, let lead):
            guard let next = sheet.neighbour(of: lead, toward: direction) else { return }
            let anchor = extending ? choice.anchor ?? lead : next
            choice = Choice(content: range(from: anchor, to: next), anchor: anchor)
        }
    }

    // MARK: - The view

    /// Where the view goes from `camera` as what leads is to fill it: the image of a picture, or all of a round. Once it
    /// does, back to where it was before. Nil with nothing selected, and while the button is down.
    public mutating func toggleFit(from camera: Camera, in viewport: Viewport) -> Camera? {
        guard let sheet, press == nil, let lead else { return nil }
        if let before = viewBefore {
            viewBefore = nil
            return before.camera(in: viewport)
        }
        let frame = switch lead {
        case .picture(let picture): sheet.position(of: picture).map { sheet.layout.placements[$0].imageFrame }
        case .round(let round): sheet.frames[round]
        }
        guard let frame else { return nil }
        viewBefore = SheetView(of: camera, in: viewport)
        return .fitting(frame, in: viewport)
    }

    /// Selects `picture` and gives where the view goes from `camera` to have it fill the view, as `toggleFit` does. What filled it
    /// already leaves the way back to where the view was before that. A press under way is given up. Nil when the sheet does not have it.
    public mutating func fill(with picture: PanelID, from camera: Camera, in viewport: Viewport) -> Camera? {
        guard sheet?.position(of: picture) != nil else { return nil }
        cancelPress()
        let before = viewBefore
        select(.picture(picture))
        viewBefore = nil
        defer { if let before { viewBefore = before } }
        return toggleFit(from: camera, in: viewport)
    }

    /// Whether the click that came last takes the view back.
    public var goesBack: Bool { wayBack != nil }

    /// Where the view goes in `viewport` as the click that came last was outside what filled it, once: to where it was before.
    public mutating func goBack(in viewport: Viewport) -> Camera? {
        defer { wayBack = nil }
        return wayBack?.camera(in: viewport)
    }

    /// The view was moved or zoomed by anything but `toggleFit` and `goBack`, which then no longer go back.
    public mutating func viewMoved() {
        viewBefore = nil
        press?.viewBefore = nil
    }
}
