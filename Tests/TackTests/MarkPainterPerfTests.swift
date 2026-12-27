import CoreGraphics
import Foundation
@testable import TackCore
import TackViewer
import Testing

private let tile = 512

private func markID(_ number: Int) -> MarkID {
    MarkID(rawValue: "m-00000000-0000-4000-8000-" + String(format: "%012x", number))!
}

private func point(_ x: Double, _ y: Double) -> MarkPoint {
    MarkPoint(x: x, y: y)!
}

private func stroke(_ width: Double) -> Stroke {
    Stroke(width: MarkLength(width)!, color: MarkColor("#ff0000")!)
}

/// A note reading "A" at size 10, which sets as one line: padding 5, a line 14 tall, 24 tall in all
/// when it is at least 20 wide.
private func noteA(_ number: Int, at: MarkPoint, width: Double = 100, on panel: PanelID? = nil) -> Mark {
    let note = Note(
        at: at, text: NoteText("A")!, size: MarkLength(10)!, width: MarkLength(width)!, color: MarkColor("#000000")!,
        fill: MarkColor("#ffffff")!)
    return Mark(id: markID(number), panel: panel, shape: .note(note))
}

private func line(_ number: Int, from: MarkPoint, to: MarkPoint) -> Mark {
    Mark(id: markID(number), panel: nil, shape: .line(MarkSegment(from: from, to: to)!, stroke(2)))
}

/// What making a painter of `marks` for a 512 x 512 px context built, or the error it failed with.
private func work(
    _ marks: [Mark], layout: BoardLayout = BoardLayout(rounds: []), origin: ScenePoint = ScenePoint(x: 0, y: 0),
    scale: Double = 1
) -> Result<MarkWork, TackError> {
    var work = MarkWork()
    do throws(TackError) {
        _ = try MarkPainter(marks: marks, layout: layout, origin: origin, scale: scale, width: tile, height: tile, work: &work)
    } catch {
        return .failure(error)
    }
    return .success(work)
}

private let nothing = MarkWork()
private let oneNote = MarkWork(layouts: 1, paths: 0, paints: 1, kept: 1)
private let oneStroke = MarkWork(layouts: 0, paths: 1, paints: 1, kept: 1)

/// The six stroke kinds, each from `from` to `to`, 2 wide.
private func strokes(from: MarkPoint, to: MarkPoint) -> [(name: String, mark: Mark)] {
    let box = MarkBox(from: from, to: to)!
    let segment = MarkSegment(from: from, to: to)!
    let shapes: [(String, MarkShape)] = [
        ("circle", .circle(box, stroke(2))), ("rect", .rect(box, stroke(2))), ("line", .line(segment, stroke(2))),
        ("dashed", .dashed(segment, stroke(2))), ("arrow", .arrow(segment, stroke(2))),
        ("pen", .pen(MarkPath([from, to])!, stroke(2))),
    ]
    return shapes.map { ($0.0, Mark(id: markID(1), panel: nil, shape: $0.1)) }
}

