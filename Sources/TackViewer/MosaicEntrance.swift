import Foundation

/// The ways the tiles of the app's icon come in when a board with no images shows: as one liquid that parts into them. Every
/// length is a fraction of the icon's side, and y grows down.
public enum MosaicEntrance: String, CaseIterable, Sendable {
    /// A drop in the middle flows outward and parts.
    case drop
    /// Liquid runs in from the top and fills the columns.
    case pour
    /// A whole sheet draws back into the tiles, from the middle outward.
    case melt
    /// A ring turns as it stretches into the corners.
    case eddy
    /// A ribbon ripples from left to right and stretches into the tiles.
    case ribbon
    /// Two drops meet in the middle and squeeze out above and below.
    case confluence

    /// A tile on its way, with its opacity from 0 to 1.
    public struct Tile: Equatable, Sendable {
        public let center: CGPoint
        public let size: CGSize
        public let radius: Double
        public let opacity: Double
    }

    /// Any of them but `last`, the one before.
    public static func next(after last: MosaicEntrance?, using generator: inout some RandomNumberGenerator) -> MosaicEntrance {
        // Five at least are left.
        allCases.filter { $0 != last }.randomElement(using: &generator)!
    }

    /// In seconds. The tiles are in their places then.
    public var duration: Double {
        switch self {
        case .drop: 1.25
        case .pour: 1.35
        case .melt: 1.15
        case .eddy: 1.1
        case .ribbon: 0.95
        case .confluence: 1.05
        }
    }

    /// How far apart two tiles still flow into one another `seconds` after the start.
    public func join(at seconds: Double) -> Double {
        let (widest, start, length) = switch self {
        case .drop: (0.045, 0.12, 0.75)
        case .pour: (0.034, 0.35, 0.7)
        case .melt: (0.03, 0.2, 0.7)
        case .eddy: (0.041, 0.14, 0.51)
        case .ribbon: (0.036, 0.09, 0.47)
        case .confluence: (0.039, 0.19, 0.44)
        }
        return widest * (1 - smooth((seconds - start) / length))
    }

    /// Where `tile` of `Mosaic.tiles` is `seconds` after the start.
    public func tile(at seconds: Double, of tile: CGRect) -> Tile {
        let (x, y, width, height) = (tile.midX - 0.5, tile.midY - 0.5, tile.width, tile.height)
        let distance = hypot(x, y)
        /// The tile `right` and `down` from its place, and larger by `wider` and `higher`.
        func moved(
            _ right: Double, _ down: Double, wider: Double, higher: Double, radius: Double = Mosaic.cornerRadius, opacity: Double
        ) -> Tile {
            Tile(
                center: CGPoint(x: tile.midX + right, y: tile.midY + down), size: CGSize(width: width + wider, height: height + higher),
                radius: radius, opacity: opacity)
        }
        /// What is left of the way from 1 to 0. It gets there with the entrance's end, however slow its spring.
        func rest(_ pace: Double) -> Double {
            (1 - spring(seconds, pace: pace, damping: 1)) * (1 - smooth((seconds - 0.55) / (duration - 0.6)))
        }
        switch self {
        case .drop:
            let place = 1 - spring(seconds - 0.05 - 0.1 * (0.7 - distance), pace: 8.5, damping: 0.8)
            let shape = 1 - spring(seconds - 0.12 - 0.12 * distance, pace: 9.5, damping: 0.86)
            return moved(
                -x * place, -y * place, wider: (0.11 - width) * shape, higher: (0.11 - height) * shape,
                radius: mix(0.055, Mosaic.cornerRadius, smooth(seconds / 0.8)), opacity: smooth(seconds / 0.16))
        case .pour:
            let delay = 0.1 * tile.midY + 0.16 * abs(tile.midX - 0.45)
            let fall = spring(seconds - delay, pace: 8.2, damping: 0.84)
            let shape = spring(seconds - delay - 0.05, pace: 7.5, damping: 0.9)
            // It is long while it falls, and not before.
            let stretch = 0.22 * clamped(1 - fall) * clamped(4 * fall)
            return moved(
                -0.18 * x * (1 - fall), (-0.08 - tile.midY) * (1 - fall), wider: -0.55 * width * (1 - shape),
                higher: stretch - 0.5 * height * (1 - shape), radius: mix(0.05, Mosaic.cornerRadius, shape),
                opacity: smooth((seconds - delay) / 0.14))
        case .melt:
            let whole = 1 - spring(seconds - 0.14 - 0.22 * distance, pace: 9, damping: 0.78)
            return moved(
                -0.05 * x * whole, -0.05 * y * whole, wider: 0.062 * whole, higher: 0.062 * whole, opacity: smooth(seconds / 0.2))
        case .eddy:
            let pull = rest(13 - 5 * distance)
            let angle = -0.94 * rest(10 + 6 * distance)
            // No tile's centre is the icon's.
            let scale = mix(1, 0.31 / distance, pull)
            let (cosine, sine) = (scale * cos(angle), scale * sin(angle))
            return moved(
                x * (cosine - 1) - y * sine, x * sine + y * (cosine - 1), wider: (0.205 - width) * pull,
                higher: (0.205 - height) * pull, radius: softened(pull), opacity: smooth(seconds / 0.105))
        case .ribbon:
            let bend = rest(17 - 6 * tile.midX)
            let pull = rest(15 - 5 * tile.midX)
            let wave = 0.16 * sin(2 * .pi * (tile.midX + 0.48 * bend))
            return moved(
                -0.18 * x * pull, wave * bend - 0.94 * y * pull, wider: 0.048 * pull, higher: (0.09 - height) * pull,
                radius: softened(pull), opacity: smooth(seconds / 0.105))
        case .confluence:
            let rush = rest(18 - 6 * abs(x))
            let spread = rest(12 - 5 * abs(y))
            // One spring is ahead of the other, which squeezes the drops as they meet.
            let squeeze = spread - rush
            return moved(
                ((x < 0 ? -0.32 : 0.32) - x) * rush - 0.86 * x * squeeze, -y * spread,
                wider: (0.21 - width) * rush + 0.052 * squeeze, higher: (0.23 - height) * rush + 0.21 * squeeze,
                radius: softened(spread), opacity: smooth(seconds / 0.105))
        }
    }
}

/// A tile's radius, rounder by how much of its way is left.
private func softened(_ rest: Double) -> Double {
    Mosaic.cornerRadius + 0.052 * rest
}

private func mix(_ start: Double, _ end: Double, _ share: Double) -> Double {
    start + (end - start) * share
}

private func clamped(_ value: Double) -> Double {
    min(1, max(0, value))
}

/// From 0 at 0 to 1 at 1, slow at both ends.
private func smooth(_ value: Double) -> Double {
    let value = clamped(value)
    return value * value * (3 - 2 * value)
}

/// Where a spring let go at 0 is on its way to 1 after `seconds`, by its pace in radians a second. With a damping of 1 it never
/// goes past the end.
private func spring(_ seconds: Double, pace: Double, damping: Double) -> Double {
    guard seconds > 0 else { return 0 }
    guard damping < 1 else { return 1 - exp(-pace * seconds) * (1 + pace * seconds) }
    let swing = pace * (1 - damping * damping).squareRoot()
    return 1 - exp(-damping * pace * seconds) * (cos(swing * seconds) + damping * pace / swing * sin(swing * seconds))
}
