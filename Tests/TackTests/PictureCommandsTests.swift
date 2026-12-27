import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

/// A at the left of B, 200 by 100 pixels each, in one round.
private struct TwoPictures {
    let folder = FileID(device: 1, inode: 1)
    let a = PanelID.generate(), b = PanelID.generate()
    let marks: [Mark]

    init() {
        let line = MarkSegment(from: MarkPoint(x: 10, y: 10)!, to: MarkPoint(x: 90, y: 10)!)!
        marks = [Mark(id: .generate(), panel: nil, shape: .line(line, Stroke(width: MarkLength(4)!, color: MarkColor("#ff0000")!)))]
    }

    func sheet(a first: [Int]? = nil, b second: [Int]? = nil, marks: [Mark] = []) throws -> BoardSheet {
        func panel(_ id: PanelID, _ label: String, _ place: [Int]?) throws -> Panel {
            let position = try place.map { try SheetPosition(x: $0[0], y: $0[1], image: SheetSize(width: 200, height: 100)!, band: 48) }
            return Panel(
                id: id, label: label,
                image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
                size: PixelSize(width: 200, height: 100)!, position: position)
        }
        let round = Round(id: .generate(), columns: ColumnCount(2)!, panels: [try panel(a, "A", first), try panel(b, "B", second)])!
        return BoardSheet(id: .initial, name: .initial, rounds: [round], marks: marks)
    }

    func selection(_ picture: PanelID?, on sheet: BoardSheet) -> BoardSelection {
        var selection = BoardSelection()
        selection.read(sheet, in: folder)
        if let picture { selection.select(.picture(picture)) }
        return selection
    }

    func drawn(_ sheet: BoardSheet, scale: Double = 1, x: Double = 0, y: Double = 0, width: Double = 800) -> DrawnBoard {
        DrawnBoard(
            layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: scale, offset: DevicePoint(x: x, y: y))),
            viewport: Viewport(size: ViewSize(width: width, height: 600), backingScale: 1))
    }
}

@Test("The handle that moves a picture lies at the end of its label band that shows, clear of the numbers there and of what covers the band")
func moveHandlePlace() throws -> Void {
    let two = TwoPictures()
    func place(_ picture: PanelID, _ drawn: DrawnBoard, _ numbers: ViewRect? = nil) -> [Double]? {
        drawn.moveHandle(of: picture, clearOf: numbers).map { [$0.x, $0.y, $0.width, $0.height] }
    }
    let grid = try two.sheet()
    #expect(place(two.a, two.drawn(grid)) == [170, 12, 24, 24])
    #expect(place(two.b, two.drawn(grid)) == [450, 12, 24, 24])
    #expect(place(two.a, two.drawn(grid), ViewRect(x: 150, y: 13, width: 50, height: 22)) == [122, 12, 24, 24])
    // The view ends at 100, or begins 30 points down the band.
    #expect(place(two.a, two.drawn(grid, width: 100)) == [70, 12, 24, 24])
    #expect(place(two.a, two.drawn(grid, y: -30)) == nil)
    // At a tenth there would be nothing left of the image to press.
    #expect(place(two.a, two.drawn(grid, scale: 0.1)) == nil)
    #expect(place(two.a, two.drawn(grid, scale: 0.25)) == [20, -6, 24, 24])
    let half = try two.sheet(b: [100, 0])
    #expect(place(two.a, two.drawn(half)) == [70, 12, 24, 24] && place(two.b, two.drawn(half)) == [270, 12, 24, 24])
    #expect(place(two.a, two.drawn(try two.sheet(b: [0, 0]))) == nil)
}

@Test("The handle that scales a picture lies on the lower right corner of its image where that shows, on none that is too small to be pressed beside it, and stays there while the mouse holds it")
func scaleHandlePlace() throws -> Void {
    let two = TwoPictures()
    func place(_ picture: PanelID, _ drawn: DrawnBoard, isHeld: Bool = false) -> [Double]? {
        drawn.scaleHandle(of: picture, isHeld: isHeld).map { [$0.x, $0.y] }
    }
    let grid = try two.sheet()
    #expect(place(two.b, two.drawn(grid)) == [480, 148])
    #expect(place(two.b, two.drawn(grid, x: -300, y: -60)) == [180, 88] && place(two.b, two.drawn(grid, width: 470)) == nil)
    // 100 pixels show as 20 points, and as 18.
    #expect(place(two.b, two.drawn(grid, scale: 0.2)) == [96, 29.6] && place(two.b, two.drawn(grid, scale: 0.18)) == nil)
    #expect(place(.generate(), two.drawn(grid)) == nil)
    let half = two.drawn(try two.sheet(b: [100, 0]))
    #expect(place(two.a, half) == nil && place(two.b, half) == [300, 148])
    #expect(place(two.a, half, isHeld: true) == [200, 148] && place(two.b, two.drawn(grid, scale: 0.125), isHeld: true) == [60, 18.5])
}

