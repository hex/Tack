import CoreGraphics

/// The mark under a press, or the topmost ink within three view points if none is under it.
public enum MarkHit {
    /// Marks are in painting order. Scale is device pixels per sheet pixel. A mark too large to be painted
    /// takes no press.
    public static func at(
        _ point: ScenePoint, marks: [Mark], layout: BoardLayout, scale: Double, backingScale: Double
    ) -> MarkID? {
        var work = MarkWork()
        return at(point, marks: marks, layout: layout, scale: scale, backingScale: backingScale, work: &work)
    }

    static func at(
        _ point: ScenePoint, marks: [Mark], layout: BoardLayout, scale: Double, backingScale: Double, work: inout MarkWork
    ) -> MarkID? {
        let zoom = scale / backingScale
        guard zoom > 0, zoom.isFinite, !marks.isEmpty, layout.bounds.covers(point) else { return nil }
        // A blank band covers lower ink just as an image does.
        let placed = layout.placements.contains { $0.panel.position != nil }
        let exposure = placed ? layout.exposure : [:]
        let picture = layout.placements.first {
            $0.imageFrame.covers(point) && (exposure[$0.panel.id]?.image.contains(point) ?? true)
        }
        // Centre the painter's bounds check on the press in view points. The spare point on each
        // side keeps ink exactly three points away inside the check. No bitmap is needed.
        let origin = ScenePoint(x: point.x - 4 / zoom, y: point.y - 4 / zoom)
        let press = CGPoint(x: 4, y: 4)
        var near: MarkID?
        for mark in marks.reversed() {
            if let panel = mark.panel, panel != picture?.panel.id { continue }
            let space = MarkSpaceInContext(
                mark: mark.id, placement: mark.panel == nil ? nil : picture,
                region: mark.panel.flatMap { exposure[$0]?.image }, origin: origin, scale: zoom, background: layout.bounds)
            if space.mapping == nil, case .note(let note) = mark.shape {
                let corner = space.point(note.at)
                guard corner.x <= 7, corner.x + space.length(note.width) >= 1, corner.y <= 7 else { continue }
                // Bound the height without setting any text, including a possible final empty line.
                if corner.y < 1 {
                    let tallest = NoteLines.boxHeight(
                        lineCount: note.text.rawValue.utf16.count + 1,
                        padding: NoteLines.padding(of: note), advance: NoteLines.advance(of: note))
                    if corner.y + zoom * tallest < 1 { continue }
                }
            }
            guard let paint = try? Paint(mark.shape, in: space, width: 8, height: 8, lines: .fresh, work: &work) else {
                continue
            }
            let path = paint.ink.outline
            if path.contains(press) { return mark.id }
            if near == nil, let clip = paint.clip, path.isNear(press, inside: clip, pieces: paint.pieces) { near = mark.id }
        }
        return near
    }
}

private extension SceneRect {
    func covers(_ point: ScenePoint) -> Bool {
        point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
    }
}

extension Ink {
    var outline: CGPath {
        switch self {
        case .fill(let path, _): return path
        case .stroke(let path, let width, let dash, _):
            let centre = dash.isEmpty ? path : path.copy(dashingWithPhase: 0, lengths: dash)
            return centre.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
        case .note(let note): return CGPath(rect: note.box, transform: nil)
        }
    }
}

private extension CGPath {
    /// Clip before widening so ink just beyond the picture cannot take a press inside it.
    func isNear(_ point: CGPoint, inside clip: CGRect, pieces: [CGRect]?) -> Bool {
        let ink: CGPath
        if let pieces {
            let visible = CGMutablePath()
            visible.addRects(pieces)
            ink = intersection(visible)
        } else {
            ink = clip.contains(boundingBoxOfPath) ? self : intersection(CGPath(rect: clip, transform: nil))
        }
        guard !ink.isEmpty else { return false }
        // Core Graphics may exclude the boundary of a filled path. Include the three-point limit.
        let rim = ink.copy(strokingWithWidth: 6.000001, lineCap: .round, lineJoin: .round, miterLimit: 10)
        return rim.contains(point)
    }
}
