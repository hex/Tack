import TackCore
import TackViewer
import Testing

/// What one need asks for, compared whole.
private struct Want: Equatable, CustomStringConvertible {
    let image: ImageRef
    let size: PixelSize
    let level: ImageLevel

    var description: String { "\(image.digest.rawValue.suffix(3)) \(size.width)x\(size.height) \(level)" }
}

/// Image `number`'s name: the number in hexadecimal, padded to a digest.
private func image(_ number: Int) -> ImageRef {
    let hex = String(number, radix: 16)
    return ImageRef(digest: ImageDigest(rawValue: String(repeating: "0", count: 64 - hex.count) + hex)!, fileExtension: "png")!
}

/// From a portrait screenshot to an image its thumbnail holds whole, so one camera's needs mix levels
/// and leave images out.
private let sizes = [(922, 2054), (4000, 3000), (1600, 900), (300, 200), (200, 150)].map { PixelSize(width: $0.0, height: $0.1)! }

private func panel(_ number: Int, size: PixelSize? = nil) -> Panel {
    Panel(id: .generate(), label: nil, image: image(number), size: size ?? sizes[number % sizes.count])
}

/// 60 images in a round of `columns` columns, 30 more in a round of 6, and every fourth of the first 60
/// again in a round of 5. Image 0 shows a third time at a smaller size, so its panels need different
/// levels at once.
private func board(columns: Int) -> Board {
    Board.empty
        .appending(Round(id: .generate(), columns: ColumnCount(columns)!, panels: (0..<60).map { panel($0) })!)
        .appending(Round(id: .generate(), columns: ColumnCount(6)!, panels: (60..<90).map { panel($0) })!)
        .appending(Round(
            id: .generate(), columns: ColumnCount(5)!,
            panels: stride(from: 0, to: 60, by: 4).map { panel($0) } + [panel(0, size: PixelSize(width: 461, height: 1027)!)])!)
}

/// The needs worked out the plain way: the panels `camera` shows, picked nearest the view's centre
/// first and in board order at the same distance; each image once, where its first panel that needs
/// more than its thumbnail comes, at the highest level any of its panels needs, with the size of its
/// first panel that needs that level.
private func plainNeeds(of layout: BoardLayout, at camera: Camera, in viewport: Viewport) -> [Want] {
    let center = camera.scenePoint(at: viewport.center, in: viewport)
    var left = Projection(camera: camera).visibleImages(of: layout, in: viewport)
    var nearestFirst: [Panel] = []
    while !left.isEmpty {
        var nearest = 0
        for index in left.indices
        where left[index].imageFrame.squaredDistance(to: center) < left[nearest].imageFrame.squaredDistance(to: center) {
            nearest = index
        }
        nearestFirst.append(left.remove(at: nearest).panel)
    }
    func level(_ panel: Panel) -> ImageLevel {
        let longest = max(panel.size.width, panel.size.height)
        return ImageLevel.needed(imageLongestSide: longest, onScreen: Double(longest) * camera.scale)
    }
    var wants: [Want] = []
    for panel in nearestFirst where level(panel) > .thumbnail && !wants.contains(where: { $0.image == panel.image }) {
        let panels = nearestFirst.filter { $0.image == panel.image }
        let highest = panels.map(level).max()!
        let first = panels.first { level($0) == highest }!
        wants.append(Want(image: panel.image, size: first.size, level: highest))
    }
    return wants
}

@Test("The needs of the panels in view, asked frame after frame through glides, pans, a resize and a board change, are each time those worked out the plain way")
func detailNeedsMatchThePlainWorking() {
    let wide = Viewport(size: ViewSize(width: 1800, height: 1130), backingScale: 2)
    let tall = Viewport(size: ViewSize(width: 1100, height: 1300), backingScale: 2)
    let first = BoardLayout(board: board(columns: 9))
    var needs = DetailNeeds(layout: first)
    var view = ViewCamera(.fitting(first.bounds, in: wide))
    var time = 0.0
    var levels: Set<ImageLevel> = []
    var asked = 0
    var repeated = 0
    var last: (Camera, Viewport)?

    /// Draws a frame as the canvas does, after `input`, and asks for the needs at the camera's target.
    func frame(_ input: ViewCamera.Input? = nil, layout: BoardLayout, in viewport: Viewport) {
        if let input {
            view.receive(input)
        }
        time += 1 / 120
        _ = view.frame(at: MediaTime(seconds: time), in: viewport, bounds: layout.bounds, cells: CellGrid(layout: layout))
        let wanted = plainNeeds(of: layout, at: view.target, in: viewport)
        let got = needs.at(view.target, in: viewport).map { Want(image: $0.image, size: $0.size, level: $0.level) }
        #expect(got == wanted, "frame \(asked) at \(view.target)")
        levels.formUnion(wanted.map(\.level))
        if let last, last.0 == view.target, last.1 == viewport {
            repeated += 1
        }
        last = (view.target, viewport)
        asked += 1
    }

    frame(layout: first, in: wide)
    // Notches toward the board's top left, each landing while the last still glides.
    for notch in 0..<14 {
        frame(.notch(factor: 1.3, at: ViewPoint(x: 400 + Double(notch) * 20, y: 300)), layout: first, in: wide)
        frame(layout: first, in: wide)
        frame(layout: first, in: wide)
    }
    for _ in 0..<6 {
        frame(.pan(ViewVector(dx: -150, dy: -90)), layout: first, in: wide)
    }
    frame(.actualSize, layout: first, in: wide)
    frame(layout: first, in: wide)
    frame(.zoomToFit, layout: first, in: wide)
    for notch in 0..<6 {
        frame(.notch(factor: 1.25, at: wide.center), layout: first, in: wide)
        if notch % 2 == 0 {
            frame(layout: first, in: wide)
        }
    }
    // The window resized under a resting camera: the same target, another viewport.
    let resting = view.target
    #expect(plainNeeds(of: first, at: resting, in: tall) != plainNeeds(of: first, at: resting, in: wide))
    frame(layout: first, in: tall)
    frame(layout: first, in: tall)
    // A board change under the same camera: every panel of the first round moves.
    let second = BoardLayout(board: board(columns: 8))
    #expect(plainNeeds(of: second, at: resting, in: tall) != plainNeeds(of: first, at: resting, in: tall))
    needs = DetailNeeds(layout: second)
    frame(layout: second, in: tall)
    frame(.notch(factor: 1.3, at: tall.center), layout: second, in: tall)
    frame(layout: second, in: tall)

    #expect(levels == [.medium, .large, .full])
    #expect(repeated > 20)
}
