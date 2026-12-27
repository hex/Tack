/// Where what is typed for a picture lies over the board.
extension ViewRect {
    /// The rectangle of `size` right of `picture`, `gap` points away, or else left of it, with its top where the picture has its
    /// own, and all of it inside this one. Where neither side has room it lies over the picture, at the end that is nearer.
    public func place(_ size: ViewSize, beside picture: ViewRect, gap: Double) -> ViewRect {
        let columns = x...max(x, maxX - size.width), rows = y...max(y, maxY - size.height)
        let (right, left) = (picture.maxX + gap, picture.x - gap - size.width)
        let column = columns.contains(right) || !columns.contains(left) ? min(max(right, columns.lowerBound), columns.upperBound) : left
        return ViewRect(
            x: column, y: min(max(picture.y, rows.lowerBound), rows.upperBound), width: size.width, height: size.height)
    }

    /// The rectangle of `size` clear of the handles around `kept`, the part a crop leaves of a picture that takes `picture`, `gap` points
    /// away: right of the picture, left of it, below or above it, or else inside that part, at its foot, or beside it over the rest. Where
    /// all of these leave this one it lies as `place(_:beside:gap:)` has it.
    public func place(_ size: ViewSize, clearOfCrop kept: ViewRect, of picture: ViewRect, gap: Double) -> ViewRect {
        func along(_ start: Double, _ length: Double, from low: Double, to high: Double) -> Double { min(max(start, low), max(low, high - length)) }
        func beside(_ rect: ViewRect) -> [(x: Double, y: Double)] {
            let row = along(rect.y, size.height, from: y, to: maxY), middle = rect.x + (rect.width - size.width) / 2
            let column = along(middle, size.width, from: x, to: maxX)
            return [
                (rect.maxX + gap, row), (rect.x - gap - size.width, row), (column, rect.maxY + gap), (column, rect.y - gap - size.height),
            ]
        }
        // What of it is in view has its foot.
        let left = max(kept.x, x), right = min(kept.maxX, maxX), top = max(kept.y, y), foot = min(kept.maxY, maxY)
        let fits = right - left >= size.width + 2 * gap && foot - top >= size.height + 2 * gap
        let inside = fits ? [(x: left + (right - left - size.width) / 2, y: foot - gap - size.height)] : []
        let place = (beside(picture) + inside + beside(kept)).first {
            $0.x >= x && $0.x + size.width <= maxX && $0.y >= y && $0.y + size.height <= maxY
        }
        return place.map { ViewRect(x: $0.x, y: $0.y, width: size.width, height: size.height) } ?? self.place(size, beside: picture, gap: gap)
    }

    /// The rectangle of `size` beside the pin that takes `spot`, as `place(_:beside:gap:)` has it beside a picture, but where
    /// neither side has room right below the pin, or else above it: over it only where there is none either.
    public func place(_ size: ViewSize, clearOf spot: ViewRect, gap: Double) -> ViewRect {
        let hasSide = spot.maxX + gap + size.width <= maxX || spot.x - gap - size.width >= x
        let row = [spot.maxY + gap, spot.y - gap - size.height].first { $0 >= y && $0 + size.height <= maxY }
        guard !hasSide, let row else { return place(size, beside: spot, gap: gap) }
        let middle = spot.x + (spot.width - size.width) / 2
        return ViewRect(x: min(max(middle, x), max(x, maxX - size.width)), y: row, width: size.width, height: size.height)
    }
}