@Test("A mark whose ink box misses the context costs no layout, path or paint, and one that reaches it by a pixel costs one: a note past each of three edges, a note above the top edge, whose height takes its layout, and every kind of stroke touching each of the four edges with its full width")
func missesBuildNoPaint() {
    // A note 100 wide at x -100 ends at 0, and one at 512 on either axis starts on the edge.
    for at in [point(-100, 10), point(512, 10), point(10, 512)] {
        #expect(work([noteA(1, at: at)]) == .success(nothing), "\(at)")
    }
    for at in [point(-99, 10), point(511, 10), point(10, 511)] {
        #expect(work([noteA(1, at: at)]) == .success(oneNote), "\(at)")
    }
    // 24 tall from y -24 ends at 0: only the layout tells.
    #expect(work([noteA(1, at: point(10, -24))]) == .success(MarkWork(layouts: 1, paths: 0, paints: 0, kept: 0)))
    #expect(work([noteA(1, at: point(10, -23))]) == .success(oneNote))

    // A line 2 wide to x -2 has an ink box that ends at 0.
    #expect(work([line(1, from: point(-20, 10), to: point(-2, 10))]) == .success(nothing))
    #expect(work([line(1, from: point(-20, 10), to: point(-1, 10))]) == .success(oneStroke))
    // A pen reaches by a point that is neither its first nor its last.
    let pen = Mark(
        id: markID(1), panel: nil, shape: .pen(MarkPath([point(-20, 10), point(1, 10), point(-20, 20)])!, stroke(2)))
    #expect(work([pen]) == .success(oneStroke))

    // Each side: the corners that leave the ink box touching the context, then the ones a pixel in.
    let sides: [(name: String, miss: (MarkPoint, MarkPoint), hit: (MarkPoint, MarkPoint))] = [
        ("left", (point(-20, 10), point(-2, 30)), (point(-20, 10), point(-1, 30))),
        ("right", (point(514, 10), point(530, 30)), (point(513, 10), point(530, 30))),
        ("top", (point(10, -20), point(30, -2)), (point(10, -20), point(30, -1))),
        ("bottom", (point(10, 514), point(30, 530)), (point(10, 513), point(30, 530))),
    ]
    for side in sides {
        for (name, mark) in strokes(from: side.miss.0, to: side.miss.1) {
            #expect(work([mark]) == .success(nothing), "\(name) touching the \(side.name) edge")
        }
        for (name, mark) in strokes(from: side.hit.0, to: side.hit.1) {
            #expect(work([mark]) == .success(oneStroke), "\(name) a pixel past the \(side.name) edge")
        }
    }
}

@Test("A mark that lands on a point that is not finite, or whose note box has a height that is not, is refused and never left out: a line whose end overflows, and a note far right of the context whose height overflows")
func marksNotFiniteAreRefused() {
    // At 32x the line's end lands at infinity.
    let far = line(1, from: point(0, 10), to: point(1e308, 10))
    #expect(work([far], scale: 32) == .failure(.markTooLarge(id: markID(1), field: "to", value: "[1e+308,10]")))
    // At 1e307x the note starts 1e307 px right of the context, and its height, 19 x 1e307, is infinite.
    let tall = noteA(2, at: point(1, 0), width: 10)
    #expect(work([tall], scale: 1e307) == .failure(.markTooLarge(id: markID(2), field: "at", value: "[1,0]")))
}

@Test("A note on a panel whose image ends at the context's top edge costs no layout once it is found small enough to draw, and a mark too large is still refused in layer order: the first whose box reaches the context, whether or not the image shows it, and one whose box only touches the context is passed over")
func clippedNotesKeepRefusalOrder() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "p.tack", in: folder).status == 0)
    try writeImage(folder.path("square.png"), width: 100, height: 100, shade: 1)
    #expect(try tack("add", "p.tack", "square.png", in: folder).status == 0)
    let board = try BoardFolder.open(at: URL(fileURLWithPath: folder.path("p.tack"), isDirectory: true)).read()
    let layout = BoardLayout(rounds: board.rounds)
    let placement = try #require(layout.placements.first)
    try #require(placement.imageFrame == SceneRect(x: 0, y: 48, width: 100, height: 100))
    let panel = placement.panel.id
    // The image's bottom edge is the context's top edge, so the image's y 90 lands at -10.
    let origin = ScenePoint(x: 0, y: 148)
    func built(_ marks: [Mark]) -> Result<MarkWork, TackError> {
        work(marks, layout: layout, origin: origin)
    }

    // The box runs from -10 to 14, into the context, where the image shows none of it.
    let ordinary = noteA(1, at: point(0, 90), on: panel)
    #expect(built([ordinary]) == .success(nothing))

    let n = noteA(2, at: point(0, 90), width: 4_194_305, on: panel)
    let m = noteA(3, at: point(0, 90), width: 4_194_305, on: panel)
    #expect(built([ordinary, n, m]) == .failure(.markTooLarge(id: markID(2), field: "width", value: "4194305")))
    // From -24 the box ends at 0 and misses the context: the next mark is the first to refuse.
    let touching = noteA(2, at: point(0, 76), width: 4_194_305, on: panel)
    #expect(built([ordinary, touching, m]) == .failure(.markTooLarge(id: markID(3), field: "width", value: "4194305")))
    #expect(built([noteA(2, at: point(0, 90), width: 4_194_304, on: panel)]) == .success(nothing))
    // A point too far is named before a width too large.
    let farLeft = noteA(2, at: point(-4_194_305, 90), width: 4_194_400, on: panel)
    #expect(built([ordinary, farLeft, m]) == .failure(.markTooLarge(id: markID(2), field: "at", value: "[-4194305,90]")))
}

