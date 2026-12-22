import CoreGraphics
import Foundation
@testable import TackCore
import Testing

private func markID(_ number: Int) -> MarkID {
    MarkID(rawValue: "m-00000000-0000-4000-8000-" + String(format: "%012x", number))!
}

private func point(_ x: Double, _ y: Double) -> MarkPoint {
    MarkPoint(x: x, y: y)!
}

private func stroke(_ width: Double, _ color: String = "#ff0000") -> Stroke {
    Stroke(width: MarkLength(width)!, color: MarkColor(color)!)
}

/// The layout of a board of one round, two panels to a row, each panel an image of one of `sizes`, and
/// the panels' ids in order.
private func boardLayout(_ sizes: [(width: Int, height: Int)]) -> (layout: BoardLayout, panels: [PanelID]) {
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let panels = sizes.enumerated().map { index, size in
        Panel(
            id: PanelID(rawValue: "p-00000000-0000-4000-8000-" + String(format: "%012x", index))!, label: nil, image: image,
            size: PixelSize(width: size.width, height: size.height)!)
    }
    let round = Round(id: RoundID(rawValue: "r-00000000-0000-4000-8000-000000000000")!, columns: ColumnCount(2)!, panels: panels)!
    return (BoardLayout(board: Board(revision: Revision(1), rounds: [round], marks: [])), panels.map(\.id))
}

/// A view of a board: the scene point at a bitmap's top-left corner, the bitmap's pixels per scene pixel,
/// and its size in pixels.
private struct View: CustomStringConvertible {
    let origin: ScenePoint
    let scale: Double
    let width: Int
    let height: Int

    var description: String { "origin (\(origin.x), \(origin.y)) scale \(scale) size \(width) x \(height)" }
}

/// A clear bitmap as a tile's is: 8-bit sRGB, premultiplied, red first, the top row first in memory.
private func clearBitmap(_ view: View) throws -> CGContext {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
        data: nil, width: view.width, height: view.height, bitsPerComponent: 8, bytesPerRow: view.width * 4, space: space,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
    context.clear(CGRect(x: 0, y: 0, width: view.width, height: view.height))
    return context
}

