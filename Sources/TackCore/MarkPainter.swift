import CoreGraphics
import CoreText
import Foundation

/// Draws a board's marks into a bitmap context, the bottom one first: the board as seen with the scene
/// point `origin` at the context's top-left corner and `scale` context pixels per scene pixel. A mark on
/// a panel is clipped to that panel's image; a mark on the board, only to the context, and in a tile's
/// painter every mark is clipped to the board's bounds as well.
public struct MarkPainter {
    /// The farthest a point of a mark may lie from the context's top-left corner, and the most a width or
    /// a size of it may measure, in context pixels: 2^22. Past some such distance Core Graphics leaves a
    /// mark out without an error: it drew nothing of a segment across a context whose ends lay 2^28 px
    /// away, nor of a line 3.4e152 px wide.
    public static let maxReach: Double = 4_194_304

    private let paints: [Paint]
    /// Converts the displayed image rectangle to an isolated panel's native aspect ratio.
    private let outputScale: CGSize
    /// The size of the context the marks are drawn into, in pixels.
    private let width: Int
    private let height: Int
    /// What a tile's painter clips its marks to: the board's bounds within the context, in pixels from its
    /// bottom-left corner. Nil for a painter that leaves the board to its caller.
    private let boardClip: CGRect?
    /// The marks a tile's painter leaves out as hidden, the top one first.
    let hidden: [MarkID]

    /// `marks` in layer order, the bottom one first, each on the board or on a panel `layout` places, to
    /// draw into a context `width` x `height` px. Leaves out each mark whose ink box, its points grown by
    /// its full width on every side or a note's box, misses the context, however far off it lies. Fails
    /// with markTooLarge for the first mark whose ink box reaches the context and that has a point or a
    /// length past `maxReach` there, also when its ink stops short of the context.
    public init(marks: [Mark], layout: BoardLayout, origin: ScenePoint, scale: Double, width: Int, height: Int) throws(TackError) {
        var work = MarkWork()
        try self.init(marks: marks, layout: layout, origin: origin, scale: scale, width: width, height: height, work: &work)
    }

    /// Draw the panel alone. The same two ratios take its attachments and the crossing sheet ink
    /// from the displayed image to the native PNG, including independently rounded sides.
    init(isolating place: BoardLayout.Placement, marks: [Mark], layout: BoardLayout) throws(TackError) {
        let size = place.panel.transform.oriented
        let x = 1 / place.scaleX, y = 1 / place.scaleY
        let scale = max(x, y)
        var work = MarkWork()
        try self.init(marks: marks.filter { $0.panel == nil || $0.panel == place.panel.id },
                      layout: layout, origin: place.imageFrame.origin, scale: scale,
                      width: size.width, height: size.height, isolated: CGSize(width: x / scale, height: y / scale),
                      work: &work)
    }

    /// As the first initializer, for a tile of the generation of marks numbered `generation`, with each
    /// note's lines from `layouts`, where the window's generations numbered `live` are the ones still
    /// painted. Runs on `layouts.queue`, where the painter must also be drawn and let go. The painter
    /// clips its marks to the board's bounds itself, as an export of the whole board is clipped, and
    /// leaves out marks that later ones hide, which changes no pixel it draws.
    public init(
        marks: [Mark], layout: BoardLayout, origin: ScenePoint, scale: Double, width: Int, height: Int,
        layouts: NoteLayouts, generation: Int, live: Set<Int>
    ) throws(TackError) {
        var work = MarkWork()
        try self.init(
            marks: marks, layout: layout, origin: origin, scale: scale, width: width, height: height,
            lines: .lane(layouts, generation: generation, live: live), tile: true, work: &work)
    }