private func note(
    _ number: Int, _ text: String, at: MarkPoint, width: Double = 100, size: Double = 10, color: String = "#000000",
    fill: String = "#ffffff", on panel: PanelID? = nil
) -> Mark {
    let note = Note(
        at: at, text: NoteText(text)!, size: MarkLength(size)!, width: MarkLength(width)!, color: MarkColor(color)!,
        fill: MarkColor(fill)!)
    return Mark(id: markID(number), panel: panel, shape: .note(note))
}

/// How many notes a painter of `marks` for a 512 x 512 px tile of `generation` sets on `lane`, while the
/// generations `live` are painted.
private func wraps(
    on lane: NoteLayouts, _ marks: [Mark], origin: ScenePoint = ScenePoint(x: 0, y: 0), scale: Double = 1,
    generation: Int = 1, live: Set<Int> = [1]
) -> Result<Int, TackError> {
    lane.queue.sync {
        var work = MarkWork()
        do throws(TackError) {
            _ = try MarkPainter(
                marks: marks, layout: BoardLayout(rounds: []), origin: origin, scale: scale, width: tile, height: tile,
                lines: .lane(lane, generation: generation, live: live), work: &work)
        } catch {
            return .failure(error)
        }
        return .success(work.layouts)
    }
}

@Test("A lane sets a note's text once for every tile that shows it: two notes alike, at each origin and scale, in a new generation while one that used it is still painted, moved or filled otherwise; it sets it again on another lane, once no generation still painted used it, and for another text, width, size or colour, where a letter spelt with other code points is another text")
func layoutsSurviveTileChanges() {
    let twins = [note(1, "red blue", at: point(1, 1)), note(2, "red blue", at: point(5, 5))]
    let lane = NoteLayouts(label: "tack.test.lane-a")
    #expect(wraps(on: lane, twins) == .success(1))
    #expect(wraps(on: lane, twins, origin: ScenePoint(x: 1, y: 0)) == .success(0))
    #expect(wraps(on: lane, twins, scale: 32) == .success(0))
    #expect(wraps(on: lane, twins, origin: ScenePoint(x: 1, y: 0), scale: 32) == .success(0))

    // Another lane of the window, and a lane of another window, each set it themselves.
    #expect(wraps(on: NoteLayouts(label: "tack.test.lane-b"), twins) == .success(1))
    #expect(wraps(on: NoteLayouts(label: "tack.test.other-window"), twins) == .success(1))

    // Generation 2 comes while 1 is displayed, then replaces it; 3 replaces every generation that used the text.
    #expect(wraps(on: lane, twins, generation: 2, live: [1, 2]) == .success(0))
    #expect(wraps(on: lane, twins, generation: 2, live: [2]) == .success(0))
    #expect(wraps(on: lane, twins, generation: 3, live: [3]) == .success(1))

    let moved = [note(1, "red blue", at: point(9, 9), fill: "#ff0000")]
    #expect(wraps(on: lane, moved, generation: 3, live: [3]) == .success(0))
    let others = [
        note(1, "blue red", at: point(1, 1)), note(1, "red blue", at: point(1, 1), width: 99),
        note(1, "red blue", at: point(1, 1), size: 11), note(1, "red blue", at: point(1, 1), color: "#ff0000"),
    ]
    for other in others {
        #expect(wraps(on: lane, [other], generation: 3, live: [3]) == .success(1), "\(other.shape)")
        #expect(wraps(on: lane, [other], generation: 3, live: [3]) == .success(0), "\(other.shape)")
    }
    // e with an acute accent as one code point, then as two: equal as strings, other bytes.
    let accents = [note(1, "caf\u{E9}", at: point(1, 1)), note(2, "cafe\u{301}", at: point(1, 40))]
    #expect(wraps(on: lane, accents, generation: 3, live: [3]) == .success(2))
}

