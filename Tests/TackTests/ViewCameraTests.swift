import TackCore
import TackViewer
import Testing

/// Expected values are worked out by hand (powers with `bc -l`). The view is 1200 x 800 points at 2
/// device pixels per point, so its centre is device point (1200, 800). The board is one round of three
/// 922 x 2054 panels: label band round(922 / 12) = 77, cells 922 x 2131 at x = 0, 1002 and 2004,
/// bounds 2926 x 2131 with the middle at (1463, 1065.5). Zoom to Fit leaves 20 points on each side:
/// min((2400 - 80) / 2926, (1600 - 80) / 2131) = 1520 / 2131 device pixels per image pixel. A glide
/// lasts 0.12 s and eases out: at a fraction x of its time it has covered 1 - (1 - x)^3 of its way on
/// the scale's logarithm.
private let viewport = Viewport(size: ViewSize(width: 1200, height: 800), backingScale: 2)
private let layout = BoardLayout(rounds: [
    Round(id: .generate(), columns: ColumnCount(3)!, panels: (0..<3).map { _ in tallPanel() })!])
private let cells = CellGrid(layout: layout)
private let fitScale = 1520.0 / 2131.0

private func tallPanel() -> Panel {
    Panel(
        id: .generate(), label: "L",
        image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "b", count: 64))!, fileExtension: "png")!,
        size: PixelSize(width: 922, height: 2054)!)
}

/// Frames reach the screen 120 times a second; frame 0, the first of every glide here, at 100 s.
private func time(ofFrame frame: Int) -> MediaTime {
    MediaTime(seconds: 100 + Double(frame) / 120)
}

private extension ViewCamera {
    mutating func draw(frame: Int) -> Camera {
        self.frame(at: time(ofFrame: frame), in: viewport, bounds: layout.bounds, cells: cells)
    }
}

/// Where `camera` draws `point`, in device pixels.
private func devicePoint(of point: ScenePoint, by camera: Camera) -> (x: Double, y: Double) {
    (point.x * camera.scale + camera.offset.x, point.y * camera.scale + camera.offset.y)
}

@Test("Cmd-0, then an arrow key 25, 50 or 100 ms into its glide, rests at exactly 100% with nearest sampling, where Cmd-0, a wait and the arrow key rest")
func flipDuringActualSizeGlide() {
    // Cmd-0 keeps the board's middle (1463, 1065.5) at the centre: offset (1200 - 1463, 800 - 1065.5).
    // The middle cell is current; Right moves to the cell at x = 2004, 1002 further: offset x -263 - 1002.
    var waited = ViewCamera(.fitting(layout.bounds, in: viewport))
    waited.receive(.actualSize)
    _ = waited.draw(frame: 0)
    _ = waited.draw(frame: 120)
    waited.receive(.flip(.right))
    _ = waited.draw(frame: 121)
    let waitedRest = waited.draw(frame: 240)
    expectClose(waitedRest, scale: 1, offset: (-1265, -265.5))

    // 25, 50 and 100 ms are 3, 6 and 12 frames.
    for flipAfter in [3, 6, 12] {
        var camera = ViewCamera(.fitting(layout.bounds, in: viewport))
        camera.receive(.actualSize)
        for frame in 0...flipAfter {
            let centre = camera.draw(frame: frame).scenePoint(at: viewport.center, in: viewport)
            expectNear(centre.x, 1463, "scene x at the centre, frame \(frame)")
            expectNear(centre.y, 1065.5, "scene y at the centre, frame \(frame)")
        }
        camera.receive(.flip(.right))
        // The glide carries on to its last frame, 14 at 116.7 ms, and the centre shows the next panel's
        // same spot all the way.
        for frame in flipAfter + 1...14 {
            let centre = camera.draw(frame: frame).scenePoint(at: viewport.center, in: viewport)
            #expect(camera.isGliding(at: time(ofFrame: frame)))
            expectNear(centre.x, 1463 + 1002, "scene x at the centre after Right, frame \(frame)")
            expectNear(centre.y, 1065.5, "scene y at the centre after Right, frame \(frame)")
        }
        let rest = camera.draw(frame: 120)
        #expect(rest.scale == 1, "Right \(flipAfter) frames into the glide")
        #expect(Projection(camera: rest).sampling == .nearest, "Right \(flipAfter) frames into the glide")
        #expect(rest == waitedRest, "Right \(flipAfter) frames into the glide")
        expectClose(rest, scale: 1, offset: (-1265, -265.5))
    }
}