    /// As the public initializers, and adds what it built to `work`, also when it fails. With `tile`, the
    /// painter is a tile's, whatever its notes' lines come from.
    init(
        marks: [Mark], layout: BoardLayout, origin: ScenePoint, scale: Double, width: Int, height: Int,
        lines: NoteLineSource = .fresh, tile: Bool = false, isolated: CGSize? = nil,
        selectedExposure: [PanelID: ExposedRegion.Picture]? = nil, work: inout MarkWork
    ) throws(TackError) {
        if case .lane(let layouts, _, let live) = lines {
            layouts.prune(live: live)
        }
        let places = Dictionary(uniqueKeysWithValues: layout.placements.map { ($0.panel.id, $0) })
        let stretch = isolated ?? CGSize(width: 1, height: 1)
        outputScale = stretch
        let paintWidth = isolated == nil ? width : Int(ceil(Double(width) / stretch.width))
        let paintHeight = isolated == nil ? height : Int(ceil(Double(height) / stretch.height))
        let overlaps = isolated == nil && layout.placements.contains { $0.panel.position != nil }
        let exposure = selectedExposure ?? (overlaps && marks.contains(where: { $0.panel != nil }) ? layout.exposure : [:])
        var paints: [Paint] = []
        /// Of each paint's mark, when the painter is a tile's.
        var keys: [DrawingKey] = []
        var ids: [MarkID] = []
        for mark in marks {
            // A board's marks are on its own panels, and the layout places every panel of the board.
            let place = mark.panel.map { places[$0]! }
            let region = mark.panel.flatMap { exposure[$0]?.image }
            if region?.isHidden == true { continue }
            let space = MarkSpaceInContext(mark: mark.id, placement: place, region: region, origin: origin, scale: scale)
            guard let paint = try Paint(mark.shape, in: space, width: paintWidth, height: paintHeight, lines: lines, work: &work) else {
                continue
            }
            paints.append(paint)
            work.kept += 1
            if tile {
                keys.append(DrawingKey(mark))
                ids.append(mark.id)
            }
        }
        self.width = width
        self.height = height
        guard tile else {
            self.paints = paints
            boardClip = nil
            hidden = []
            return
        }
        // The board's bounds in the context's pixels, from its top-left corner.
        let bounds = layout.bounds
        let board = CGRect(
            x: (bounds.minX - origin.x) * scale, y: (bounds.minY - origin.y) * scale,
            width: bounds.size.width * scale, height: bounds.size.height * scale
        ).intersection(CGRect(x: 0, y: 0, width: width, height: height))
        guard !board.isEmpty else {
            // No part of the board lies in the context, so nothing is drawn.
            self.paints = []
            boardClip = .zero
            hidden = []
            return
        }
        let clip = CGRect(x: board.minX, y: Double(height) - board.maxY, width: board.width, height: board.height)
        // Core Graphics covers the pixels that a clip's edge crosses by what it drew under that clip before,
        // so there a mark drawn alone tells nothing of the mark among the others, and leaving one out can
        // change the pixels of another. Marks are left out only where every clip's edges lie on pixel
        // boundaries.
        let hardEdged = board.hasWholeEdges && paints.allSatisfy {
            $0.pieces == nil && ($0.clip?.hasWholeEdges ?? true)
        }
        let shows = hardEdged
            ? Self.showing(paints, keys: keys, clippedTo: clip, width: width, height: height, work: &work)
            : [Bool](repeating: true, count: paints.count)
        self.paints = paints.indices.filter { shows[$0] }.map { paints[$0] }
        boardClip = clip
        // The top one first.
        hidden = paints.indices.reversed().filter { !shows[$0] }.map { ids[$0] }
        work.hidden += hidden.count
    }

    /// The most marks a tile's painter draws alone to learn what they hide: each takes two drawings and
    /// two sets of the tile's pixels.
    static let maxCertificates = 32

    /// Which of `paints`, a tile's in layer order, show: true for each but those hidden under later ones.
    /// A paint is hidden when every pixel it can change is one that a later paint, itself not hidden, sets
    /// whatever was there. Only paints that share one of `keys`, theirs in the same order, with another
    /// are drawn alone to learn those pixels, once for each key and for at most `maxCertificates` keys;
    /// every other paint hides nothing, and shows unless the later paints set every pixel of the tile
    /// between them. The edges of `boardClip` and of every paint's clip must lie on pixel boundaries,
    /// so that a paint drawn alone covers what it covers among the others.
    private static func showing(
        _ paints: [Paint], keys: [DrawingKey], clippedTo boardClip: CGRect, width: Int, height: Int, work: inout MarkWork
    ) -> [Bool] {
        var shows = [Bool](repeating: true, count: paints.count)
        var numbers: [DrawingKey: Int] = [:]
        /// For each paint, the number of its key, and for each number, how many paints have that key.
        var numberOf: [Int] = []
        var copies: [Int] = []
        for key in keys {
            if let number = numbers[key] {
                numberOf.append(number)
                copies[number] += 1
            } else {
                numbers[key] = copies.count
                numberOf.append(copies.count)
                copies.append(1)
            }
        }
        guard copies.contains(where: { $0 > 1 }) else { return shows }

        /// What is known of the paints of one key.
        enum Standing {
            case untried
            /// Never drawn alone, as the painter had drawn its fill of marks alone.
            case uncertified
            /// Its pixels were not all covered when the cover had grown `grown` times, before its own were added.
            case showing(MarkCertificate, grown: Int)
            /// Covered, as every paint of the key further down then is: the cover only grows.
            case hidden
        }
        var standings = [Standing](repeating: .untried, count: copies.count)
        var certificates = 0
        var scratch: CertificateScratch?
        /// The pixels set, whatever they held, by the paints that show among those gone through.
        var cover = PixelMask(pixels: width * height)
        var grown = 0
        for index in paints.indices.reversed() {
            // Under a cover of the whole tile no paint can change a pixel, drawn alone or not.
            guard !cover.isFull else {
                shows[index] = false
                continue
            }
            let number = numberOf[index]
            guard copies[number] > 1 else { continue }
            let certificate: MarkCertificate
            switch standings[number] {
            case .hidden:
                shows[index] = false
                continue
            case .uncertified:
                continue
            case .showing(let known, let last):
                // The cover is as it was when the key last showed, so the paint shows too.
                guard last != grown else { continue }
                certificate = known
            case .untried:
                guard certificates < maxCertificates else {
                    standings[number] = .uncertified
                    continue
                }
                let paint = paints[index]
                // Only an opaque colour sets a pixel whatever it held.
                precondition(paint.isOpaque, "a mark with a colour that is not opaque drawn to learn what it hides")
                if scratch == nil { scratch = CertificateScratch(width: width, height: height) }
                certificate = scratch!.certificate { Self.draw([paint], clippedTo: boardClip, into: $0) }
                certificates += 1
                work.rasters += 2
            }
            if cover.holds(certificate.support) {
                standings[number] = .hidden
                shows[index] = false
            } else {
                standings[number] = .showing(certificate, grown: grown)
                if cover.formUnion(certificate.overwrite) { grown += 1 }
            }
        }
        return shows
    }