@Test("A crop has a handle on each corner and along each side of what it keeps, as far as those show, and only the corners of one that shows tiny")
func cropHandlePlaces() throws -> Void {
    let two = TwoPictures()
    func places(_ kept: SceneRect, _ drawn: DrawnBoard) -> [CropDrag.Handle: [Double]] {
        drawn.cropHandles(on: kept).mapValues { [$0.x, $0.y, $0.width, $0.height] }
    }
    let grid = try two.sheet(), image = SceneRect(x: 0, y: 48, width: 200, height: 100)
    #expect(places(image, two.drawn(grid)) == [
        .left: [-9, 57, 18, 82], .right: [191, 57, 18, 82], .top: [9, 39, 182, 18], .bottom: [9, 139, 182, 18],
        .topLeft: [-9, 39, 18, 18], .topRight: [191, 39, 18, 18], .bottomLeft: [-9, 139, 18, 18], .bottomRight: [191, 139, 18, 18],
    ])
    // Its left side is out of view, and what shows of the upper and the lower one begins at the edge of that.
    #expect(places(image, two.drawn(grid, scale: 4, x: -100, y: -60)) == [
        .right: [691, 141, 18, 382], .top: [0, 123, 691, 18], .bottom: [0, 523, 691, 18],
        .topRight: [691, 123, 18, 18], .bottomRight: [691, 523, 18, 18],
    ])
    #expect(places(SceneRect(x: 10, y: 58, width: 1, height: 1), two.drawn(grid)) == [
        .topLeft: [-7.5, 40.5, 18, 18], .topRight: [10.5, 40.5, 18, 18], .bottomLeft: [-7.5, 58.5, 18, 18], .bottomRight: [10.5, 58.5, 18, 18],
    ])
}

@Test("The numbers of a crop lie beside the picture, or else in the part that stays or beside that, off the handles")
func cropNumbersPlace() throws -> Void {
    let area = ViewRect(x: 0, y: 52, width: 1200, height: 700), size = ViewSize(width: 232, height: 160)
    func place(_ kept: ViewRect, of picture: ViewRect, in area: ViewRect) -> [Double] {
        let place = area.place(size, clearOfCrop: kept, of: picture, gap: 22)
        return [place.x, place.y, place.width, place.height]
    }
    let small = ViewRect(x: 340, y: 180, width: 200, height: 100), large = ViewRect(x: 20, y: 100, width: 1160, height: 620)
    #expect(place(small, of: small, in: area) == [562, 180, 232, 160])
    #expect(place(large, of: large, in: area) == [484, 538, 232, 160])
    #expect(place(ViewRect(x: 500, y: 300, width: 100, height: 100), of: large, in: area) == [622, 300, 232, 160])
    let narrow = ViewRect(x: 0, y: 52, width: 240, height: 200)
    #expect(place(narrow, of: narrow, in: narrow) == [8, 52, 232, 160])
}

@Test("What is around a picture selected goes with it while it is moved")
func heldOutline() throws -> Void {
    let two = TwoPictures()
    let selection = two.selection(two.b, on: try two.sheet())
    let moved = BoardLayout(try two.sheet(b: [90, 190]))
    #expect(selection.outlines == [SceneRect(x: 280, y: 48, width: 200, height: 100)])
    #expect(selection.outlines(in: moved) == [SceneRect(x: 90, y: 238, width: 200, height: 100)])
    #expect(selection.leadFrame(in: moved) == SceneRect(x: 90, y: 190, width: 200, height: 148))
    #expect(selection.rounds(in: BoardLayout(try two.sheet(a: [40, 60]))).map(\.band) == [SceneRect(x: 40, y: 60, width: 200, height: 48)])
}