/// The pixels a painter of `marks` draws into a clear 512 x 512 px context, top row first; with a lane,
/// on its queue and with its layouts.
private func pixels(
    _ marks: [Mark], layout: BoardLayout, origin: ScenePoint, scale: Double, lane: NoteLayouts? = nil
) throws -> Data {
    func drawn() throws -> Data {
        var work = MarkWork()
        let painter = try MarkPainter(
            marks: marks, layout: layout, origin: origin, scale: scale, width: tile, height: tile,
            lines: lane.map { .lane($0, generation: 1, live: [1]) } ?? .fresh, work: &work)
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: nil, width: tile, height: tile, bitsPerComponent: 8, bytesPerRow: tile * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: tile, height: tile))
        painter.draw(into: context)
        return Data(bytes: try #require(context.data), count: tile * tile * 4)
    }
    guard let lane else { return try drawn() }
    return try lane.queue.sync(execute: drawn)
}

@Test("A tile painted with a lane's layouts has the pixels of one painted with every note set afresh, the first time and once the lane holds them: notes alike but for their text by turns, with other fills, blank lines, a CR LF, a word too long for its line, one over another, and one its panel's image cuts")
func cachedPixelsMatchFresh() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "p.tack", in: folder).status == 0)
    try writeImage(folder.path("wide.png"), width: 200, height: 120, shade: 1)
    #expect(try tack("add", "p.tack", "wide.png", in: folder).status == 0)
    let layout = BoardLayout(rounds: try BoardFolder.open(at: URL(fileURLWithPath: folder.path("p.tack"), isDirectory: true)).read().rounds)
    let placement = try #require(layout.placements.first)
    try #require(placement.imageFrame == SceneRect(x: 0, y: 48, width: 200, height: 120))
    let panel = placement.panel.id
    let first = "red blue green"
    let second = "one two three four"
    let marks = [
        note(1, first, at: point(4, 4), width: 60), note(2, second, at: point(70, 4), width: 60),
        note(3, first, at: point(4, 60), width: 60, fill: "#ffff00"), note(4, second, at: point(70, 60), width: 60, fill: "#00ffff"),
        note(5, "top\n\nbottom", at: point(4, 110), width: 60), note(6, "left\r\nright", at: point(70, 110), width: 60),
        note(7, "supercalifragilisticexpialidocious", at: point(4, 170), width: 50),
        note(8, "under the next note", at: point(60, 180), width: 70), note(9, "over the last note", at: point(80, 190), width: 70),
        // On the image from x 150: the image's right edge, at 200, cuts it.
        note(10, "cut by the right edge of the image", at: point(150, 20), width: 100, on: panel),
    ]
    let lane = NoteLayouts(label: "tack.test.lane")
    let views: [(origin: ScenePoint, scale: Double)] = [
        (ScenePoint(x: 0, y: 0), 1), (ScenePoint(x: -3, y: -3), 2), (ScenePoint(x: 30, y: 40), 4), (ScenePoint(x: 140, y: 60), 8),
    ]
    for view in views {
        let fresh = try pixels(marks, layout: layout, origin: view.origin, scale: view.scale)
        #expect(fresh.contains { $0 != 0 }, "\(view)")
        #expect(try pixels(marks, layout: layout, origin: view.origin, scale: view.scale, lane: lane) == fresh, "\(view)")
        #expect(try pixels(marks, layout: layout, origin: view.origin, scale: view.scale, lane: lane) == fresh, "\(view)")
    }
    // The two texts draw other pixels, so a lane that gave one note another's lines would show.
    let swapped = [note(1, second, at: point(4, 4), width: 60), note(2, first, at: point(70, 4), width: 60)]
    let origin = ScenePoint(x: 0, y: 0)
    let asGiven = try pixels(Array(marks.prefix(2)), layout: layout, origin: origin, scale: 1, lane: lane)
    let turned = try pixels(swapped, layout: layout, origin: origin, scale: 1, lane: lane)
    #expect(asGiven != turned)
    #expect(turned == (try pixels(swapped, layout: layout, origin: origin, scale: 1)))
}