@Test("An arrow key during Zoom to Fit flips from the cell the glide is heading to, before or after the glide's first frame")
func flipDuringZoomToFitGlide() {
    // At 100% centred on the right panel, Right alone is at the board's edge. Zoom to Fit heads for the
    // middle (1463, 1065.5), in the middle cell, so Right there moves one cell, 1002 px: the board's
    // point (2465, 1065.5) rests at the centre, offset (1200 - 2465 x 1520 / 2131, 800 - 1065.5 x 1520 / 2131).
    let onTheRightPanel = Camera(scale: 1, offset: DevicePoint(x: 1200 - 2465, y: 800 - 1065.5))
    #expect(onTheRightPanel.flipped(.right, cells: cells, in: viewport) == nil)

    var sameFrame = ViewCamera(onTheRightPanel)
    sameFrame.receive(.zoomToFit)
    sameFrame.receive(.flip(.right))
    _ = sameFrame.draw(frame: 0)

    var nextFrame = ViewCamera(onTheRightPanel)
    nextFrame.receive(.zoomToFit)
    _ = nextFrame.draw(frame: 0)
    nextFrame.receive(.flip(.right))
    _ = nextFrame.draw(frame: 1)

    for var camera in [sameFrame, nextFrame] {
        let rest = camera.draw(frame: 120)
        #expect(rest.scale == fitScale)
        expectClose(rest, scale: fitScale, offset: (-558.235570154856874707, 40))
    }
}

@Test("Trackpad momentum during Cmd-0 moves the board with the fingers at every frame, and the glide still rests at exactly 100%")
func panDuringActualSizeGlide() {
    // The camera shows scene point ((1200 - 100) / 0.37, (800 - 40) / 0.37) at the centre, and Cmd-0 keeps
    // it there: at rest the offset is (1200 - 1100 / 0.37, 800 - 760 / 0.37) = (-1772.97297, -1254.05405).
    let anchor = ScenePoint(x: 1100 / 0.37, y: 760 / 0.37)
    var camera = ViewCamera(Camera(scale: 0.37, offset: DevicePoint(x: 100, y: 40)))
    camera.receive(.actualSize)
    _ = camera.draw(frame: 0)
    // One momentum event after each of the glide's first three frames, in points; 2 device pixels each.
    // The anchor follows them: (1200, 800) + 2 x (30, 0), + 2 x (-12, 20), + 2 x (5, -8).
    let pans = [ViewVector(dx: 30, dy: 0), ViewVector(dx: -12, dy: 20), ViewVector(dx: 5, dy: -8)]
    let anchorAfter = [(1260.0, 800.0), (1236.0, 840.0), (1246.0, 824.0)]
    for (index, pan) in pans.enumerated() {
        camera.receive(.pan(pan))
        let shown = camera.draw(frame: index + 1)
        #expect(camera.isGliding(at: time(ofFrame: index + 1)))
        let device = devicePoint(of: anchor, by: shown)
        expectNear(device.x, anchorAfter[index].0, "anchor's device x at frame \(index + 1)")
        expectNear(device.y, anchorAfter[index].1, "anchor's device y at frame \(index + 1)")
    }
    // The rest offset moved by the sum, 2 x (23, 12) = (46, 24).
    let rest = camera.draw(frame: 120)
    #expect(rest.scale == 1)
    expectClose(rest, scale: 1, offset: (-1726.972972972972973, -1230.054054054054054))
}

@Test("A pinch during a glide stops it where it is shown and zooms from there")
func pinchDuringActualSizeGlide() {
    // Cmd-0 from scale 0.37 with offset (100, 40), heading for scale 1 at offset (-1772.97297, -1254.05405).
    // Frame 6 is 50 ms in, 1 - (7 / 12)^3 = 1385 / 1728 of the way: scale 0.37^(343 / 1728) = 0.82089959,
    // offset (100, 40) plus (0.82089959 - 0.37) / 0.63 of the way to the target = (-1240.51231, -886.17214).
    var camera = ViewCamera(Camera(scale: 0.37, offset: DevicePoint(x: 100, y: 40)))
    camera.receive(.actualSize)
    for frame in 0...5 {
        _ = camera.draw(frame: frame)
    }
    expectClose(camera.draw(frame: 6), scale: 0.820899594794783307, offset: (-1240.512308849355778, -886.172140659554901))
    // A pinch of 1.25 at (300, 200) points, device point (600, 400): scale 1.25 x 0.82089959, and the
    // offset 600 - (600 + 1240.51231) x 1.25 and 400 - (400 + 886.17214) x 1.25.
    camera.receive(.pinch(factor: 1.25, at: ViewPoint(x: 300, y: 200)))
    let pinched = camera.draw(frame: 7)
    #expect(!camera.isGliding(at: time(ofFrame: 7)))
    let expected = (scale: 1.026124493493479134, offset: (-1700.640386061694722, -1207.715175824443626))
    expectClose(pinched, scale: expected.scale, offset: expected.offset)
    expectClose(camera.draw(frame: 120), scale: expected.scale, offset: expected.offset)
}