private func bytes(of context: CGContext) throws -> Data {
    Data(bytes: try #require(context.data), count: context.bytesPerRow * context.height)
}

/// A bitmap as `clearBitmap` gives, holding `backdrop`, its pixels top row first, when one is given.
private func bitmap(_ view: View, holding backdrop: Data?) throws -> CGContext {
    let context = try clearBitmap(view)
    if let backdrop {
        try #require(backdrop.count == context.bytesPerRow * context.height)
        backdrop.copyBytes(to: try #require(context.data).assumingMemoryBound(to: UInt8.self), count: backdrop.count)
    }
    return context
}

/// The pixels of `marks` over `backdrop`, or over a clear bitmap, each note set afresh; with `clipped`, in
/// a context clipped to the board's bounds, the rectangle worked out here and the clip set outside the
/// painter. Fails as the painter does.
private func plainPixels(
    _ marks: [Mark], layout: BoardLayout, view: View, clipped: Bool, over backdrop: Data? = nil
) throws -> Data {
    let painter = try MarkPainter(
        marks: marks, layout: layout, origin: view.origin, scale: view.scale, width: view.width, height: view.height)
    let context = try bitmap(view, holding: backdrop)
    guard clipped else {
        painter.draw(into: context)
        return try bytes(of: context)
    }
    let bounds = layout.bounds
    let board = CGRect(
        x: (bounds.minX - view.origin.x) * view.scale, y: (bounds.minY - view.origin.y) * view.scale,
        width: bounds.size.width * view.scale, height: bounds.size.height * view.scale
    ).intersection(CGRect(x: 0, y: 0, width: view.width, height: view.height))
    guard !board.isEmpty else { return try bytes(of: context) }
    context.saveGState()
    context.clip(to: CGRect(x: board.minX, y: Double(view.height) - board.maxY, width: board.width, height: board.height))
    painter.draw(into: context)
    context.restoreGState()
    return try bytes(of: context)
}

/// The pixels a tile's painter of `marks` draws over a clear bitmap with no clip, on a lane of its own.
private func lanePixels(_ marks: [Mark], layout: BoardLayout, view: View) throws -> Data {
    let lane = NoteLayouts(label: "tack.test.tile")
    return try lane.queue.sync {
        let painter = try MarkPainter(
            marks: marks, layout: layout, origin: view.origin, scale: view.scale, width: view.width, height: view.height,
            layouts: lane, generation: 1, live: [1])
        let context = try clearBitmap(view)
        painter.draw(into: context)
        return try bytes(of: context)
    }
}

@Test("A tile's painter clips its marks to the board's bounds itself, drawn into a context with no clip: where the board's right and bottom edges cross the bitmap between pixels, where the board fills it, and where the board misses it")
func tilePainterClipsToBoard() throws {
    // One image 200 x 120 under a label band 48 tall: the board is 200 x 168.
    let (layout, panels) = boardLayout([(200, 120)])
    try #require(layout.bounds == SceneRect(x: 0, y: 0, width: 200, height: 168))
    let marks = [
        // Both run past the board's right and bottom edges.
        Mark(id: markID(1), panel: nil, shape: .line(MarkSegment(from: point(140, 110), to: point(260, 200))!, stroke(30))),
        Mark(id: markID(2), panel: panels[0], shape: .circle(MarkBox(from: point(150, 60), to: point(230, 140))!, stroke(12, "#0000ff"))),
    ]
    // The board's right edge lands at x 64.61 and its bottom edge at y 61.49.
    let crossing = View(origin: ScenePoint(x: 150.3, y: 120.7), scale: 1.3, width: 96, height: 80)
    let clipped = try plainPixels(marks, layout: layout, view: crossing, clipped: true)
    // The clip takes ink away here, so a painter that left it out would show.
    #expect(clipped != (try plainPixels(marks, layout: layout, view: crossing, clipped: false)))
    #expect(try lanePixels(marks, layout: layout, view: crossing) == clipped)

    let inside = View(origin: ScenePoint(x: 100, y: 60), scale: 1, width: 96, height: 80)
    let filled = try plainPixels(marks, layout: layout, view: inside, clipped: true)
    #expect(filled.contains { $0 != 0 })
    #expect(try lanePixels(marks, layout: layout, view: inside) == filled)

    // The line's ink box reaches this bitmap, which lies right of the board.
    let beside = View(origin: ScenePoint(x: 200.5, y: 100), scale: 1, width: 96, height: 80)
    #expect(try plainPixels(marks, layout: layout, view: beside, clipped: false).contains { $0 != 0 })
    #expect(try lanePixels(marks, layout: layout, view: beside) == Data(count: 96 * 80 * 4))
}

/// A tile's painter of `marks`, with a lane's layouts when `lane` is given, on whose queue this must then
/// run, and what making it built. Fails as the painter does.
private func tilePainter(
    _ marks: [Mark], layout: BoardLayout, view: View, lane: NoteLayouts? = nil
) throws -> (painter: MarkPainter, work: MarkWork) {
    var work = MarkWork()
    let painter = try MarkPainter(
        marks: marks, layout: layout, origin: view.origin, scale: view.scale, width: view.width, height: view.height,
        lines: lane.map { .lane($0, generation: 1, live: [1]) } ?? .fresh, tile: true, work: &work)
    return (painter, work)
}

/// The pixels `painter` draws over `backdrop`, or over a clear bitmap, with no clip.
private func pixels(of painter: MarkPainter, view: View, over backdrop: Data? = nil) throws -> Data {
    let context = try bitmap(view, holding: backdrop)
    painter.draw(into: context)
    return try bytes(of: context)
}

/// Numbers that follow from a seed alone: SplitMix64.
private struct Numbers {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9e37_79b9_7f4a_7c15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xbf58_476d_1ce4_e5b9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94d0_49bb_1331_11eb
        return mixed ^ (mixed >> 31)
    }

    /// A whole number from 0 up to, not including, `bound`.
    mutating func below(_ bound: Int) -> Int {
        Int(next() % UInt64(bound))
    }

    mutating func pick<Value>(_ values: [Value]) -> Value {
        values[below(values.count)]
    }

    /// True `percent` times in a hundred.
    mutating func chance(_ percent: Int) -> Bool {
        below(100) < percent
    }

    /// From `low` up to `high`.
    mutating func double(_ low: Double, _ high: Double) -> Double {
        low + (high - low) * Double(next() >> 11) / Double(1 << 53)
    }
}

/// A shape to stack copies of, on a panel or on the board.
private struct StackedShape {
    let panel: PanelID?
    let shape: MarkShape

    /// The shape moved `dx` to the right.
    func shifted(by dx: Double) -> MarkShape {
        func moved(_ point: MarkPoint) -> MarkPoint { MarkPoint(x: point.x + dx, y: point.y)! }
        /// A box moved: corners a hair apart can move onto one x, and then the second is set a hair off again.
        func moved(_ box: MarkBox) -> MarkBox {
            let from = moved(box.from)
            let to = moved(box.to)
            return MarkBox(from: from, to: to.x == from.x ? MarkPoint(x: from.x.nextUp, y: to.y)! : to)!
        }
        switch shape {
        case .note(let note):
            return .note(Note(at: moved(note.at), text: note.text, size: note.size, width: note.width, color: note.color, fill: note.fill))
        case .circle(let box, let stroke): return .circle(moved(box), stroke)
        case .rect(let box, let stroke): return .rect(moved(box), stroke)
        case .line(let segment, let stroke): return .line(MarkSegment(from: moved(segment.from), to: moved(segment.to))!, stroke)
        case .dashed(let segment, let stroke): return .dashed(MarkSegment(from: moved(segment.from), to: moved(segment.to))!, stroke)
        case .arrow(let segment, let stroke): return .arrow(MarkSegment(from: moved(segment.from), to: moved(segment.to))!, stroke)
        case .pen(let path, let stroke): return .pen(MarkPath(path.points.map(moved))!, stroke)
        }
    }
}

private let palette = ["#000000", "#ffffff", "#ff0000", "#00c040", "#3366cc", "#fff8e0", "#808080"]
private let words = ["red", "blue", "a", "wrap", "supercalifragilistic", "to", "caf\u{E9}", "note\nline"]

/// A view of the board `layout` lays out and a stack of marks in it, from `numbers`: copies of a few shapes
/// of all seven kinds, some copies moved 1/32 of a scene pixel, on the board and on its panels, with
/// positions and widths on and off whole bitmap pixels, strokes thin and wide enough to cover the bitmap,
/// and shapes whose points land on one point of the bitmap.
private func stackedMarks(_ numbers: inout Numbers, layout: BoardLayout) -> (view: View, marks: [Mark]) {
    let scale = numbers.pick([1, 2, 0.5, 4, 32, 1.3, 0.37, 0.0625])
    let width = numbers.pick([48, 40, 64])
    let height = numbers.pick([40, 56, 33])
    // The view looks at a corner of the board, of a panel's image, or at the middle of one.
    var corners: [ScenePoint] = [ScenePoint(x: layout.bounds.maxX, y: layout.bounds.maxY), ScenePoint(x: 0, y: 0)]
    for placement in layout.placements {
        let frame = placement.imageFrame
        corners.append(frame.origin)
        corners.append(ScenePoint(x: frame.maxX, y: frame.maxY))
        corners.append(ScenePoint(x: frame.minX + frame.size.width / 2, y: frame.minY + frame.size.height / 2))
    }
    let focus = numbers.pick(corners)
    // The corner lands on a whole pixel of the bitmap, or between two.
    let whole = numbers.chance(50)
    func landing(_ extent: Int) -> Double {
        whole ? Double(numbers.below(extent)) : numbers.double(0, Double(extent))
    }
    let origin = ScenePoint(x: focus.x - landing(width) / scale, y: focus.y - landing(height) / scale)
    let view = View(origin: origin, scale: scale, width: width, height: height)

    /// A point of a mark on `panel` that lands in or near the bitmap, on a whole pixel when `aligned`.
    func localPoint(on panel: PanelID?, aligned: Bool) -> MarkPoint {
        let frame = panel.map { id in layout.placements.first { $0.panel.id == id }!.imageFrame.origin } ?? ScenePoint(x: 0, y: 0)
        let x = aligned ? Double(numbers.below(2 * width) - width / 2) : numbers.double(-Double(width) / 2, 1.5 * Double(width))
        let y = aligned ? Double(numbers.below(2 * height) - height / 2) : numbers.double(-Double(height) / 2, 1.5 * Double(height))
        return MarkPoint(x: origin.x + x / scale - frame.x, y: origin.y + y / scale - frame.y)!
    }
    /// A second point so near `point` that the two land on one point of the bitmap, or within a hair of it.
    func twin(of point: MarkPoint) -> MarkPoint {
        MarkPoint(x: point.x.nextUp, y: point.y.nextUp)!
    }
    func someStroke() -> Stroke {
        // In bitmap pixels: hairlines, whole widths, odd ones, and one that covers the bitmap from anywhere in it.
        let pixels = numbers.pick([0.5, 1, 2, 4, 3.3, 9, 17.5, 4 * Double(max(width, height))])
        return Stroke(width: MarkLength(pixels / scale)!, color: MarkColor(numbers.pick(palette))!)
    }
    func someShape() -> StackedShape {
        let panel = numbers.chance(50) ? numbers.pick(layout.placements).panel.id : nil
        let aligned = numbers.chance(50)
        let from = localPoint(on: panel, aligned: aligned)
        // One time in six the shape's points all land on one point.
        let collapsed = numbers.chance(16)
        var to = collapsed ? twin(of: from) : localPoint(on: panel, aligned: aligned)
        // A box's corners differ on both axes, and a segment's ends differ.
        if to.x == from.x || to.y == from.y { to = MarkPoint(x: from.x + 3 / scale, y: from.y + 5 / scale)! }
        let shape: MarkShape
        switch numbers.below(7) {
        case 0:
            let size = numbers.pick([6, 11, 14.5]) / scale
            let boxWidth = numbers.pick([10, 24, 37.5, 4 * Double(max(width, height))]) / scale
            let text = (0...numbers.below(4)).map { _ in numbers.pick(words) }.joined(separator: " ")
            shape = .note(Note(
                at: from, text: NoteText(text)!, size: MarkLength(size)!, width: MarkLength(boxWidth)!,
                color: MarkColor(numbers.pick(palette))!, fill: MarkColor(numbers.pick(palette))!))
        case 1: shape = .circle(MarkBox(from: from, to: to)!, someStroke())
        case 2: shape = .rect(MarkBox(from: from, to: to)!, someStroke())
        case 3: shape = .line(MarkSegment(from: from, to: to)!, someStroke())
        case 4: shape = .dashed(MarkSegment(from: from, to: to)!, someStroke())
        case 5: shape = .arrow(MarkSegment(from: from, to: to)!, someStroke())
        default:
            // A point given twice, then the rest; collapsed, every point lands on the first.
            var points = [from, from, to]
            if !collapsed {
                for _ in 0..<numbers.below(5) { points.append(localPoint(on: panel, aligned: aligned)) }
            }
            shape = .pen(MarkPath(points)!, someStroke())
        }
        return StackedShape(panel: panel, shape: shape)
    }
    let shapes = (0..<(2 + numbers.below(5))).map { _ in someShape() }
    let marks = (0..<(4 + numbers.below(28))).map { index in
        let stacked = numbers.pick(shapes)
        let shape = numbers.chance(25) ? stacked.shifted(by: 1 / 32) : stacked.shape
        return Mark(id: markID(index), panel: stacked.panel, shape: shape)
    }
    return (view, marks)
}

/// Pixels for a bitmap of `view` to hold before marks are drawn: premultiplied, of every alpha, no two
/// alike in a row.
private func noise(_ numbers: inout Numbers, view: View) -> Data {
    var data = Data(capacity: view.width * view.height * 4)
    for _ in 0..<(view.width * view.height) {
        let alpha = numbers.below(256)
        for _ in 0..<3 { data.append(UInt8(numbers.below(alpha + 1))) }
        data.append(UInt8(alpha))
    }
    return data
}

@Test("A tile's painter, which leaves out hidden marks, draws the bytes of a painter that draws every mark in a context clipped to the board: stacks from a fixed seed of copies of all seven kinds, some moved 1/32 of a scene pixel, with widths and positions on and off whole pixels, boxes that are not square, shapes whose points land on one point, and board and image edges between pixels; over a clear bitmap, over one of translucent pixels and over a midtone, with notes set afresh and from a lane")
func tilePainterDrawsEveryByte() throws {
    let seed: UInt64 = 0x7ac4_2026_1219
    // Images 200 x 120, 90 x 150 and 160 x 61 in two columns: the board is 480 x 387.
    let (layout, _) = boardLayout([(200, 120), (90, 150), (160, 61)])
    var numbers = Numbers(state: seed)
    var hidden = 0
    var failures = 0
    let lane = NoteLayouts(label: "tack.test.stacks")
    for index in 0..<2000 {
        let (view, marks) = stackedMarks(&numbers, layout: layout)
        let translucent = noise(&numbers, view: view)
        let midtone = Data([UInt8](repeating: 0x60, count: view.width * view.height * 4))
        func described() -> String {
            "seed \(seed) stack \(index): \(view)\n" + marks.map { "  \($0.panel?.rawValue ?? "board") \($0.shape)" }.joined(separator: "\n")
        }
        let (painter, work) = try tilePainter(marks, layout: layout, view: view)
        hidden += work.hidden
        var equal = true
        for backdrop in [nil, translucent, midtone] {
            let expected = try plainPixels(marks, layout: layout, view: view, clipped: true, over: backdrop)
            let drawn = try pixels(of: painter, view: view, over: backdrop)
            equal = equal && drawn == expected
        }
        if index % 4 == 0 {
            let expected = try plainPixels(marks, layout: layout, view: view, clipped: true, over: translucent)
            let (fromLane, laneWork) = try lane.queue.sync {
                let (painter, work) = try tilePainter(marks, layout: layout, view: view, lane: lane)
                return (try pixels(of: painter, view: view, over: translucent), work)
            }
            equal = equal && fromLane == expected && laneWork.hidden == work.hidden
        }
        if !equal {
            failures += 1
            Issue.record("the tile's bytes differ: \(described())")
            if failures == 3 { break }
        }
    }
    // The stacks hide marks, so equal bytes are not those of a painter that leaves nothing out.
    #expect(hidden > 1000, "seed \(seed): \(hidden) marks hidden in all")
}

/// A view 48 x 33 px at scale 1 of the board of one image 200 x 120, which is 200 x 168: scene x 20 to 68
/// and y 60 to 93, inside the board and inside the image, whose top edge is at y 48.
private let inside = View(origin: ScenePoint(x: 20, y: 60), scale: 1, width: 48, height: 33)

/// A rect 4 wide whose top side runs along scene y 70 and whose corners all lie outside `inside`: there its
/// ink is rows 8 to 11 from edge to edge, every pixel of them whole.
private func band(_ number: Int, _ color: String = "#ff0000", on panel: PanelID? = nil) -> Mark {
    // On the panel, whose image starts at y 48, the same place is 48 less.
    let top: Double = panel == nil ? 70 : 22
    return Mark(id: markID(number), panel: panel, shape: .rect(MarkBox(from: point(0, top), to: point(150, top + 230))!, stroke(4, color)))
}

/// A circle 3 wide between whole pixels of `inside`, where every pixel of its edges is partly covered.
private func ring(_ number: Int) -> Mark {
    Mark(id: markID(number), panel: nil, shape: .circle(MarkBox(from: point(25.5, 62.5), to: point(55.5, 85.5))!, stroke(3, "#0000ff")))
}

/// A note reading "A" at size 20 and 100 wide: padding 10 and one line 28 tall, so its box is 48 tall.
private func sheet(_ number: Int, at: MarkPoint, text: String = "A") -> Mark {
    let note = Note(
        at: at, text: NoteText(text)!, size: MarkLength(20)!, width: MarkLength(100)!, color: MarkColor("#000000")!,
        fill: MarkColor("#ffff88")!)
    return Mark(id: markID(number), panel: nil, shape: .note(note))
}

/// A line 3 wide whose ink lies in rows 3 to 17 of `inside`.
private func slash(_ number: Int) -> Mark {
    Mark(id: markID(number), panel: nil, shape: .line(MarkSegment(from: point(25, 65), to: point(60, 75))!, stroke(3)))
}

/// What a tile's painter of `marks` for `view` leaves out, the top one first, as the numbers their ids
/// were made from, and how many drawings of single marks it took; after checking that it draws the bytes
/// of a painter that draws every mark.
private func leftOut(_ marks: [Mark], layout: BoardLayout, view: View) throws -> (hidden: [Int], rasters: Int) {
    let (painter, work) = try tilePainter(marks, layout: layout, view: view)
    #expect(try pixels(of: painter, view: view) == (try plainPixels(marks, layout: layout, view: view, clipped: true)))
    #expect(work.hidden == painter.hidden.count)
    #expect(work.kept == marks.count)
    return (painter.hidden.map { Int($0.rawValue.suffix(12), radix: 16)! }, work.rasters)
}

@Test("A tile's painter leaves out every copy but the top one of a mark whose ink covers whole pixels only, none of a mark whose edges cover pixels in part, and every mark under a copy that covers the whole tile, a mark with no copy too, but not under copies that leave the tile's last row free")
func tilePainterLeavesOutByCount() throws {
    let (layout, _) = boardLayout([(200, 120)])
    let bands = try leftOut((1...5).map { band($0) }, layout: layout, view: inside)
    #expect(bands.hidden == [4, 3, 2, 1])
    #expect(bands.rasters == 2)

    let rings = try leftOut((1...5).map(ring), layout: layout, view: inside)
    #expect(rings.hidden == [])
    #expect(rings.rasters == 2)

    // The box is scene x 10 to 110 and y 50 to 98: past the tile on every side.
    let covered = try leftOut(
        [slash(1), sheet(2, at: point(10, 50)), ring(3), sheet(4, at: point(10, 50))], layout: layout, view: inside)
    #expect(covered.hidden == [3, 2, 1])
    #expect(covered.rasters == 2)

    // The box ends at scene y 92, the top of the tile's last row, so 48 of the 1,584 pixels stay free.
    let nearly = try leftOut([slash(1), sheet(2, at: point(10, 44)), sheet(3, at: point(10, 44))], layout: layout, view: inside)
    #expect(nearly.hidden == [2])
    #expect(nearly.rasters == 2)
}

/// The error making a painter of `marks` for `view` fails with: a tile's painter with `tile`, else one that
/// draws every mark. Nil when it is made.
private func refusal(_ marks: [Mark], layout: BoardLayout, view: View, tile: Bool) -> TackError? {
    var work = MarkWork()
    do throws(TackError) {
        _ = try MarkPainter(
            marks: marks, layout: layout, origin: view.origin, scale: view.scale, width: view.width, height: view.height,
            tile: tile, work: &work)
        return nil
    } catch {
        return error
    }
}

@Test("A tile's painter fails with the first mark too large that reaches the tile as a painter of every mark does, before it leaves any out: a pen under copies that cover the whole tile, and, for a tile the board misses, a note too wide ahead of a line too long")
func tilePainterRefusesUnderCover() throws {
    let (layout, _) = boardLayout([(200, 120)])
    // The pen starts in the tile and runs past the farthest a point may lie.
    let pen = Mark(id: markID(1), panel: nil, shape: .pen(MarkPath([point(30, 70), point(5_000_000, 70)])!, stroke(3)))
    let under = [pen, sheet(2, at: point(10, 50)), sheet(3, at: point(10, 50))]
    let expected = TackError.markTooLarge(id: markID(1), field: "point", value: "[5000000,70]")
    #expect(refusal(under, layout: layout, view: inside, tile: false) == expected)
    #expect(refusal(under, layout: layout, view: inside, tile: true) == expected)
    // Without the pen the copies cover the tile, so the pen would be left out were it not refused first.
    #expect(try leftOut(Array(under.dropFirst()), layout: layout, view: inside).hidden == [2])

    // Scene x 200.5 to 296.5: right of the board, which ends at 200.
    let beside = View(origin: ScenePoint(x: 200.5, y: 100), scale: 1, width: 96, height: 80)
    let wide = Note(
        at: point(210, 105), text: NoteText("A")!, size: MarkLength(10)!, width: MarkLength(5_000_000)!,
        color: MarkColor("#000000")!, fill: MarkColor("#ffffff")!)
    let long = Mark(id: markID(2), panel: nil, shape: .line(MarkSegment(from: point(210, 110), to: point(5_000_000, 110))!, stroke(3)))
    let offBoard = [Mark(id: markID(1), panel: nil, shape: .note(wide)), long]
    let tooWide = TackError.markTooLarge(id: markID(1), field: "width", value: "5000000")
    #expect(refusal(offBoard, layout: layout, view: beside, tile: false) == tooWide)
    let lane = NoteLayouts(label: "tack.test.refusal")
    let fromLane: TackError? = lane.queue.sync {
        do throws(TackError) {
            _ = try MarkPainter(
                marks: offBoard, layout: layout, origin: beside.origin, scale: 1, width: beside.width, height: beside.height,
                layouts: lane, generation: 1, live: [1])
            return nil
        } catch {
            return error
        }
    }
    #expect(fromLane == tooWide)
}

@Test("A tile's painter draws no more marks alone than its limit allows, and keeps every copy of a mark it never drew alone, though later marks cover it: two copies each of one more mark than the limit, all on the same pixels")
func tilePainterKeepsMarksPastItsLimit() throws {
    try #require(MarkPainter.maxCertificates == 32)
    let (layout, _) = boardLayout([(200, 120)])
    // Marks 1 and 2 are the first colour, 3 and 4 the second, up to 65 and 66.
    let marks = (0..<33).flatMap { shade in
        [1, 2].map { band(2 * shade + $0, String(format: "#%02x40c0", 7 * shade)) }
    }
    let result = try leftOut(marks, layout: layout, view: inside)
    // From the top: 66 shows, its copy and both copies of the next 31 colours lie under it, and the
    // last colour, the 33rd met, is never drawn alone.
    #expect(result.hidden == Array((3...65).reversed()))
    #expect(result.rasters == 64)
}

@Test("A tile's painter tries a mark that showed again once later marks cover more: a short line shows on top, and its copy under two copies of a band that covers it is left out")
func tilePainterTriesAgainUnderMoreCover() throws {
    let (layout, _) = boardLayout([(200, 120)])
    /// A line 1.5 wide along scene y 70.4: in the tile its ink lies in rows 9 to 11, inside the band's.
    func dash(_ number: Int) -> Mark {
        Mark(id: markID(number), panel: nil, shape: .line(MarkSegment(from: point(25.3, 70.4), to: point(40.3, 70.4))!, stroke(1.5, "#0000ff")))
    }
    let result = try leftOut([dash(1), band(2), band(3), dash(4)], layout: layout, view: inside)
    #expect(result.hidden == [2, 1])
    #expect(result.rasters == 4)
}

@Test("A tile's painter takes marks alike but for their panel as two marks, and notes whose texts compare equal but are spelt with other bytes as two: it draws neither alone and leaves neither out")
func tilePainterKeepsUnlikeMarksApart() throws {
    // Two images 40 x 40 side by side, 80 apart, under label bands 48 tall.
    let (layout, panels) = boardLayout([(40, 40), (40, 40)])
    try #require(layout.placements.map(\.imageFrame) == [SceneRect(x: 0, y: 48, width: 40, height: 40), SceneRect(x: 120, y: 48, width: 40, height: 40)])
    // At a quarter scale each image is 10 x 10 px, the first at x 0 and the second at x 30.
    let both = View(origin: ScenePoint(x: 0, y: 48), scale: 0.25, width: 48, height: 33)
    /// A note that fills its panel's image: 40 wide and 48 tall, from the image's corner.
    func filling(_ number: Int, _ panel: PanelID) -> Mark {
        let note = Note(
            at: point(0, 0), text: NoteText("A")!, size: MarkLength(20)!, width: MarkLength(40)!, color: MarkColor("#000000")!,
            fill: MarkColor("#ffff88")!)
        return Mark(id: markID(number), panel: panel, shape: .note(note))
    }
    let onPanels = try leftOut([filling(1, panels[1]), filling(2, panels[0])], layout: layout, view: both)
    #expect(onPanels.hidden == [])
    #expect(onPanels.rasters == 0)

    // e with an acute accent as one code point, then as two: equal as strings, other bytes.
    let (single, _) = boardLayout([(200, 120)])
    try #require("caf\u{E9}" == "cafe\u{301}")
    let spelt = try leftOut(
        [sheet(1, at: point(10, 50), text: "caf\u{E9}"), sheet(2, at: point(10, 50), text: "cafe\u{301}")], layout: single, view: inside)
    #expect(spelt.hidden == [])
    #expect(spelt.rasters == 0)
}

@Test("The painter the app makes for a tile leaves out hidden marks, and the next one a lane makes, for a tile half a pixel off, judges its marks afresh; a painter made for an export leaves none out")
func tileInitializerLeavesOutHidden() throws {
    let (layout, _) = boardLayout([(200, 120)])
    let marks = [sheet(1, at: point(10, 50)), sheet(2, at: point(10, 50))] + (3...7).map { band($0) }
    /// The numbers of the marks the lane's painter for `view` leaves out, after checking its bytes.
    func hidden(on lane: NoteLayouts, view: View) throws -> [Int] {
        try lane.queue.sync {
            let painter = try MarkPainter(
                marks: marks, layout: layout, origin: view.origin, scale: view.scale, width: view.width, height: view.height,
                layouts: lane, generation: 1, live: [1])
            #expect(try pixels(of: painter, view: view) == (try plainPixels(marks, layout: layout, view: view, clipped: true)))
            return painter.hidden.map { Int($0.rawValue.suffix(12), radix: 16)! }
        }
    }
    let lane = NoteLayouts(label: "tack.test.wiring")
    // The top band hides its four copies, and the upper note, which covers the tile, the lower one.
    #expect(try hidden(on: lane, view: inside) == [6, 5, 4, 3, 1])
    // Half a pixel down the bands' edges cover rows in part, so every band shows; the notes still cover the tile.
    let lower = View(origin: ScenePoint(x: 20, y: 60.5), scale: 1, width: 48, height: 33)
    #expect(try hidden(on: lane, view: lower) == [1])
    #expect(try hidden(on: lane, view: inside) == [6, 5, 4, 3, 1])

    let whole = try MarkPainter(marks: marks, layout: layout, origin: inside.origin, scale: 1, width: inside.width, height: inside.height)
    #expect(whole.hidden == [])

    // As the app draws a tile: into memory the caller owns, cleared, with nothing else set on the context.
    var memory = [UInt8](repeating: 0xaa, count: inside.width * inside.height * 4)
    try memory.withUnsafeMutableBytes { buffer in
        let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
        let context = try #require(CGContext(
            data: buffer.baseAddress, width: inside.width, height: inside.height, bitsPerComponent: 8,
            bytesPerRow: inside.width * 4, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.clear(CGRect(x: 0, y: 0, width: inside.width, height: inside.height))
        try lane.queue.sync {
            let painter = try MarkPainter(
                marks: marks, layout: layout, origin: inside.origin, scale: 1, width: inside.width, height: inside.height,
                layouts: lane, generation: 1, live: [1])
            painter.draw(into: context)
        }
    }
    #expect(Data(memory) == (try plainPixels(marks, layout: layout, view: inside, clipped: true)))
}

@Test("A tile's painter leaves out no mark where an edge of the board in the tile, or of the image of a panel with a mark there, cuts through pixels, since Core Graphics then covers the pixels along that edge by what was drawn before: copies of a band that are left out when the edge lies on a pixel boundary all show when it lies half a pixel off")
func tilePainterLeavesOutNothingAcrossSoftEdges() throws {
    let (layout, panels) = boardLayout([(200, 120)])
    /// A rect 4 wide whose top side runs along scene y 70 from x 100 to 400, on the board or on the panel,
    /// whose image starts at y 48 and ends, as the board does, at x 200.
    func wideBand(_ number: Int, on panel: PanelID?) -> Mark {
        let top: Double = panel == nil ? 70 : 22
        return Mark(id: markID(number), panel: panel, shape: .rect(MarkBox(from: point(100, top), to: point(400, top + 230))!, stroke(4)))
    }
    // The board and the image end at x 40 of the tile, then at x 39.5.
    let hard = View(origin: ScenePoint(x: 160, y: 60), scale: 1, width: 48, height: 33)
    let soft = View(origin: ScenePoint(x: 160.5, y: 60), scale: 1, width: 48, height: 33)
    for panel in [nil, panels[0]] {
        let marks = (1...5).map { wideBand($0, on: panel) }
        let onHard = try leftOut(marks, layout: layout, view: hard)
        #expect(onHard.hidden == [4, 3, 2, 1], "\(panel?.rawValue ?? "board")")
        #expect(onHard.rasters == 2, "\(panel?.rawValue ?? "board")")
        let onSoft = try leftOut(marks, layout: layout, view: soft)
        #expect(onSoft.hidden == [], "\(panel?.rawValue ?? "board")")
        #expect(onSoft.rasters == 0, "\(panel?.rawValue ?? "board")")
    }

    // Two images 40 x 40, 80 apart: the first one's right edge crosses the tile, at x 20 and then at
    // x 19.5, and the board fills the tile either way.
    let (pair, images) = boardLayout([(40, 40), (40, 40)])
    let onImage = (1...5).map {
        Mark(id: markID($0), panel: images[0], shape: .rect(MarkBox(from: point(-50, 22), to: point(400, 252))!, stroke(4)))
    }
    let inner = try leftOut(onImage, layout: pair, view: View(origin: ScenePoint(x: 20, y: 60), scale: 1, width: 48, height: 33))
    #expect(inner.hidden == [4, 3, 2, 1])
    #expect(inner.rasters == 2)
    let innerSoft = try leftOut(onImage, layout: pair, view: View(origin: ScenePoint(x: 20.5, y: 60), scale: 1, width: 48, height: 33))
    #expect(innerSoft.hidden == [])
    #expect(innerSoft.rasters == 0)

    // One image 200 x 120 whose edges all lie outside the tile, as the board's do: its left and right ones
    // on whole pixels, then half a pixel off.
    let outer = try leftOut((1...5).map {
        Mark(id: markID($0), panel: panels[0], shape: .rect(MarkBox(from: point(-50, 22), to: point(400, 252))!, stroke(4)))
    }, layout: layout, view: View(origin: ScenePoint(x: 20, y: 60), scale: 1, width: 48, height: 33))
    #expect(outer.hidden == [4, 3, 2, 1])
    #expect(outer.rasters == 2)
    let outerSoft = try leftOut((1...5).map {
        Mark(id: markID($0), panel: panels[0], shape: .rect(MarkBox(from: point(-50, 22), to: point(400, 252))!, stroke(4)))
    }, layout: layout, view: View(origin: ScenePoint(x: 20.5, y: 60), scale: 1, width: 48, height: 33))
    #expect(outerSoft.hidden == [])
    #expect(outerSoft.rasters == 0)
}