    /// Draws `paints`, the bottom one first, into `context`, which has no transform of its own, clipped to
    /// `boardClip` when one is given, and leaves the context's state as it was.
    private static func draw(
        _ paints: [Paint], clippedTo boardClip: CGRect?, into context: CGContext, stretch: CGSize = CGSize(width: 1, height: 1)
    ) -> Void {
        context.saveGState()
        defer { context.restoreGState() }
        // A clip to a rectangle keeps the context's transform and leaves no path.
        if let boardClip { context.clip(to: boardClip) }
        // From here on y grows down from the context's top edge, as it does on the board.
        context.translateBy(x: 0, y: Double(context.height))
        context.scaleBy(x: stretch.width, y: -stretch.height)
        for paint in paints {
            paint.draw(into: context)
        }
    }

    /// Draws the marks over what `context`, a bitmap context of the size the painter was made for, already
    /// holds, leaving its state as it was. The context must have no transform of its own, so that its
    /// top-left corner is the scene point the painter was made with, and no path under way, which the
    /// first mark would take in and which would then be gone.
    ///
    /// A tile's painter also needs a context like the bitmaps it drew single marks into to learn which
    /// marks are hidden: 8-bit sRGB with premultiplied alpha last, with no clip of its own, and drawing
    /// at full alpha in the normal blend mode with no shadow. It checks the format and the clip; the rest
    /// Core Graphics does not let it read. The clip check compares the bounding box of the context's clip
    /// with the bitmap, so a clip of another shape with the same bounds passes it.
    public func draw(into context: CGContext) {
        precondition(
            context.width == width && context.height == height,
            "marks made for a \(width) x \(height) px context drawn into one \(context.width) x \(context.height) px")
        precondition(context.ctm == .identity, "marks drawn into a context with a transform of its own: \(context.ctm)")
        precondition(context.isPathEmpty, "marks drawn into a context with a path under way")
        if boardClip != nil {
            // What a tile's painter leaves out rests on drawings of single marks into bitmaps like this.
            precondition(
                context.bitsPerComponent == 8 && context.bitsPerPixel == 32 && context.alphaInfo == .premultipliedLast
                    && context.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Big
                    && context.colorSpace?.name == CGColorSpace.sRGB,
                "a tile's marks drawn into a context that is not 8-bit sRGB with premultiplied alpha last")
            let whole = CGRect(x: 0, y: 0, width: width, height: height)
            precondition(
                context.boundingBoxOfClipPath == whole,
                "a tile's marks drawn into a context with a clip of its own: \(context.boundingBoxOfClipPath)")
        }
        Self.draw(paints, clippedTo: boardClip, into: context, stretch: outputScale)
    }
}

private extension CGRect {
    /// Whether each of the rectangle's four edges lies on a whole number, so that it covers every pixel in
    /// full or not at all. True for an empty rectangle, which covers none.
    var hasWholeEdges: Bool {
        isEmpty || (minX == minX.rounded() && maxX == maxX.rounded() && minY == minY.rounded() && maxY == maxY.rounded())
    }
}

