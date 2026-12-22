import AppKit
import QuartzCore
import TackViewer

/// The tiles of the app's icon, drawn faintly on the canvas, or packed into a slot for each image dragged over it.
/// Every layer has the values it ends with from the start of a motion, which begins at what is on screen: a motion
/// cut short by another ends where that one does.
@MainActor
final class MosaicView: NSView {
    /// The icon's tiles, then one for each image past them once so many were dragged.
    private var tiles: [CAGradientLayer] = []
    private var icon = CGRect.zero
    private var space = CGRect.zero
    private var images = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("MosaicView is made in code only")
    }

    override var isFlipped: Bool { true }

    /// Draws the icon in `icon` and slots in `space`, in points from the view's top left corner. Too small an icon is
    /// left out, and slots with it.
    func place(icon: CGRect, slotsIn space: CGRect) {
        guard icon != self.icon || space != self.space else { return }
        self.icon = icon
        self.space = space
        isHidden = icon.width < 48
        arrange(moving: false)
    }

    /// Packs the tiles into a slot for each of `images` images, or back into the icon for none.
    func show(images: Int) {
        guard images != self.images else { return }
        self.images = images
        arrange(moving: true)
    }

    /// Where a tile goes, and how opaque its white is at its top and at its bottom.
    private struct Look {
        let frame: CGRect
        let radius: CGFloat
        let top: CGFloat
        let bottom: CGFloat
    }

    private var looks: [Look] {
        guard images > 0 else {
            return Mosaic.tiles.map { tile in
                Look(
                    frame: CGRect(
                        x: icon.minX + tile.minX * icon.width, y: icon.minY + tile.minY * icon.height,
                        width: tile.width * icon.width, height: tile.height * icon.height),
                    radius: 20 / 680 * icon.width, top: 0.25 - 0.1 * tile.minY, bottom: 0.15 - 0.07 * tile.minY)
            }
        }
        return Mosaic.slots(for: images, in: space.size).flatMap(\.tiles).map { tile in
            Look(
                frame: tile.offsetBy(dx: space.minX, dy: space.minY), radius: min(6, min(tile.width, tile.height) / 4),
                top: 0.34, bottom: 0.2)
        }
    }

    /// Nothing while they are hidden, in a window with no room for them: `place` arranges them once there is.
    private func arrange(moving: Bool) {
        guard !isHidden else { return }
        let fades = moving && NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let moves = moving && !fades
        let looks = looks
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        while tiles.count < looks.count {
            let tile = CAGradientLayer()
            tile.borderWidth = 0.5
            tile.borderColor = .white.copy(alpha: 0.08)
            tile.opacity = tiles.count < Mosaic.tiles.count ? 1 : 0
            tiles.append(tile)
            layer?.addSublayer(tile)
        }
        for (index, tile) in tiles.enumerated() {
            let isAdded = index >= Mosaic.tiles.count
            if index < looks.count {
                let look = looks[index]
                let hairline = 0.5 / look.frame.height
                let values: [String: Any] = [
                    "position": CGPoint(x: look.frame.midX, y: look.frame.midY),
                    "bounds": CGRect(origin: .zero, size: look.frame.size),
                    "cornerRadius": look.radius,
                    "colors": [0.5, 0.5, look.top, look.bottom].map { CGColor(gray: 1, alpha: $0) },
                    "locations": [0, hairline, hairline, 1],
                ]
                set(values, of: tile, over: moves && !isAdded ? 0.3 : 0, after: 0.007 * Double(index))
            }
            // An added tile fades in at its slot, and out where it is.
            if isAdded {
                let shows = index < looks.count
                set(["opacity": shows ? 1 : 0], of: tile, over: !moves ? 0 : shows ? 0.3 : 0.16)
            }
        }
        if fades {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.15
            layer?.add(fade, forKey: kCATransition)
        }
    }

    /// Gives `tile` its `values`, and lets it reach them from what is on screen over `duration` seconds, or at once.
    private func set(_ values: [String: Any], of tile: CALayer, over duration: Double, after delay: Double = 0) {
        let shown = tile.presentation() ?? tile
        for (key, value) in values {
            let change = CABasicAnimation(keyPath: key)
            change.fromValue = shown.value(forKeyPath: key)
            change.toValue = value
            change.duration = duration
            change.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.25, 1)
            change.beginTime = tile.convertTime(CACurrentMediaTime(), from: nil) + delay
            change.fillMode = .backwards
            tile.setValue(value, forKeyPath: key)
            if duration > 0 { tile.add(change, forKey: key) } else { tile.removeAnimation(forKey: key) }
        }
    }
}