@Test("Move is for pictures selected, Return to Grid for one that is placed and Scale for one alone, never under all sheets, in text or in a list")
func placementCommands() throws -> Void {
    let two = TwoPictures()
    func action(_ key: BoardKey, _ selection: BoardSelection, _ holder: BoardFocus.Holder = .canvas, isCovered: Bool = false) -> BoardAction? {
        BoardFocus(holder: holder, isCovered: isCovered, isRowOpen: false).action(for: key, on: selection)
    }
    let grid = try two.sheet(marks: two.marks), placed = try two.sheet(b: [0, 0])
    #expect(action(.movePicture, two.selection(nil, on: grid)) == nil)
    let (onGrid, onTop) = (two.selection(two.b, on: grid), two.selection(two.b, on: placed))
    #expect(action(.movePicture, onGrid) == .typePlace && action(.returnToGrid, onGrid) == nil)
    #expect(action(.movePicture, onTop, .other) == .typePlace && action(.returnToGrid, onTop) == .returnToGrid)
    #expect(action(.returnToGrid, two.selection(two.a, on: placed)) == nil)
    var both = onTop
    both.selectAll()
    #expect(action(.returnToGrid, both) == .returnToGrid && action(.scalePicture, both) == nil)
    #expect(action(.scalePicture, onGrid) == .typeScale && action(.scalePicture, onGrid, .text) == nil)
    #expect(action(.cropPicture, both) == nil && action(.cropPicture, onGrid) == .crop && action(.cropPicture, onGrid, .text) == nil)
    #expect(action(.movePicture, onTop, .text) == nil && action(.movePicture, onTop, .comments) == nil)
    #expect(action(.movePicture, onTop, isCovered: true) == nil)
    let mark = two.marks[0].id
    #expect([BoardKey.movePicture, .returnToGrid].map { MarkKeys.action(for: $0, holder: .board(.canvas), selected: mark) } == [.ignore, .ignore])
    #expect(MarkKeys.action(for: .scalePicture, holder: .board(.canvas), selected: mark) == .ignore)
    #expect(MarkKeys.action(for: .cropPicture, holder: .board(.canvas), selected: mark) == .ignore)
}

@Test("Show Objects lists the pictures that others cover under the marks, and there Space selects one, Return types its label and Delete deletes the one selected")
func coveredPictureRows() throws -> Void {
    let two = TwoPictures()
    func list(_ sheet: BoardSheet, _ picture: PanelID? = nil) -> ObjectList {
        ObjectList(sheet, in: BoardLayout(sheet), selection: two.selection(picture, on: sheet))
    }
    let mark = SheetObject.mark(two.marks[0].id), a = SheetObject.picture(two.a)
    #expect(list(try two.sheet(marks: two.marks), two.a).rows == [mark])
    let covered = list(try two.sheet(b: [0, 0], marks: two.marks), two.b)
    #expect(covered.rows == [mark, a])
    #expect(covered.pictures.map(\.accessibilityLabel) == ["Picture 1, A, obscured"])
    #expect(list(try two.sheet(b: [100, 0]), two.a).pictures.map(\.accessibilityLabel) == ["Picture 1, A, partly obscured, selected"])

    let (down, up) = (BoardKey.arrow(.down, extending: false), BoardKey.arrow(.up, extending: false))
    #expect(covered.action(for: down, focus: mark) == .focus(a) && covered.action(for: down, focus: a) == .focus(a))
    #expect(covered.action(for: up, focus: a) == .focus(mark) && covered.action(for: up, focus: nil) == .focus(a))
    #expect(covered.action(for: .space, focus: a) == .select(two.a) && covered.action(for: .return, focus: a) == .rename(two.a))
    #expect(covered.action(for: .space, focus: mark) == .mark(.select(two.marks[0].id)))
    #expect(covered.action(for: .escape, focus: a) == .mark(.returnToCanvas) && covered.action(for: .selectAll, focus: a) == .mark(.ignore))
    #expect(covered.action(for: .delete, focus: a) == .mark(.ignore))
    #expect(list(try two.sheet(b: [0, 0], marks: two.marks), two.a).action(for: .delete, focus: a) == .delete(two.a))
    // B went off A: the row before takes the place of its.
    #expect(covered.survivor(of: a, in: list(try two.sheet(marks: two.marks))) == mark)
    #expect(covered.survivor(of: mark, in: list(try two.sheet(b: [0, 0]))) == a)
}