/// All that decides how a mark is drawn by one painter, which places every mark alike: its shape, the
/// panel it is on, and a note's text byte for byte, since strings that compare equal can spell a letter
/// with other code points. Two marks of one key draw the same.
private struct DrawingKey: Hashable {
    let shape: MarkShape
    let panel: PanelID?
    /// Empty for a shape that is not a note.
    let text: [UInt8]

    init(_ mark: Mark) {
        shape = mark.shape
        panel = mark.panel
        if case .note(let note) = mark.shape {
            text = Array(note.text.rawValue.utf8)
        } else {
            text = []
        }
    }
}

/// Where a painter's notes get their lines.
enum NoteLineSource {
    /// Each note is set afresh.
    case fresh
    /// From a lane's layouts, for a tile of `generation` while the generations `live` are painted.
    case lane(NoteLayouts, generation: Int, live: Set<Int>)
}

/// What making a painter built, which its tests count.
struct MarkWork: Equatable {
    /// Notes set in lines.
    var layouts = 0
    /// Strokes and arrows whose path was made.
    var paths = 0
    /// Marks whose paint was made.
    var paints = 0
    /// Marks whose ink box reaches the context. The painter draws them, but for those a tile's painter
    /// leaves out as hidden, and for all of them when the board misses its tile.
    var kept = 0
    /// Marks a tile's painter leaves out as hidden.
    var hidden = 0
    /// Times a tile's painter drew one mark alone to learn which pixels it changes and which it sets.
    var rasters = 0
}

/// Where one mark's points land in a context, with y growing down from its top edge, and how long its
/// lengths are there.
struct MarkSpaceInContext {
    /// The mark, for errors.
    let mark: MarkID
    /// The scene point that is the space's (0, 0) less the scene point at the context's top-left corner.
    let offset: ScenePoint
    let scale: Double
    /// The panel image a mark on it is clipped to, in context pixels; nil for the board.
    let clip: CGRect?

    /// Disjoint exposed pieces in context pixels. A single whole image uses the rectangular clip.
    let pieces: [CGRect]?
    /// Image-relative coordinates avoid losing fractions at distant sheet origins.
    let mapping: TransformedPlace?
    let ratioX: Double
    let ratioY: Double

    init(mark: MarkID, placement: BoardLayout.Placement?, region: ExposedRegion?, origin: ScenePoint,
         scale: Double, background: SceneRect? = nil) {
        self.mark = mark
        let sceneOrigin = placement?.imageFrame.origin ?? ScenePoint(x: 0, y: 0)
        offset = ScenePoint(x: sceneOrigin.x - origin.x, y: sceneOrigin.y - origin.y)
        self.scale = scale
        func rect(_ frame: SceneRect) -> CGRect {
            CGRect(x: scale * (frame.minX - origin.x), y: scale * (frame.minY - origin.y),
                   width: scale * frame.size.width, height: scale * frame.size.height)
        }
        clip = (placement?.imageFrame ?? background).map(rect)
        pieces = region.flatMap { $0.isWhole ? nil : $0.rectangles.map(rect) }
        if let placement, !placement.panel.transform.isIdentity {
            mapping = try! TransformedPlace(placement.mapping.transform, at: ScenePoint(x: 0, y: 0))
            ratioX = placement.scaleX
            ratioY = placement.scaleY
        } else {
            mapping = nil
            ratioX = 1
            ratioY = 1
        }
    }

    func point(_ point: MarkPoint) -> CGPoint {
        if let mapping {
            guard let p = mapping.scenePoint(for: point) else { return CGPoint(x: CGFloat.nan, y: CGFloat.nan) }
            return CGPoint(x: scale * (offset.x + p.x), y: scale * (offset.y + p.y))
        }
        return CGPoint(x: scale * (offset.x + point.x), y: scale * (offset.y + point.y))
    }

    /// The larger ratio bounds a stroke in either direction.
    func length(_ length: MarkLength) -> Double {
        scale * length.value * max(ratioX, ratioY)
    }

    /// Native outlines include the dash pattern, joins, caps and arrowheads before mapping.
    func mapped(_ ink: Ink) -> Ink {
        guard let mapping else { return ink }
        let color: CGColor
        switch ink {
        case .note: return ink
        case .fill(_, let value), .stroke(_, _, _, let value): color = value
        }
        func axis(_ edge: PictureTransform.Edge, _ ratio: Double) -> CGPoint {
            switch mapping.transform.nativeEdge(for: edge) {
            case .left: CGPoint(x: ratio * scale, y: 0)
            case .right: CGPoint(x: -ratio * scale, y: 0)
            case .top: CGPoint(x: 0, y: ratio * scale)
            case .bottom: CGPoint(x: 0, y: -ratio * scale)
            }
        }
        let x = axis(.left, ratioX), y = axis(.top, ratioY)
        let zero = point(MarkPoint(x: 0, y: 0)!)
        var matrix = CGAffineTransform(a: x.x, b: y.x, c: x.y, d: y.y, tx: zero.x, ty: zero.y)
        return .fill(ink.outline.copy(using: &matrix)!, color: color)
    }