private func expectReducedMotion(_ input: ViewCamera.Input, to end: Camera) {
    var camera = ViewCamera(Camera(scale: 0.5, offset: DevicePoint(x: 100, y: 40)))
    camera.receive(input)
    let firstTime = time(ofFrame: 0)
    let first = camera.frame(at: firstTime, in: viewport, bounds: layout.bounds, cells: cells, reduceMotion: true)
    #expect(first == end)
    #expect(!camera.isGliding(at: firstTime))
    #expect(camera.glideTarget == nil)
    // Switching Reduce Motion off next frame cannot bring the glide back.
    #expect(camera.draw(frame: 1) == end)
}

@Test("With Reduce Motion, Actual Size shows 100% in the first frame and keeps the centre still")
func actualSizeWithReducedMotion() {
    // At half scale the centre (1200, 800) shows scene point (2200, 1520).
    expectReducedMotion(.actualSize, to: Camera(scale: 1, offset: DevicePoint(x: -1000, y: -720)))
}

@Test("With Reduce Motion, Zoom to Fit centres the whole board in the first frame")
func zoomToFitWithReducedMotion() {
    // The top margin is 40 device pixels. The board's middle at x = 1463 goes to x = 1200.
    expectReducedMotion(.zoomToFit, to: Camera(scale: fitScale, offset: DevicePoint(x: 1200 - 1463 * fitScale, y: 40)))
}

@Test("With Reduce Motion, a wheel notch keeps the point under the pointer still in the first frame")
func notchWithReducedMotion() {
    // Device point (600, 400) shows scene point (1000, 720). At 0.6 its offset is (600 - 600, 400 - 432).
    expectReducedMotion(
        .notch(factor: 1.2, at: ViewPoint(x: 300, y: 200)), to: Camera(scale: 0.6, offset: DevicePoint(x: 0, y: -32)))
}

@Test("A wheel notch after the view has been still glides from where the view is, from the first frame that shows it")
func notchAfterIdle() {
    // Frame 0 is the last frame before the display link pauses; the notch's first frame reaches the
    // screen 5 s later, frame 600. A notch of 2 at (300, 200) points, device point (600, 400), holds scene
    // point ((600 - 100) / 0.5, (400 - 40) / 0.5) = (1000, 720) there: at scale s the offset is
    // (600 - 1000 s, 400 - 720 s), and the glide rests at scale 1, offset (-400, -320). Frame 601 is
    // 1/120 s in, 5/72 of the glide's time and 1 - (67/72)^3 of its way: s = 0.5 x 2^0.19420064 = 0.57204504.
    let start = Camera(scale: 0.5, offset: DevicePoint(x: 100, y: 40))
    var camera = ViewCamera(start)
    #expect(camera.draw(frame: 0) == start)
    camera.receive(.notch(factor: 2, at: ViewPoint(x: 300, y: 200)))
    #expect(camera.draw(frame: 600) == start)
    #expect(camera.isGliding(at: time(ofFrame: 601)))
    expectClose(camera.draw(frame: 601), scale: 0.572045036609777242, offset: (27.954963390222758, -11.872426359039614))
    #expect(camera.draw(frame: 720) == Camera(scale: 1, offset: DevicePoint(x: -400, y: -320)))
}

@Test("Zoom to Fit after the view has been still glides from where the view is, from the first frame that shows it")
func zoomToFitAfterIdle() {
    // At 100% with the board's middle (1463, 1065.5) at the centre: offset (1200 - 1463, 800 - 1065.5).
    // Zoom to Fit keeps that point there all the way to scale f = 1520 / 2131, so at scale s the offset
    // is (1200 - 1463 s, 800 - 1065.5 s), and it rests at (156.47114, 40). Frame 601 is 1/120 s in:
    // s = f^(1 - (67/72)^3) = 0.93648974.
    let start = Camera(scale: 1, offset: DevicePoint(x: -263, y: -265.5))
    var camera = ViewCamera(start)
    #expect(camera.draw(frame: 0) == start)
    camera.receive(.zoomToFit)
    #expect(camera.draw(frame: 600) == start)
    #expect(camera.isGliding(at: time(ofFrame: 601)))
    expectClose(camera.draw(frame: 601), scale: 0.936489743079009159, offset: (-170.084494124590400, -197.829821250684259))
    expectClose(camera.draw(frame: 720), scale: fitScale, offset: (156.471140309713749, 40))
}