@Test("What shows of a picture under another, and a round that only lies elsewhere reads the same")
func exposedImage() throws -> Void {
    let two = TwoPictures()
    func parts(_ picture: PanelID?, _ drawn: DrawnBoard) -> [[Double]]? { drawn.exposed(picture)?.map { [$0.x, $0.y, $0.width, $0.height] } }
    let grid = two.drawn(try two.sheet(), scale: 0.5)
    #expect(parts(two.a, grid) == nil && parts(nil, grid) == nil)
    let half = two.drawn(try two.sheet(b: [100, 0]), scale: 0.5)
    #expect(parts(two.a, half) == [[0, 24, 50, 50]] && parts(two.b, half) == nil && parts(.generate(), half) == nil)
    #expect(parts(two.a, two.drawn(try two.sheet(b: [0, 0]))) == [])

    let sheet = try two.sheet()
    let selection = two.selection(two.b, on: sheet)
    let here = selection.rounds[0], there = selection.rounds(in: BoardLayout(try two.sheet(a: [40, 60])))[0]
    #expect(here != there && here.reads(as: there))
    var round = selection
    round.selectRound()
    #expect(!here.reads(as: round.rounds[0]))
}

/// Three pictures of 20, 30 and 40 by 100 pixels in a row, their bands at x 0, 30 and 100, in a window that writes.
private struct GroupBoard {
    let board: CommentedBoard
    var status = BoardStatus()
    var editing = BoardEditing()
    var held = HeldPictures()
    var selection = BoardSelection()