    /// Fails with markTooLarge for the first of `shape`'s points, and then of its lengths, past
    /// `MarkPainter.maxReach` in the context, in the order board.json gives them.
    func check(_ shape: MarkShape) throws(TackError) {
        switch shape {
        case .circle(let box, let stroke), .rect(let box, let stroke):
            try check(box.from, "from")
            try check(box.to, "to")
            try check(stroke.width, "width")
        case .line(let segment, let stroke), .dashed(let segment, let stroke), .arrow(let segment, let stroke):
            try check(segment.from, "from")
            try check(segment.to, "to")
            try check(stroke.width, "width")
        case .pen(let path, let stroke):
            for point in path.points {
                try check(point, "point")
            }
            try check(stroke.width, "width")
        case .note(let note):
            try check(note.at, "at")
            // The text is set in scene pixels and scaled as it is drawn, so only its size in the context is checked.
            try check(note.size, "size")
            try check(note.width, "width")
        }
    }

    /// The error `check` fails with for `shape`, nil when it passes.
    func refusal(of shape: MarkShape) -> TackError? {
        do throws(TackError) {
            try check(shape)
            return nil
        } catch {
            return error
        }
    }

    /// Whether the panel image the mark is clipped to surely covers no pixel of a `width` x `height` px
    /// context, so that nothing of the mark can show there. Never for a mark on the board.
    func clipMisses(width: Int, height: Int) -> Bool {
        // Only at a positive scale do the clip's origin and size give its edges as an ink box takes them.
        guard let clip, scale > 0 else { return false }
        if let pieces {
            let bounds = CGRect(x: 0, y: 0, width: width, height: height)
            return !pieces.contains { $0.intersects(bounds) }
        }
        return !InkBox(corner: clip.origin, width: clip.size.width, height: clip.size.height).reaches(width: width, height: height)
    }

    /// The ink must reach the same exposed part of the picture as the tile.
    func shows(_ box: InkBox, width: Int, height: Int) -> Bool {
        guard box.isFinite, let clip else { return true }
        func overlaps(_ rect: CGRect) -> Bool {
            max(0, Double(rect.minX), box.minX) < min(Double(width), Double(rect.maxX), box.maxX)
                && max(0, Double(rect.minY), box.minY) < min(Double(height), Double(rect.maxY), box.maxY)
        }
        return pieces?.contains(where: overlaps) ?? overlaps(clip)
    }

    /// Fails with markTooLarge, naming `field`, the point's key in board.json, when `point` lies past
    /// `MarkPainter.maxReach` on either axis in the context.
    private func check(_ point: MarkPoint, _ field: String) throws(TackError) {
        let mapped = self.point(point)
        // A coordinate that is not finite fails too.
        guard abs(mapped.x) <= MarkPainter.maxReach, abs(mapped.y) <= MarkPainter.maxReach else {
            throw .markTooLarge(id: mark, field: field, value: "[\(concise(point.x)),\(concise(point.y))]")
        }
    }

    /// Fails with markTooLarge, naming `field`, the length's key in board.json, when `length` is past
    /// `MarkPainter.maxReach` in the context.
    private func check(_ length: MarkLength, _ field: String) throws(TackError) {
        guard self.length(length) <= MarkPainter.maxReach else {
            throw .markTooLarge(id: mark, field: field, value: concise(length.value))
        }
    }
}

/// The edges of the box a mark's ink lies in, in context pixels.
struct InkBox {
    let minX: Double
    let minY: Double
    let maxX: Double
    let maxY: Double
    /// Whether every value the box comes from is finite.
    let isFinite: Bool

    /// The box around `points`, grown by `margin` on every side.
    init(around points: [CGPoint], margin: Double) {
        isFinite = margin.isFinite && points.allSatisfy { $0.x.isFinite && $0.y.isFinite }
        let xs = points.map(\.x)
        let ys = points.map(\.y)
        // A mark has at least one point.
        minX = xs.min()! - margin
        minY = ys.min()! - margin
        maxX = xs.max()! + margin
        maxY = ys.max()! + margin
    }

    /// The box from `corner`, its top-left corner, `width` wide and `height` tall.
    init(corner: CGPoint, width: Double, height: Double) {
        isFinite = corner.x.isFinite && corner.y.isFinite && width.isFinite && height.isFinite
        minX = corner.x
        minY = corner.y
        maxX = corner.x + width
        maxY = corner.y + height
    }

