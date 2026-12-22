import TackCore
import TackViewer
import Testing

/// Expected values are worked out by hand. The viewport is 800 x 600 points at 2 device pixels per
/// point (1600 x 1200 device pixels), and the cursor sits off the view's centre, so a mixed-up axis
/// or a missed backing scale moves the result.
private let retina = Viewport(size: ViewSize(width: 800, height: 600), backingScale: 2)
private let cursor = ViewPoint(x: 600, y: 150)

@Test("Zooming keeps the scene point under the cursor under the cursor")
func zoomKeepsTheScenePointUnderTheCursor() {
    // Device point under the cursor: (1200, 300). Scene point: ((1200 - 100) / 0.5, (300 + 40) / 0.5) = (2200, 680).
    let camera = Camera(scale: 0.5, offset: DevicePoint(x: 100, y: -40))
    #expect(camera.scenePoint(at: cursor, in: retina) == ScenePoint(x: 2200, y: 680))

    let limits = ZoomLimits(minimum: 0.1, maximum: 32)
    let zoomed = camera.zoomed(by: 2, at: cursor, in: retina, limits: limits)
    // Scale 1: the scene point lands at 1200 - 2200 = -1000 and 300 - 680 = -380 from the origin.
    expectClose(zoomed, scale: 1, offset: (-1000, -380))
    #expect(zoomed.scenePoint(at: cursor, in: retina) == ScenePoint(x: 2200, y: 680))
}

@Test("Zoom stops at 32 device pixels per image pixel and at half the fit scale, still anchored at the cursor")
func zoomClampsAtItsLimits() {
    let camera = Camera(scale: 0.5, offset: DevicePoint(x: 100, y: -40))
    // A 4000 x 3000 board in 1600 x 1200 device pixels less 40 on each side: fit = min(1520 / 4000, 1120 / 3000) = 0.37333.
    let limits = ZoomLimits(fitting: SceneRect(x: 0, y: 0, width: 4000, height: 3000), in: retina)
    #expect(abs(limits.minimum - 0.18666666666666667) < 1e-12)
    #expect(limits.maximum == 32)

    // 0.5 x 100 = 50 stops at 32: (1200 - 2200 x 32, 300 - 680 x 32).
    expectClose(camera.zoomed(by: 100, at: cursor, in: retina, limits: limits), scale: 32, offset: (-69200, -21460))
    // 0.5 x 0.1 = 0.05 stops at 0.186667: (1200 - 2200 x 0.186667, 300 - 680 x 0.186667).
    expectClose(camera.zoomed(by: 0.1, at: cursor, in: retina, limits: limits),
                scale: 0.18666666666666667, offset: (789.3333333333333, 173.06666666666666))
}

@Test("Zoom limits for an empty board and for a tiny board: the minimum is never above 1")
func zoomLimitsAtTheExtremes() {
    // An empty board fits at scale 1, so zoom runs from 0.5 to 32.
    let empty = ZoomLimits(fitting: SceneRect(x: 0, y: 0, width: 0, height: 0), in: retina)
    #expect(empty.minimum == 0.5)
    #expect(empty.maximum == 32)
    // A 10 x 10 board fits at min(1520, 1120) / 10 = 112; half of that is above 1, so zoom runs from 1 to 32.
    let tiny = ZoomLimits(fitting: SceneRect(x: 0, y: 0, width: 10, height: 10), in: retina)
    #expect(tiny.minimum == 1)
    #expect(tiny.maximum == 32)
}

@Test("Zoom to Fit centres the board bounds inside a 20 point margin")
func fitCentresTheBoard() {
    // Scale 1120 / 3000 = 0.373333; the board is 1493.333 x 1120 device pixels, centred in 1600 x 1200.
    let camera = Camera.fitting(SceneRect(x: 0, y: 0, width: 4000, height: 3000), in: retina)
    expectClose(camera, scale: 0.37333333333333335, offset: (53.333333333333336, 40))
    // An empty board shows the scene origin at the view's centre, at scale 1.
    expectClose(Camera.fitting(SceneRect(x: 0, y: 0, width: 0, height: 0), in: retina), scale: 1, offset: (800, 600))
}