    init() throws {
        board = try transformBoard([20, 30, 40], height: 100, revision: 6)
        let ids = try board.onDisk.panels.map(\.id)
        let places = zip(ids, [0, 30, 100]).map { #"{"op":"place","id":"\#($0)","position":[\#($1),0]}"# }
        try #require(try board.edit(at: 6, places[0], places[1], places[2]).status == 0)
        try read()
    }

    var sheet: BoardSheet { status.shownSheet! }
    var folder: FileID { status.shown!.folderID }

    mutating func read() throws {
        _ = status.apply(.success(try readSnapshot(board.url.path)))
        editing.read(status)
        selection.read(sheet, in: folder)
        held.read(sheet, in: folder)
    }

    /// What the window shows, at a pixel to a point.
    var drawn: DrawnBoard {
        DrawnBoard(
            layout: BoardLayout(sheet), projection: Projection(camera: Camera(scale: 1, offset: DevicePoint(x: 0, y: 0))),
            viewport: Viewport(size: ViewSize(width: 800, height: 600), backingScale: 1))
    }

    /// Selects the pictures of these numbers, the last of them leading.
    mutating func select(_ numbers: Int...) {
        let drawn = drawn
        for (index, number) in numbers.enumerated() {
            let frame = drawn.layout.placements[number].imageFrame
            let point = ViewPoint(x: frame.minX + 5, y: frame.minY + 50)
            selection.press(at: point, in: drawn, holding: index == 0 ? .none : .command, clicks: 1)
            _ = selection.release(at: point, in: drawn)
        }
    }

    /// Writes what came of a command, as the window does. Gives what is said, or why it is refused.
    mutating func write(_ outcome: HeldPictures.Outcome) throws -> String {
        switch outcome {
        case .nothing: return "nothing"
        case .type, .typeScale, .typeEdge: return "type"
        case .refused(let reason, _): return reason
        case .change(let change, let report):
            let written = try finish(editing.make(change, in: folder, before: selection.kept, after: selection.kept))
            return try #require(report.words(on: written))
        }
    }

    mutating func arrange(_ arrangement: PictureArrangement) throws -> String {
        try write(held.arrange(arrangement, selection, of: sheet, in: folder))
    }

    mutating func adjust(_ adjustment: PictureAdjustment) throws -> String {
        try write(held.adjust(adjustment, selection, of: sheet, in: folder))
    }

    mutating func undo() throws { try finish(editing.step(.undo, in: status)) }

    @discardableResult
    private mutating func finish(_ commit: BoardEditing.Commit) throws -> WrittenBoard {
        guard case .write(let edit) = commit else { throw TackError.boardNotFound(path: "expected a write, got \(commit)") }
        let done = EditWrite(edit, on: board.url, in: WindowID()).perform()
        let written = try done.outcome.get()
        held.ended(isMade: true)
        editing.ended(done.edit, done.outcome, in: status)
        try read()
        return written
    }

    var places: [[Int]?] { sheet.rounds[0].panels.map { $0.position.map { [$0.x, $0.y] } } }
}

@Test("Pictures are lined up with the one that leads, spaced between the outer two and snapped to an edge, each with one Undo, and what is there already or cannot be is not written")
func arrangedGroup() throws -> Void {
    var group = try GroupBoard()
    group.select(0, 1)
    #expect(try group.arrange(.distribute(.across)) == "Select at least three pictures to space them evenly.")
    group.select(0, 1, 2)
    #expect(group.places == [[0, 0], [30, 0], [100, 0]])
    // 140 pixels less 90 of pictures leave two gaps of 25.
    #expect(try group.arrange(.distribute(.across)) == "Spaced 3 pictures evenly. Picture 3 is at X 100, Y 0. 40 by 100 pixels")
    #expect(group.places == [[0, 0], [45, 0], [100, 0]] && group.held.preview == nil)
    let spaced = group.status.board?.revision
    #expect(try group.arrange(.distribute(.across)) == "nothing" && group.status.board?.revision == spaced)

    // The right end of the second goes to 95, five from the left end of the third.
    group.select(1)
    group.held.press(at: ViewPoint(x: 50, y: 10), in: group.drawn, on: group.selection, of: group.sheet, in: group.folder)
    let dragged = group.held.release(at: ViewPoint(x: 70, y: 10), in: group.drawn, snapping: true, onBoard: true)
    #expect(try group.write(dragged) == "Moved Picture 2 to X 70, Y 0. 30 by 100 pixels")
    #expect(group.places == [[0, 0], [70, 0], [100, 0]])
    try group.undo()
    #expect(group.places == [[0, 0], [45, 0], [100, 0]])

    group.select(0, 1, 2)
    #expect(try group.arrange(.align(.right)) == "Aligned 3 pictures. Picture 3 is at X 100, Y 0. 40 by 100 pixels")
    #expect(group.places == [[120, 0], [110, 0], [100, 0]])
    #expect(try group.arrange(.distribute(.across)) == "Move the outer pictures farther apart to leave room for all the pictures.")
    try group.undo()
    #expect(group.places == [[0, 0], [45, 0], [100, 0]])
    try group.undo()
    #expect(group.places == [[0, 0], [30, 0], [100, 0]] && group.selection.pictures.count == 3)
}

@Test("Turn and Mirror go by the axes that show, for each picture selected on its own, as one edit that leaves its crop, its scale and its place")
func turnedGroup() throws -> Void {
    var group = try GroupBoard()
    let crop = #"{"op":"transform","id":"\#(group.sheet.rounds[0].panels[1].id)","crop":[5,10,20,50],"scale":2}"#
    try #require(try group.board.edit(at: 7, crop).status == 0)
    try group.read()
    /// The crop, the mirrors along X and Y, the turns and the scale of each picture.
    func shown() -> [[Double]] {
        group.sheet.rounds[0].panels.map { panel in
            let (look, crop) = (panel.transform, panel.transform.crop)
            return [Double(crop.x), Double(crop.y), Double(crop.width), Double(crop.height), look.flipX ? 1 : 0, look.flipY ? 1 : 0,
                    Double(look.quarterTurns), look.scale]
        }
    }
    let start: [[Double]] = [[0, 0, 20, 100, 0, 0, 0, 1], [5, 10, 20, 50, 0, 0, 0, 2], [0, 0, 40, 100, 0, 0, 0, 1]]
    #expect(shown() == start)
    group.select(1, 2)
    #expect(try group.adjust(.turnRight)
        == "Turned 2 pictures right. Picture 3 is at X 100, Y 0. 100 by 40 pixels, turned right")
    let turned: [[Double]] = [start[0], [5, 10, 20, 50, 0, 0, 1, 2], [0, 0, 40, 100, 0, 0, 1, 1]]
    #expect(shown() == turned && group.places == [[0, 0], [30, 0], [100, 0]] && group.status.board?.revision.value == 9)
    #expect(try group.adjust(.mirrorVertically)
        == "Mirrored 2 pictures vertically. Picture 3 is at X 100, Y 0. 100 by 40 pixels, mirrored horizontally, turned right")
    #expect(shown() == [start[0], [5, 10, 20, 50, 1, 0, 1, 2], [0, 0, 40, 100, 1, 0, 1, 1]] && group.status.board?.revision.value == 10)
    try group.undo()
    #expect(shown() == turned)
    group.selection.select(.picture(group.sheet.rounds[0].panels[2].id))
    // What was done names the axis on the screen, and then how the picture lies names those of the file, which mirrors before it turns.
    #expect(try group.adjust(.mirrorHorizontally)
        == "Mirrored Picture 3 horizontally. X 100, Y 0. 100 by 40 pixels, mirrored vertically, turned right")
    #expect(shown() == [turned[0], turned[1], [0, 0, 40, 100, 0, 1, 1, 1]])
    try group.undo()
    try group.undo()
    #expect(shown() == start && group.held.preview == nil)
}