    /// Whether ink in the box can cover a pixel of a `width` x `height` px context. A box from a value that
    /// is not finite counts as reaching it, so the mark goes on to the check, which refuses it, and Core
    /// Graphics never draws it.
    func reaches(width: Int, height: Int) -> Bool {
        // From finite values the sums above are numbers, infinite at worst, and these comparisons hold.
        !isFinite || (maxX > 0 && minX < Double(width) && maxY > 0 && minY < Double(height))
    }
}

/// One mark as it is drawn: its ink, in context pixels, the rectangle it is clipped to, and the box its
/// ink lies in.
struct Paint {
    let clip: CGRect?
    let pieces: [CGRect]?
    let ink: Ink
    /// A stroke's points grown by its full width, which holds a round end, a join or an arrow's head; a
    /// note's box.
    let inkBox: InkBox

    /// The mark's paint for a `width` x `height` px context, from its points and lengths there as they
    /// are; nil when its ink box misses the context. Fails as `MarkSpaceInContext.check` does for a mark
    /// whose ink box reaches the context. A mark that misses costs no path, and a note no layout unless
    /// only its height can tell.
    init?(
        _ shape: MarkShape, in space: MarkSpaceInContext, width: Int, height: Int, lines source: NoteLineSource,
        work: inout MarkWork
    ) throws(TackError) {
        clip = space.clip
        pieces = space.pieces
        let geometry = space.mapping == nil ? space : MarkSpaceInContext(
            mark: space.mark, placement: nil, region: nil, origin: ScenePoint(x: 0, y: 0), scale: 1)
        let drawing: Ink
        /// The ink box of a stroke through `points`, nil when it misses the context; fails as the check does
        /// when it reaches.
        func reaching(_ points: [MarkPoint], _ stroke: Stroke) throws(TackError) -> InkBox? {
            let box = InkBox(around: points.map(space.point), margin: space.length(stroke.width))
            guard box.reaches(width: width, height: height) else { return nil }
            if space.mapping != nil || space.pieces != nil {
                guard space.shows(box, width: width, height: height) else { return nil }
            }
            try space.check(shape)
            return box
        }
        switch shape {
        case .circle(let box, let stroke):
            guard let reached = try reaching([box.from, box.to], stroke) else { return nil }
            inkBox = reached
            let rect = boxRect(box, in: geometry)
            let ellipse = CGMutablePath()
            let toBox = CGAffineTransform(translationX: rect.midX, y: rect.midY).scaledBy(x: rect.width / 2, y: rect.height / 2)
            // An open path all the way round: Core Graphics strokes a closed ellipse wrongly once the stroke is
            // wider than about twice its larger radius, leaving holes inside it, and an open one rightly. It
            // sets each arc of up to a quarter turn as one cubic curve, up to 2.7e-4 of the radius off the
            // ellipse; sixteen arcs keep an ellipse of radius MarkPainter.maxReach within a pixel of it.
            for piece in 0..<16 {
                ellipse.addArc(
                    center: .zero, radius: 1, startAngle: Double(piece) * .pi / 8, endAngle: Double(piece + 1) * .pi / 8,
                    clockwise: false, transform: toBox)
            }
            drawing = .stroke(ellipse, width: geometry.length(stroke.width), dash: [], color: cgColor(stroke.color))
            work.paths += 1
        case .rect(let box, let stroke):
            guard let reached = try reaching([box.from, box.to], stroke) else { return nil }
            inkBox = reached
            drawing = .stroke(
                CGPath(rect: boxRect(box, in: geometry), transform: nil), width: geometry.length(stroke.width), dash: [],
                color: cgColor(stroke.color))
            work.paths += 1
        case .line(let segment, let stroke):
            guard let reached = try reaching([segment.from, segment.to], stroke) else { return nil }
            inkBox = reached
            drawing = .stroke(segmentPath(segment, in: geometry), width: geometry.length(stroke.width), dash: [], color: cgColor(stroke.color))
            work.paths += 1
        case .dashed(let segment, let stroke):
            guard let reached = try reaching([segment.from, segment.to], stroke) else { return nil }
            inkBox = reached
            let path = segmentPath(segment, in: geometry)
            let width = geometry.length(stroke.width)
            // Ends that differ on the board can land on one point in the context, where Core Graphics paints no
            // dash at all; undashed, the mark is a dot, as a line's is.
            let dash = path.boundingBoxOfPath.size == .zero ? [] : [CGFloat(4 * width), CGFloat(2 * width)]
            drawing = .stroke(path, width: width, dash: dash, color: cgColor(stroke.color))
            work.paths += 1
        case .pen(let path, let stroke):
            guard let reached = try reaching(path.points, stroke) else { return nil }
            inkBox = reached
            let pen = CGMutablePath()
            pen.addLines(between: path.points.map(geometry.point))
            drawing = .stroke(pen, width: geometry.length(stroke.width), dash: [], color: cgColor(stroke.color))
            work.paths += 1
        case .arrow(let segment, let stroke):
            guard let reached = try reaching([segment.from, segment.to], stroke) else { return nil }
            inkBox = reached
            drawing = .fill(arrowPath(segment, width: geometry.length(stroke.width), in: geometry), color: cgColor(stroke.color))
            work.paths += 1
        case .note(let note):
            guard !NoteLayout.surelyMisses(note, in: space, width: width, height: height) else { return nil }
            // A note too large is refused only if its box reaches the context, which takes its layout to tell.
            let refusal = space.refusal(of: shape)
            // One small enough to draw, on a panel whose image shows nothing here, draws nothing however it wraps.
            if refusal == nil, space.clipMisses(width: width, height: height) { return nil }
            let lines: NoteLines
            switch source {
            case .fresh:
                lines = NoteLines(note)
                work.layouts += 1
            case .lane(let layouts, let generation, let live):
                lines = layouts.lines(of: note, usedBy: generation, live: live, work: &work)
            }
            let layout = NoteLayout(note, lines: lines, in: space)
            inkBox = InkBox(corner: layout.box.origin, width: layout.box.width, height: layout.box.height)
            guard inkBox.reaches(width: width, height: height) else { return nil }
            if let refusal { throw refusal }
            if space.mapping != nil || space.pieces != nil {
                guard space.shows(inkBox, width: width, height: height) else { return nil }
            }
            drawing = .note(layout)
        }
        ink = space.mapped(drawing)
        work.paints += 1
    }