@Test("Actual Size draws one image pixel per device pixel at backing scale 2, keeping the centre")
func actualSizeIsOneImagePixelPerDevicePixel() {
    // The view's centre is device point (800, 600), scene point ((800 - 100) / 0.25, (600 - 50) / 0.25) = (2800, 2200).
    let camera = Camera(scale: 0.25, offset: DevicePoint(x: 100, y: 50))
    let actual = camera.actualSize(in: retina)
    expectClose(actual, scale: 1, offset: (-2000, -1600))
    // 100 image pixels span 100 device pixels, which is 50 points.
    let left = actual.viewPoint(of: ScenePoint(x: 2800, y: 2200), in: retina)
    let right = actual.viewPoint(of: ScenePoint(x: 2900, y: 2200), in: retina)
    #expect(left == ViewPoint(x: 400, y: 300))
    #expect(right.x - left.x == 50)
}

@Test("A trackpad pan moves the board by the gesture's points times the backing scale")
func panMovesByDevicePixels() {
    let camera = Camera(scale: 0.5, offset: DevicePoint(x: 100, y: -40))
    expectClose(camera.panned(by: ViewVector(dx: 12.5, dy: -3), in: retina), scale: 0.5, offset: (125, -46))
}

@Test("On a board smaller than half the view, Actual Size is inside the zoom limits and a wheel notch out stays at 100%")
func zoomOutFromActualSizeOnASmallBoard() {
    // One 400 x 300 panel: a 48 px band, so bounds 400 x 348. Fit = min(1520 / 400, 1120 / 348) = 3.2184;
    // half of it is 1.609, above 1, so the minimum is 1.
    let bounds = SceneRect(x: 0, y: 0, width: 400, height: 348)
    let limits = ZoomLimits(fitting: bounds, in: retina)
    #expect(limits.minimum == 1)
    #expect(limits.maximum == 32)
    // Actual Size from the fitted camera keeps the board's middle (200, 174) at the centre (800, 600).
    let actual = Camera.fitting(bounds, in: retina).actualSize(in: retina)
    expectClose(actual, scale: 1, offset: (600, 426))
    // A wheel notch out would go to 0.8333, below the minimum: the camera stays at 100%.
    expectClose(actual.zoomed(by: 1 / 1.2, at: cursor, in: retina, limits: limits), scale: 1, offset: (600, 426))
}

@Test("A zoom from outside the limits never moves the scale against its direction")
func zoomNeverReversesFromOutsideTheLimits() {
    let limits = ZoomLimits(minimum: 1, maximum: 32)
    // Below the minimum, as after the window grows: out stays put, in moves in.
    // At scale 0.8 and offset 0 the cursor's device point (1200, 300) shows scene point (1500, 375).
    let small = Camera(scale: 0.8, offset: DevicePoint(x: 0, y: 0))
    expectClose(small.zoomed(by: 1 / 1.2, at: cursor, in: retina, limits: limits), scale: 0.8, offset: (0, 0))
    expectClose(small.zoomed(by: 1.1, at: cursor, in: retina, limits: limits), scale: 0.88, offset: (-120, -30))
    // Above the maximum, as after a move to a denser screen: in stays put, out moves out.
    // At scale 40 the cursor shows scene point (30, 7.5); at 40 / 1.2 = 33.333 it lands at (1200 - 1000, 300 - 250).
    let large = Camera(scale: 40, offset: DevicePoint(x: 0, y: 0))
    expectClose(large.zoomed(by: 1.2, at: cursor, in: retina, limits: limits), scale: 40, offset: (0, 0))
    expectClose(large.zoomed(by: 1 / 1.2, at: cursor, in: retina, limits: limits), scale: 100.0 / 3, offset: (200, 50))
}

@Test("Zoom to Fit stops at 32 device pixels per image pixel on a tiny board")
func fitStopsAtTheMaximum() {
    // 10 x 58 in 2800 x 2800 device pixels less 40 on each side: min(2720 / 10, 2720 / 58) = 46.9, held at 32.
    // The board's middle (5, 29) lands at the centre (1400, 1400): offset (1400 - 160, 1400 - 928).
    let large = Viewport(size: ViewSize(width: 1400, height: 1400), backingScale: 2)
    expectClose(Camera.fitting(SceneRect(x: 0, y: 0, width: 10, height: 58), in: large), scale: 32, offset: (1240, 472))
}
