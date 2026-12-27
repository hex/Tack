import Foundation

/// The tiles of the app's icon, which stand for images on a board that has none, and the slots they pack into for
/// images dragged over it. Y grows down.
public enum Mosaic {
    /// The tiles of Icon/AppIcon.icon/Assets/glyph.svg, as fractions of the square they fill. Their order is the
    /// one they are shared out to slots in.
    public static let tiles: [CGRect] = {
        let glyph: [(x: Double, y: Double, width: Double, height: Double)] = [
            (172, 172, 192, 148), (172, 356, 64, 312), (272, 356, 92, 312), (400, 320, 64, 174), (400, 530, 64, 138),
            (172, 704, 152, 148), (400, 172, 148, 112), (500, 320, 48, 348), (584, 356, 84, 276), (360, 704, 188, 148),
            (584, 668, 84, 184), (704, 356, 52, 138), (584, 172, 268, 148), (704, 530, 52, 138), (792, 356, 60, 66),
            (792, 458, 60, 108), (792, 602, 60, 66), (704, 704, 148, 148),
        ]
        return glyph.map { CGRect(x: ($0.x - 172) / 680, y: ($0.y - 172) / 680, width: $0.width / 680, height: $0.height / 680) }
    }()

    /// Of the tiles in the icon, as a fraction of its side.
    public static let cornerRadius = 20.0 / 680

    /// How opaque the white of `tile`, one of the icon's, is at its top and at its bottom.
    public static func shade(of tile: CGRect) -> (top: Double, bottom: Double) {
        (0.25 - 0.1 * tile.minY, 0.15 - 0.07 * tile.minY)
    }

    /// The place of one dragged image, and the tiles that fill it.
    public struct Slot: Equatable, Sendable {
        public let frame: CGRect
        public let tiles: [CGRect]
    }

    /// A slot for each of `images` images, in their order: up to six in one row, more in rows of the length that
    /// makes the slots largest. They are centred on the bottom edge of `size`, and no wider than 300. The tiles are
    /// shared out evenly, the first slots taking those left over; with more images than tiles each slot has one.
    public static func slots(for images: Int, in size: CGSize) -> [Slot] {
        guard images > 0 else { return [] }
        /// The width of a slot, 4 to 3, with `columns` in a row and gaps of 0.12 of it.
        func width(_ columns: Int) -> Double {
            let columns = Double(columns), rows = (Double(images) / columns).rounded(.up)
            return min(300, size.width / (columns + 0.12 * (columns - 1)), size.height / (0.75 * rows + 0.12 * (rows - 1)))
        }
        // The range is not empty: more than six images are left to it.
        let columns = images <= 6 ? images : (1..<images).max { width($0) < width($1) }!
        let rows = (images + columns - 1) / columns
        let slot = CGSize(width: width(columns), height: 0.75 * width(columns))
        let gap = 0.12 * slot.width
        let left = (size.width - Double(columns) * (slot.width + gap) + gap) / 2
        let top = size.height - Double(rows) * (slot.height + gap) + gap
        let total = max(tiles.count, images)
        return (0..<images).map { image in
            let origin = CGPoint(
                x: left + Double(image % columns) * (slot.width + gap), y: top + Double(image / columns) * (slot.height + gap))
            let frame = CGRect(origin: origin, size: slot)
            let count = total / images + (image < total % images ? 1 : 0)
            return Slot(frame: frame, tiles: packed(count, in: frame, mirrored: image % 2 == 1))
        }
    }

    /// `count` tiles that fill `slot`, in columns of uneven widths and heights as the icon's are, from right to left
    /// when `mirrored`.
    private static func packed(_ count: Int, in slot: CGRect, mirrored: Bool) -> [CGRect] {
        let gap = 0.015 * slot.width
        let columns = Int(Double(count).squareRoot().rounded(.up))
        return parts(columns, of: slot.width, weights: [0.385, 0.27, 0.315], gap: gap).enumerated().flatMap { column, across in
            let x = mirrored ? slot.maxX - across.start - across.length : slot.minX + across.start
            let rows = count / columns + (column < count % columns ? 1 : 0)
            return parts(rows, of: slot.height, weights: [[0.49, 0.49], [0.62, 0.36], [0.38, 0.6]][column % 3], gap: gap).map {
                CGRect(x: x, y: slot.minY + $0.start, width: across.length, height: $0.length)
            }
        }
    }

    /// `length` cut into `count` parts with `gap` between them, each as long as its weight, taken in turn, asks for.
    private static func parts(_ count: Int, of length: Double, weights: [Double], gap: Double) -> [(start: Double, length: Double)] {
        let shares = (0..<count).map { weights[$0 % weights.count] }
        let unit = (length - gap * Double(count - 1)) / shares.reduce(0, +)
        var start = 0.0
        return shares.map { share in
            defer { start += share * unit + gap }
            return (start, share * unit)
        }
    }
}