    /// Whether every colour the mark fills, strokes or sets its text with is opaque.
    var isOpaque: Bool {
        switch ink {
        case .fill(_, let color), .stroke(_, _, _, let color): color.alpha == 1
        case .note(let note): note.fill.alpha == 1 && note.color.alpha == 1
        }
    }

    func draw(into context: CGContext) {
        context.saveGState()
        defer { context.restoreGState() }
        if let pieces { context.clip(to: pieces) }
        else if let clip { context.clip(to: clip) }
        switch ink {
        case .fill(let path, let color):
            context.addPath(path)
            context.setFillColor(color)
            context.fillPath()
        case .note(let note):
            note.draw(into: context)
        case .stroke(let path, let width, let dash, let color):
            context.addPath(path)
            context.setLineWidth(width)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            // A dash starts at the path's start; each painted dash gets round caps.
            context.setLineDash(phase: 0, lengths: dash)
            context.setStrokeColor(color)
            context.strokePath()
        }
    }
}

enum Ink {
    /// `path` stroked `width` px wide, centred on it, with round caps and joins; dashed with the lengths
    /// of `dash`, painted and left alternately, unless it is empty.
    case stroke(CGPath, width: Double, dash: [CGFloat], color: CGColor)
    /// `path` filled by the nonzero winding rule.
    case fill(CGPath, color: CGColor)
    case note(NoteLayout)
}

/// A note as it is drawn: its box in context pixels, and its text set in lines in scene pixels, so that it
/// wraps at the same words at every scale.
struct NoteLayout {
    let box: CGRect
    let fill: CGColor
    /// The colour of the text.
    let color: CGColor
    /// Context pixels per native unit along the upright text axes.
    let scale: Double
    let scaleY: Double
    let lines: NoteLines

    /// The centre follows the picture. The lines stay upright.
    init(_ note: Note, lines: NoteLines, in space: MarkSpaceInContext) {
        self.lines = lines
        if let mapping = space.mapping {
            let size = TransformedPlace.NoteSize(width: note.width.value, height: lines.height)
            if let frame = mapping.noteFrame(for: size, at: note.at) {
                box = CGRect(x: (frame.minX + space.offset.x) * space.scale, y: (frame.minY + space.offset.y) * space.scale,
                             width: frame.size.width * space.scale, height: frame.size.height * space.scale)
            } else {
                box = .null
            }
        } else {
            let corner = space.point(note.at)
            box = CGRect(x: corner.x, y: corner.y, width: space.length(note.width), height: space.scale * lines.height)
        }
        fill = cgColor(note.fill)
        color = cgColor(note.color)
        scale = space.scale * space.ratioX
        scaleY = space.scale * space.ratioY
    }