/// What `work` gives when it runs on a free lane of `lanes`.
@MainActor
private func onLane<Output: Sendable>(_ lanes: MarkLanes, _ work: @escaping @Sendable (NoteLayouts) -> Output) async -> Output {
    await withCheckedContinuation { continuation in
        lanes.run(work) { continuation.resume(returning: $0) }
    }
}

/// What `work` gives on each of the two lanes of `lanes`, both free: both pieces are handed over before
/// the main thread can take either's end, so neither lane is free again for the other.
@MainActor
private func onBothLanes<Output: Sendable>(
    _ lanes: MarkLanes, _ work: @escaping @Sendable (NoteLayouts) -> Output
) async -> [Output] {
    await withCheckedContinuation { continuation in
        var outputs: [Output] = []
        for _ in 0..<2 {
            lanes.run(work) { output in
                outputs.append(output)
                if outputs.count == 2 { continuation.resume(returning: outputs) }
            }
        }
    }
}

@Test("A window's two lanes each take one piece of work at a time and are free again when it ends; when the generations painted change, both let go of the lines none of them used, and a closed window's lanes let go of all")
@MainActor
func lanesKeepOnlyLiveLines() async {
    let lanes = MarkLanes(count: 2, label: "tack.test.lanes")
    let text = [note(1, "red blue", at: point(1, 1))]
    /// Paints a tile of `generation` on the lane, and gives the lane and how many texts it then holds.
    @Sendable func paint(generation: Int, live: Set<Int>) -> @Sendable (NoteLayouts) -> (lane: NoteLayouts, notes: Int) {
        { lane in
            var work = MarkWork()
            _ = try? MarkPainter(
                marks: text, layout: BoardLayout(rounds: []), origin: ScenePoint(x: 0, y: 0), scale: 1, width: tile,
                height: tile, lines: .lane(lane, generation: generation, live: live), work: &work)
            return (lane, lane.held.notes)
        }
    }
    // Two pieces of work handed over in one turn of the main thread, before either can end, take the two
    // lanes, and the next one takes a lane again.
    let both = await onBothLanes(lanes, paint(generation: 1, live: [1]))
    let (one, two) = (both[0], both[1])
    #expect(one.lane !== two.lane)
    #expect(one.notes == 1)
    #expect(two.notes == 1)
    let third = await onLane(lanes, paint(generation: 1, live: [1]))
    #expect(third.lane === one.lane || third.lane === two.lane)
    #expect(third.notes == 1)

    // Generation 2 replaces 1, and no tile of it is painted: both lanes drop what only 1 used.
    lanes.keep(live: [2])
    #expect(one.lane.queue.sync { one.lane.held.notes } == 0)
    #expect(two.lane.queue.sync { two.lane.held.notes } == 0)

    let again = await onLane(lanes, paint(generation: 2, live: [2]))
    #expect(again.notes == 1)
    lanes.close()
    #expect(one.lane.queue.sync { one.lane.held.notes } == 0)
    #expect(two.lane.queue.sync { two.lane.held.notes } == 0)
}