@Test("Match gives pictures the side that shows of the one that leads and Reset the look of their image, in place, and neither writes what is so already")
func matchedGroup() throws -> Void {
    var group = try GroupBoard()
    func sides() -> [[Int]] { group.sheet.rounds[0].panels.map { [$0.transform.displayed.width, $0.transform.displayed.height] } }
    func resets() -> Bool {
        BoardFocus(holder: .canvas, isCovered: false, isRowOpen: false).action(for: .adjust(.reset), on: group.selection) != nil
    }
    group.select(0, 2)
    #expect(try group.adjust(.match(.height)) == "nothing" && group.status.board?.revision.value == 7 && !resets())
    #expect(try group.adjust(.reset) == "nothing")
    #expect(try group.adjust(.match(.width)) == "Matched 2 pictures in width. Picture 3 is at X 100, Y 0. 40 by 100 pixels")
    #expect(sides() == [[40, 200], [30, 100], [40, 100]] && group.status.board?.revision.value == 8 && resets())
    #expect(try group.adjust(.turnRight).hasPrefix("Turned 2 pictures right. "))
    group.selection.select(.picture(group.sheet.rounds[0].panels[0].id))
    #expect(try group.adjust(.reset) == "Reset Picture 1. X 0, Y 0. 20 by 100 pixels")
    #expect(sides() == [[20, 100], [30, 100], [100, 40]] && group.places == [[0, 0], [30, 0], [100, 0]] && !resets())
    try group.undo()
    #expect(sides() == [[200, 40], [30, 100], [100, 40]] && group.status.board?.revision.value == 11)
}

@Test("Align and Match take two pictures, Distribute three and Turn any, with no key of their own and nothing while a round or a mark is selected")
func arrangementCommands() throws -> Void {
    var group = try GroupBoard()
    func enabled(_ holder: BoardFocus.Holder = .canvas) -> [Bool] {
        [.align(.left), .align(.bottom), .distribute(.across), .distribute(.down)].map { (arrangement: PictureArrangement) in
            BoardFocus(holder: holder, isCovered: false, isRowOpen: false).action(for: .arrange(arrangement), on: group.selection)
                == .arrange(arrangement)
        }
    }
    let turn = { (holder: BoardFocus.Holder) in
        BoardFocus(holder: holder, isCovered: false, isRowOpen: false).action(for: .adjust(.turnRight), on: group.selection)
    }
    #expect(turn(.canvas) == nil)
    group.select(1)
    #expect(turn(.canvas) == .adjust(.turnRight) && turn(.other) == .adjust(.turnRight) && turn(.text) == nil)
    let match = { BoardFocus(holder: .canvas, isCovered: false, isRowOpen: false).action(for: .adjust(.match(.width)), on: group.selection) }
    #expect(enabled() == [false, false, false, false] && match() == nil)
    group.select(1, 0)
    #expect(enabled() == [true, true, false, false] && match() == .adjust(.match(.width)))
    group.select(2, 1, 0)
    #expect(enabled() == [true, true, true, true] && enabled(.text) == [false, false, false, false])
    group.selection.selectRound()
    #expect(enabled() == [false, false, false, false] && turn(.canvas) == nil)
    let mark = TwoPictures().marks[0].id
    #expect(MarkKeys.action(for: .arrange(.align(.top)), holder: .board(.canvas), selected: mark) == .ignore)
    #expect(MarkKeys.action(for: .adjust(.mirrorVertically), holder: .board(.canvas), selected: mark) == .ignore)
}
