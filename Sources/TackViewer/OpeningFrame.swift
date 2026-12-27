import Foundation

/// How far a window steps right and down: far enough for the window buttons of the one below, and the top of its title
/// row, to stay in view.
private let step = 32.0

/// Where a window that would open at `wanted` opens beside the windows at `open`: there, unless one of them has its
/// top left corner there or a number of steps right and down of there. Then it opens a step right of and below the
/// last of those. `areas` are the visible areas of the screens: a step past the right or the bottom edge of the one
/// that shows the most of the window goes on from the opposite edge. When that leads nowhere, it opens at the first
/// place on that area with no window's corner. It opens at `wanted` when there is none, as for a window as large as
/// the area, and when no screen shows any of it. A window that fills the area shows around any over it, so nothing
/// steps off its corner. Y grows up, as on the screen.
public func openingFrame(_ wanted: CGRect, besides open: [CGRect], on areas: [CGRect]) -> CGRect {
    func shown(_ area: CGRect) -> Double {
        let part = area.intersection(wanted)
        return part.width * part.height
    }
    guard let area = areas.max(by: { shown($0) < shown($1) }), shown(area) > 0 else { return wanted }
    let open = open.filter { !$0.insetBy(dx: -1, dy: -1).contains(area) }

    var frame = wanted
    var tried: [CGPoint] = []
    while !tried.contains(frame.origin) {
        // AppKit may round a window's frame to the screen's pixels, so corners less than a point apart are the same.
        let stepped = open.contains {
            let (right, down) = ($0.minX - frame.minX, frame.maxY - $0.maxY)
            return right > -1 && abs(right - down) < 1 && abs(right - (right / step).rounded() * step) < 1
        }
        guard stepped else { return frame }
        tried.append(frame.origin)
        frame.origin.x += step
        if frame.maxX > area.maxX { frame.origin.x = area.minX }
        frame.origin.y -= step
        if frame.minY < area.minY { frame.origin.y = area.maxY - frame.height }
    }

    var places = [wanted]
    for y in stride(from: area.maxY - wanted.height, through: area.minY, by: -step) {
        for x in stride(from: area.minX, through: area.maxX - wanted.width, by: step) {
            places.append(CGRect(x: x, y: y, width: wanted.width, height: wanted.height))
        }
    }
    return places.first { place in
        !open.contains { abs($0.minX - place.minX) < 1 && abs($0.maxY - place.maxY) < 1 }
    } ?? wanted
}