@Test("Cmd-0 during a wheel notch's glide rests at exactly 100% about the scene point at the centre in its own frame, not the frame before")
func actualSizeDuringNotchGlide() {
    // A notch of 2 at device point (600, 400) from scale 0.5 with offset (100, 40) holds scene point
    // (1000, 720) there: at scale s the offset is (600 - 1000 s, 400 - 720 s), and the centre (1200, 800)
    // shows (1000 + 600 / s, 720 + 400 / s). Cmd-0 arrives after frame 1 and applies at frame 2, 2/120 s
    // in: 5/36 of the glide's time, 1 - (31/36)^3 of its way, s = 0.5 x 2^0.36147548 = 0.64236958. The
    // centre shows (1934.04174, 1342.69449), and Cmd-0 keeps it there at scale 1: offset
    // (1200 - 1934.04174, 800 - 1342.69449).
    var camera = ViewCamera(Camera(scale: 0.5, offset: DevicePoint(x: 100, y: 40)))
    camera.receive(.notch(factor: 2, at: ViewPoint(x: 300, y: 200)))
    _ = camera.draw(frame: 0)
    _ = camera.draw(frame: 1)
    camera.receive(.actualSize)
    expectClose(camera.draw(frame: 2), scale: 0.642369580298189500, offset: (-42.369580298189500, -62.506097814696440))
    let rest = camera.draw(frame: 120)
    #expect(rest.scale == 1)
    expectClose(rest, scale: 1, offset: (-734.041739214174121, -542.694492809449414))
}

@Test("A glide's target is given only while the glide moves the frame drawn: none at rest, in a pan with no glide, at the glide's last frame, or once a pinch has ended it")
func glideTargetOnlyWhileGliding() {
    var camera = ViewCamera(.fitting(layout.bounds, in: viewport))
    _ = camera.draw(frame: 0)
    #expect(camera.glideTarget == nil)
    camera.receive(.pan(ViewVector(dx: 10, dy: 0)))
    _ = camera.draw(frame: 1)
    #expect(camera.glideTarget == nil)

    // Cmd-0 at frame 2 glides for 0.12 s: frame 16 is 0.1167 s in, frame 17 shows the target.
    camera.receive(.actualSize)
    let first = camera.draw(frame: 2)
    #expect(first.scale == fitScale)
    #expect(camera.target.scale == 1)
    #expect(camera.glideTarget == camera.target)
    let last = camera.draw(frame: 16)
    #expect(last != camera.target)
    #expect(camera.glideTarget == camera.target)
    #expect(camera.draw(frame: 17) == camera.target)
    #expect(camera.glideTarget == nil)

    // A pinch ends a glide where it is shown.
    camera.receive(.zoomToFit)
    _ = camera.draw(frame: 20)
    #expect(camera.glideTarget == camera.target)
    camera.receive(.pinch(factor: 1.1, at: ViewPoint(x: 600, y: 400)))
    _ = camera.draw(frame: 21)
    #expect(camera.glideTarget == nil)
}

@Test("A sheet is left where its view comes to rest, input no frame has drawn yet included, and none of that input reaches the next sheet; it comes back with the same spot at the centre and the same size in points on a view of another size and density")
func sheetIsLeftAtRest() {
    // Cmd-0 rests at scale 1 with the board's middle (1463, 1065.5) at the centre (1200, 800); a pan of 30 x 20 points
    // moves that by 60 x 40 device pixels.
    var camera = ViewCamera(.fitting(layout.bounds, in: viewport))
    camera.receive(.actualSize)
    _ = camera.draw(frame: 0)
    _ = camera.draw(frame: 3)
    camera.receive(.pan(ViewVector(dx: 30, dy: 20)))
    let left = camera.settle(in: viewport, bounds: layout.bounds, cells: cells)
    expectClose(left, scale: 1, offset: (-203, -225.5))
    #expect(camera.shown == left)

    let next = Camera(scale: 2, offset: DevicePoint(x: 5, y: 6))
    camera.jump(to: next)
    #expect(camera.draw(frame: 4) == next)

    // The sheet shown was taken off the board: nothing settled it.
    camera.receive(.zoomToFit)
    camera.start(at: left)
    #expect(camera.draw(frame: 5) == left)
    #expect(camera.target == left)

    // The scene point at the centre is (1200 + 203, 800 + 225.5). At 1 pixel per point the same size is scale 0.5.
    let small = Viewport(size: ViewSize(width: 600, height: 400), backingScale: 1)
    expectClose(SheetView(of: left, in: viewport).camera(in: small), scale: 0.5, offset: (300 - 1403 * 0.5, 200 - 1025.5 * 0.5))
}
