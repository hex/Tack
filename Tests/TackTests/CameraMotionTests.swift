import TackCore
import TackViewer
import Testing

/// Expected values are worked out by hand (powers with `bc -l`). The viewport is 800 x 600 points at 2
/// device pixels per point; the cursor at (600, 150) points is device point (1200, 300). A glide lasts
/// 0.12 s and eases out: at a fraction x of its time it has covered 1 - (1 - x)^3 of its way, measured
/// on the scale's logarithm.
private let retina = Viewport(size: ViewSize(width: 800, height: 600), backingScale: 2)
private let cursor = ViewPoint(x: 600, y: 150)
private let limits = ZoomLimits(minimum: 0.1, maximum: 32)
/// Shows scene point ((1200 - 100) / 0.5, (300 + 40) / 0.5) = (2200, 680) under the cursor.
private let start = Camera(scale: 0.5, offset: DevicePoint(x: 100, y: -40))

private func at(_ seconds: Double) -> MediaTime {
    MediaTime(seconds: seconds)
}

@Test("A wheel notch glides from the camera on screen at the notch to the exact target at 120 ms and after")
func glideRunsFromStartToTarget() {
    var motion = CameraMotion(start)
    motion.zoom(by: 2, at: cursor, in: retina, limits: limits, time: at(0))
    // Scale 1 keeping (2200, 680) at (1200, 300): offset (1200 - 2200, 300 - 680).
    let target = Camera(scale: 1, offset: DevicePoint(x: -1000, y: -380))
    #expect(motion.target == target)
    #expect(motion.camera(at: at(0)) == start)
    #expect(motion.isGliding(at: at(0.1199)))
    #expect(motion.camera(at: at(0.12)) == target)
    #expect(!motion.isGliding(at: at(0.12)))
    #expect(motion.camera(at: at(5)) == target)
}

@Test("Mid-glide the scene point under the cursor stays under it while the scale eases out")
func glideKeepsTheAnchor() {
    var motion = CameraMotion(start)
    motion.zoom(by: 2, at: cursor, in: retina, limits: limits, time: at(0))
    // Half the time: 1 - 0.5^3 = 0.875 of the way from 0.5 to 1 on a log scale, 0.5 x 2^0.875.
    let middle = motion.camera(at: at(0.06))
    expectNear(middle.scale, 0.917004043204671231, "scale")
    let anchor = middle.scenePoint(at: cursor, in: retina)
    expectNear(anchor.x, 2200, "scene x under the cursor")
    expectNear(anchor.y, 680, "scene y under the cursor")
}

@Test("A second notch mid-glide aims from the first notch's target and holds the point under the cursor where it is now")
func secondNotchRetargets() {
    var motion = CameraMotion(start)
    // First notch: 0.5 to 0.6 at the cursor.
    motion.zoom(by: 1.2, at: cursor, in: retina, limits: limits, time: at(0))
    // At 0.06 s the camera shows scale 0.5 x 1.2^0.875 = 0.586480524138331512, with (2200, 680) still
    // at (1200, 300): offset (1200 - 2200 x 0.58648, 300 - 680 x 0.58648).
    let shown = motion.camera(at: at(0.06))
    expectNear(shown.scale, 0.586480524138331512, "scale at the second notch")
    expectNear(shown.offset.x, -90.257153104329327, "offset x at the second notch")
    expectNear(shown.offset.y, -98.806756414065428, "offset y at the second notch")

    // Second notch with the pointer moved to (200, 450) points, device point (400, 900), which shows
    // scene point (2200 + (400 - 1200) / 0.58648, 680 + (900 - 300) / 0.58648) = (835.93, 1703.05).
    let moved = ViewPoint(x: 200, y: 450)
    motion.zoom(by: 1.2, at: moved, in: retina, limits: limits, time: at(0.06))
    // Nothing jumps at the notch.
    #expect(motion.camera(at: at(0.06)) == shown)
    // The target scale is 0.6 x 1.2 = 0.72, not 0.58648 x 1.2 = 0.70378, and the target keeps
    // (835.93, 1703.05) at (400, 900): offset (400 - 835.93 x 0.72, 900 - 1703.05 x 0.72).
    expectNear(motion.target.scale, 0.72, "target scale")
    expectNear(motion.target.offset.x, -201.870199788355633, "target offset x")
    expectNear(motion.target.offset.y, -326.197350158733275, "target offset y")

    // Halfway through the second glide: 0.58648 x (0.72 / 0.58648)^0.875, the moved anchor fixed.
    let middle = motion.camera(at: at(0.12))
    expectNear(middle.scale, 0.701774581220009462, "scale halfway through the second glide")
    let anchor = middle.scenePoint(at: moved, in: retina)
    expectNear(anchor.x, 835.930833039382823, "scene x under the moved cursor")
    expectNear(anchor.y, 1703.051875220462883, "scene y under the moved cursor")
    #expect(motion.isGliding(at: at(0.17)))
    #expect(motion.camera(at: at(0.18)) == motion.target)
}

@Test("A glide between two cameras at the same scale moves in a straight line at the eased pace")
func glideAtOneScalePans() {
    var motion = CameraMotion(Camera(scale: 1, offset: DevicePoint(x: 0, y: 0)))
    let target = Camera(scale: 1, offset: DevicePoint(x: -400, y: 200))
    motion.glide(to: target, time: at(0))
    // 0.875 of (-400, 200) at half the time.
    #expect(motion.camera(at: at(0.06)) == Camera(scale: 1, offset: DevicePoint(x: -350, y: 175)))
    #expect(motion.camera(at: at(0.12)) == target)
}