    /// Whether `note`'s box misses a `width` x `height` px context whatever its height, told without setting
    /// its text: it lies left of the context, right of it or below it, and every value of the box is
    /// finite, its height too. False when that cannot be told here.
    static func surelyMisses(_ note: Note, in space: MarkSpaceInContext, width: Int, height: Int) -> Bool {
        guard space.mapping == nil, space.scale > 0, space.scale.isFinite else { return false }
        // A paragraph sets in at most one line for each UTF-16 unit of it, an empty one in one line, and
        // each LF that parts two is a unit itself: the lines are at most the text's units and one.
        let (mostLines, overflows) = note.text.rawValue.utf16.count.addingReportingOverflow(1)
        guard !overflows else { return false }
        let tallest = space.scale * NoteLines.boxHeight(
            lineCount: mostLines, padding: NoteLines.padding(of: note), advance: NoteLines.advance(of: note))
        let corner = space.point(note.at)
        let boxWidth = space.length(note.width)
        // The height grows with the lines at a positive scale, so a finite bound means a finite height.
        guard corner.x.isFinite, corner.y.isFinite, boxWidth.isFinite, tallest.isFinite else { return false }
        return corner.x + boxWidth <= 0 || corner.x >= Double(width) || corner.y >= Double(height)
    }

    /// Fills the box and draws the text in it, clipped to the box.
    func draw(into context: CGContext) {
        context.setFillColor(fill)
        context.fill(box)
        context.clip(to: box)
        context.translateBy(x: box.minX, y: box.minY)
        context.scaleBy(x: scale, y: scaleY)
        // y grows down here, so the glyphs are flipped back upright.
        context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        context.setShouldSmoothFonts(false)
        for (index, line) in lines.lines.enumerated() {
            context.textPosition = CGPoint(x: lines.padding, y: lines.padding + Double(index) * lines.advance + lines.baseline)
            CTLineDraw(line, context)
        }
    }
}

/// The rectangle whose opposite corners are `box`'s.
private func boxRect(_ box: MarkBox, in space: MarkSpaceInContext) -> CGRect {
    let from = space.point(box.from)
    let to = space.point(box.to)
    return CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(to.x - from.x), height: abs(to.y - from.y))
}

/// An arrow from `segment`'s `from` to its tip at `to`, its shaft `width` px wide, as one outline to fill.
/// The head is h = min(4 x width, length / 2) long and h / 2 across its base. The shaft runs from a round
/// end at `from` to the head's base and stops there, so it never shows past a short head's tip.
private func arrowPath(_ segment: MarkSegment, width: Double, in space: MarkSpaceInContext) -> CGPath {
    let from = space.point(segment.from)
    let tip = space.point(segment.to)
    let length = hypot(tip.x - from.x, tip.y - from.y)
    // Ends that differ on the board can land on one point in the context, where the arrow has no direction:
    // it is then its round end alone, as a line's is.
    guard length > 0 else {
        return CGPath(ellipseIn: CGRect(x: from.x - width / 2, y: from.y - width / 2, width: width, height: width), transform: nil)
    }
    // Along the arrow, and across it.
    let along = CGPoint(x: (tip.x - from.x) / length, y: (tip.y - from.y) / length)
    let across = CGPoint(x: -along.y, y: along.x)
    let head = min(4 * width, length / 2)
    let base = CGPoint(x: tip.x - head * along.x, y: tip.y - head * along.y)
    func offset(_ point: CGPoint, _ direction: CGPoint, by distance: Double) -> CGPoint {
        CGPoint(x: point.x + distance * direction.x, y: point.y + distance * direction.y)
    }
    let path = CGMutablePath()
    // The shaft and the head wind the same way round, so where they overlap the fill takes both.
    path.move(to: offset(base, across, by: width / 2))
    path.addLine(to: offset(from, across, by: width / 2))
    let angle = atan2(along.y, along.x)
    path.addArc(center: from, radius: width / 2, startAngle: angle + .pi / 2, endAngle: angle + 3 * .pi / 2, clockwise: false)
    path.addLine(to: offset(base, across, by: -width / 2))
    path.closeSubpath()
    path.move(to: tip)
    path.addLine(to: offset(base, across, by: head / 4))
    path.addLine(to: offset(base, across, by: -head / 4))
    path.closeSubpath()
    return path
}

/// The straight path from `segment`'s `from` to its `to`.
private func segmentPath(_ segment: MarkSegment, in space: MarkSpaceInContext) -> CGPath {
    let path = CGMutablePath()
    path.move(to: space.point(segment.from))
    path.addLine(to: space.point(segment.to))
    return path
}

/// `color` as an opaque sRGB colour.
func cgColor(_ color: MarkColor) -> CGColor {
    // A MarkColor is "#" and six hex digits.
    let value = Int(color.rawValue.dropFirst(), radix: 16)!
    return CGColor(
        srgbRed: Double((value >> 16) & 0xff) / 255, green: Double((value >> 8) & 0xff) / 255, blue: Double(value & 0xff) / 255,
        alpha: 1)
}
