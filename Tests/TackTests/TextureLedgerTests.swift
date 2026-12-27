import CoreGraphics
import Foundation
@testable import TackCore
import TackViewer
import Testing

/// The ledger as the window keeps it, minus the GPU: an image's "pixels" and "texture" are the image
/// `openImage` opens at the size board.json gives it, the check every stored image passes before the app decodes it.
private typealias Ledger = TextureLedger<CGImage, CGImage>

/// What the window sees when `tack open` runs on `board`: a watcher's first reading.
private func reading(of board: String) throws -> Reading {
    let readings = Readings()
    let watcher = BoardWatcher(boardAt: URL(filePath: board)) { readings.append($0) }
    defer { watcher.stop() }
    return try readings.wait(from: 0) { !$0.isEmpty }[0]
}

/// Opens each image in `keys` from `snapshot`'s folder, as the window's decoding threads do, and
/// uploads whatever opened.
private func make(_ keys: [TextureKey], from snapshot: BoardSnapshot, into ledger: inout Ledger) {
    for key in keys {
        guard case .image(let ref) = key else { continue }
        _ = ledger.made(key, from: snapshot.folderID, open(ref, in: snapshot))
    }
    for (key, image) in ledger.takeUploads(limit: .max) {
        ledger.ready(key, image)
    }
}

/// Opens `image` from `snapshot`'s folder at the size its board gives it.
private func open(_ image: ImageRef, in snapshot: BoardSnapshot) -> Result<CGImage, TackError> {
    guard let placement = BoardLayout(rounds: snapshot.board.rounds).placements.first(where: { $0.panel.image == image }) else {
        preconditionFailure("\(image) is not on the board")
    }
    return openImage(atPath: snapshot.folder.path(of: image), size: placement.panel.size)
}

private func isReady(_ ledger: Ledger, _ image: ImageRef) -> Bool {
    if case .ready = ledger.state(of: .image(image)) { true } else { false }
}

@Test("An image that failed loads once tack open finds the board made again at its path with that image, and its error line goes; an image already loaded is not read again")
func failedImageLoadsFromARebuiltBoard() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 3, shade: 1)
    try writeImage(folder.path("b.png"), width: 4, height: 3, shade: 2)
    #expect(try tack("new", "f.tack", in: folder).status == 0)
    #expect(try tack("add", "f.tack", "a.png", "b.png", in: folder).status == 0)
    let board = folder.path("f.tack")
    var status = BoardStatus()
    var ledger = Ledger()

    // The window opens the board after a's stored file is lost: a fails, b loads.
    #expect(status.apply(try reading(of: board)) == .board(fit: true))
    let old = try #require(status.shown)
    let oldPlacements = BoardLayout(rounds: old.board.rounds).placements
    let a = oldPlacements[0].panel.image
    let b = oldPlacements[1].panel.image
    try FileManager.default.removeItem(atPath: old.folder.path(of: a))
    let opening = ledger.want(oldPlacements, from: old.folderID)
    #expect(opening == [.image(a), .image(b)])
    make(opening, from: old, into: &ledger)
    #expect(ledger.failures.map(\.error) == [.imageNotFound(path: old.folder.path(of: a))])
    #expect(isReady(ledger, b))

    // An agent's rebuild with the same images, then `tack open`: the folder at the path is a new
    // board. Its images have the same digests, so the same textures.
    try FileManager.default.removeItem(atPath: board)
    #expect(try tack("new", "f.tack", in: folder).status == 0)
    #expect(try tack("add", "f.tack", "a.png", "b.png", in: folder).status == 0)
    #expect(status.apply(try reading(of: board)) == .board(fit: true))
    let rebuilt = try #require(status.shown)
    let rebuiltPlacements = BoardLayout(rounds: rebuilt.board.rounds).placements
    #expect(rebuiltPlacements.map(\.panel.image) == [a, b])

    // Only a is read again, from the new folder; b's texture stays.
    let reopening = ledger.want(rebuiltPlacements, from: rebuilt.folderID)
    #expect(reopening == [.image(a)])
    make(reopening, from: rebuilt, into: &ledger)
    #expect(isReady(ledger, a))
    #expect(isReady(ledger, b))
    #expect(ledger.failures.isEmpty)
}

@Test("An image still being read when the board is made again at its path is read again from the new folder, and what the old reading gives is dropped")
func loadingImageMovesToARebuiltBoard() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 3)
    #expect(try tack("new", "l.tack", in: folder).status == 0)
    #expect(try tack("add", "l.tack", "a.png", in: folder).status == 0)
    let board = folder.path("l.tack")
    var status = BoardStatus()
    var ledger = Ledger()

    #expect(status.apply(try reading(of: board)) == .board(fit: true))
    let old = try #require(status.shown)
    let a = BoardLayout(rounds: old.board.rounds).placements[0].panel.image
    #expect(ledger.want(BoardLayout(rounds: old.board.rounds).placements, from: old.folderID) == [.image(a)])

    // The rebuild removes the folder, and the reading opens the image before the folder is made again.
    try FileManager.default.removeItem(atPath: board)
    let late = open(a, in: old)
    guard case .failure(let error) = late else {
        Issue.record("the image opened from a removed folder")
        return
    }
    #expect(error == .imageNotFound(path: old.folder.path(of: a)))
    #expect(try tack("new", "l.tack", in: folder).status == 0)
    #expect(try tack("add", "l.tack", "a.png", in: folder).status == 0)
    #expect(status.apply(try reading(of: board)) == .board(fit: true))
    let rebuilt = try #require(status.shown)
    let reopening = ledger.want(BoardLayout(rounds: rebuilt.board.rounds).placements, from: rebuilt.folderID)
    #expect(reopening == [.image(a)])

    // That reading's failure reaches the window only after `tack open`. It changes nothing.
    let taken = ledger.made(.image(a), from: old.folderID, late)
    #expect(!taken)
    #expect(ledger.failures.isEmpty)

    make(reopening, from: rebuilt, into: &ledger)
    #expect(isReady(ledger, a))
    #expect(ledger.failures.isEmpty)
}

@Test("After a tack add lands while the board loads, the viewer asks to read none of its images again from the same folder: an image that failed stays failed with its line, and one still being read is not read twice")
func sameFolderKeepsFailedAndLoadingImages() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 3, shade: 1)
    try writeImage(folder.path("b.png"), width: 4, height: 3, shade: 2)
    #expect(try tack("new", "s.tack", in: folder).status == 0)
    #expect(try tack("add", "s.tack", "a.png", "b.png", in: folder).status == 0)
    let board = folder.path("s.tack")
    var status = BoardStatus()
    var ledger = Ledger()

    // The window opens the board after a's stored file is lost: a fails, b is still being read.
    #expect(status.apply(try reading(of: board)) == .board(fit: true))
    let opened = try #require(status.shown)
    let placements = BoardLayout(rounds: opened.board.rounds).placements
    let a = placements[0].panel.image
    let b = placements[1].panel.image
    try FileManager.default.removeItem(atPath: opened.folder.path(of: a))
    #expect(ledger.want(placements, from: opened.folderID) == [.image(a), .image(b)])
    let failureTaken = ledger.made(.image(a), from: opened.folderID, open(a, in: opened))
    #expect(failureTaken)
    let failure = TackError.imageNotFound(path: opened.folder.path(of: a))
    #expect(ledger.failures.map(\.error) == [failure])

    // An agent adds b again: a newer revision from the same folder, with a second panel showing b.
    #expect(try tack("add", "s.tack", "b.png", in: folder).status == 0)
    #expect(status.apply(try reading(of: board)) == .board(fit: false))
    let added = try #require(status.shown)
    #expect(added.folderID == opened.folderID)
    #expect(ledger.want(BoardLayout(rounds: added.board.rounds).placements, from: added.folderID) == [])
    #expect(ledger.failures.map(\.error) == [failure])

    // The reading of b started before the add is the one the window takes.
    let pixelsTaken = ledger.made(.image(b), from: added.folderID, open(b, in: added))
    #expect(pixelsTaken)
    #expect(ledger.takeUploads(limit: .max).map(\.key) == [.image(b)])
}

@Test("Pixels made for an image the board no longer names are never uploaded: the ledger hands them back")
func droppedImageLeavesNoUpload() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 3, shade: 1)
    try writeImage(folder.path("b.png"), width: 4, height: 3, shade: 2)
    #expect(try tack("new", "u.tack", in: folder).status == 0)
    #expect(try tack("add", "u.tack", "a.png", "b.png", in: folder).status == 0)
    var status = BoardStatus()
    var handedBack: [CGImage] = []
    var ledger = Ledger { handedBack.append($0) }
    #expect(status.apply(try reading(of: folder.path("u.tack"))) == .board(fit: true))
    let shown = try #require(status.shown)
    let placements = BoardLayout(rounds: shown.board.rounds).placements
    let a = placements[0].panel.image
    let b = placements[1].panel.image

    // Both images are made, and no frame has uploaded them yet.
    #expect(ledger.want(placements, from: shown.folderID) == [.image(a), .image(b)])
    let aPixels = try open(a, in: shown).get()
    let aTaken = ledger.made(.image(a), from: shown.folderID, .success(aPixels))
    let bTaken = ledger.made(.image(b), from: shown.folderID, open(b, in: shown))
    #expect(aTaken && bTaken)

    // The board, read from the same folder, then names b alone.
    #expect(ledger.want(placements.filter { $0.panel.image == b }, from: shown.folderID) == [])
    #expect(ledger.state(of: .image(a)) == nil)
    #expect(handedBack.map(ObjectIdentifier.init) == [ObjectIdentifier(aPixels)])
    #expect(ledger.takeUploads(limit: .max).map(\.key) == [.image(b)])
}

@Test("Pixels made but not yet uploaded when the board is made again at its path are uploaded, not made again, and a second reading of the same image is not taken: the ledger hands it back")
func madePixelsMoveToARebuiltBoard() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 3)
    #expect(try tack("new", "m.tack", in: folder).status == 0)
    #expect(try tack("add", "m.tack", "a.png", in: folder).status == 0)
    let board = folder.path("m.tack")
    var status = BoardStatus()
    var handedBack: [CGImage] = []
    var ledger = Ledger { handedBack.append($0) }

    // a is made, and no frame has uploaded it yet: the board is still moving.
    #expect(status.apply(try reading(of: board)) == .board(fit: true))
    let old = try #require(status.shown)
    let placements = BoardLayout(rounds: old.board.rounds).placements
    let a = placements[0].panel.image
    #expect(ledger.want(placements, from: old.folderID) == [.image(a)])
    let taken = ledger.made(.image(a), from: old.folderID, open(a, in: old))
    #expect(taken)

    // The rebuild, then `tack open`: a's stored file has the same digest in the new folder.
    try FileManager.default.removeItem(atPath: board)
    #expect(try tack("new", "m.tack", in: folder).status == 0)
    #expect(try tack("add", "m.tack", "a.png", in: folder).status == 0)
    #expect(status.apply(try reading(of: board)) == .board(fit: true))
    let rebuilt = try #require(status.shown)
    #expect(ledger.want(BoardLayout(rounds: rebuilt.board.rounds).placements, from: rebuilt.folderID) == [])
    let secondReading = try open(a, in: rebuilt).get()
    let again = ledger.made(.image(a), from: rebuilt.folderID, .success(secondReading))
    #expect(!again)
    #expect(handedBack.map(ObjectIdentifier.init) == [ObjectIdentifier(secondReading)])
    #expect(ledger.takeUploads(limit: .max).map(\.key) == [.image(a)])
}

@Test("A closed window's ledger keeps no pixels: those waiting for a frame are handed back, and those a read still running gives later are refused and handed back")
func closedLedgerKeepsNoPixels() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 3, shade: 1)
    try writeImage(folder.path("b.png"), width: 4, height: 3, shade: 2)
    #expect(try tack("new", "c.tack", in: folder).status == 0)
    #expect(try tack("add", "c.tack", "a.png", "b.png", in: folder).status == 0)
    var status = BoardStatus()
    var handedBack: [CGImage] = []
    var ledger = Ledger { handedBack.append($0) }
    #expect(status.apply(try reading(of: folder.path("c.tack"))) == .board(fit: true))
    let shown = try #require(status.shown)
    let placements = BoardLayout(rounds: shown.board.rounds).placements
    let a = placements[0].panel.image
    let b = placements[1].panel.image
    #expect(ledger.want(placements, from: shown.folderID) == [.image(a), .image(b)])
    let aPixels = try open(a, in: shown).get()
    let aTaken = ledger.made(.image(a), from: shown.folderID, .success(aPixels))
    #expect(aTaken)

    // The window closes while b is still being read.
    ledger.close()
    #expect(handedBack.map(ObjectIdentifier.init) == [ObjectIdentifier(aPixels)])
    let bPixels = try open(b, in: shown).get()
    let bTaken = ledger.made(.image(b), from: shown.folderID, .success(bPixels))
    #expect(!bTaken)
    #expect(handedBack.map(ObjectIdentifier.init) == [ObjectIdentifier(aPixels), ObjectIdentifier(bPixels)])
    #expect(!ledger.hasPendingUploads)
}

@Test("A texture uploaded by a frame the GPU did not finish fails with its line and is not made again from the same folder; one the board no longer names is left out")
func textureOfAFailedFrameFails() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 4, height: 3, shade: 1)
    #expect(try tack("new", "f.tack", in: folder).status == 0)
    #expect(try tack("add", "f.tack", "a.png", in: folder).status == 0)
    var status = BoardStatus()
    var ledger = Ledger()
    #expect(status.apply(try reading(of: folder.path("f.tack"))) == .board(fit: true))
    let shown = try #require(status.shown)
    let placements = BoardLayout(rounds: shown.board.rounds).placements
    let a = placements[0].panel.image
    let opening = ledger.want(placements, from: shown.folderID)
    #expect(opening == [.image(a)])
    make(opening, from: shown, into: &ledger)
    #expect(isReady(ledger, a))

    let lost = TackError.uploadFailed(texture: shown.folder.path(of: a), reason: "page fault")
    let failedA = ledger.uploadFailed(.image(a), lost)
    #expect(failedA)
    let failedLabel = ledger.uploadFailed(.label(text: "gone", width: 100, height: 20), .uploadFailed(texture: "label \"gone\"", reason: "page fault"))
    #expect(!failedLabel)
    #expect(ledger.failures.map(\.error) == [lost])
    #expect(!isReady(ledger, a))
    #expect(ledger.want(placements, from: shown.folderID).isEmpty)
}

@Test("A label spelled with other bytes is another texture, though the two strings compare equal: the ledger asks for it alone and lets the one before go")
func respelledLabelIsMadeAgain() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("a.png"), width: 100, height: 60)
    #expect(try tack("new", "r.tack", in: folder).status == 0)
    #expect(try tack("add", "r.tack", "a.png", in: folder).status == 0)
    let snapshot = try reading(of: folder.path("r.tack")).get()
    let round = try #require(snapshot.board.rounds.first)
    let panel = try #require(round.panels.first)
    /// The board's one panel, placed with `label`.
    func placement(labelled label: String) throws -> BoardLayout.Placement {
        let labelled = Panel(id: panel.id, label: label, image: panel.image, size: panel.size)
        let row = try #require(Round(id: round.id, columns: round.columns, panels: [labelled]))
        return try #require(BoardLayout(rounds: [row]).placements.first)
    }
    /// The UTF-8 bytes of each label texture in `keys`.
    func labelBytes(_ keys: [TextureKey]) -> [[UInt8]] {
        keys.compactMap { if case .label(let text, _, _) = $0 { Array(text.utf8) } else { nil } }
    }
    // é as one code point, then as e and a combining acute accent.
    let composed = try placement(labelled: "\u{e9}")
    let combining = try placement(labelled: "e\u{301}")
    #expect(composed.panel.label == combining.panel.label)
    #expect(composed.labelFrame == combining.labelFrame)
    let composedKey = try #require(composed.labelKey)
    #expect(composedKey != combining.labelKey)

    var ledger = TextureLedger<Int, Int>()
    let opening = ledger.want([composed], from: snapshot.folderID)
    #expect(opening == [.image(panel.image), composedKey])
    #expect(labelBytes(opening) == [[0xC3, 0xA9]])
    for key in opening {
        let kept = ledger.made(key, from: snapshot.folderID, .success(1))
        #expect(kept)
    }
    for (key, pixels) in ledger.takeUploads(limit: .max) {
        ledger.ready(key, pixels)
    }

    let respelled = ledger.want([combining], from: snapshot.folderID)
    #expect(labelBytes(respelled) == [[0x65, 0xCC, 0x81]])
    #expect(respelled.count == 1)
    // The band is as wide as the 100-pixel image and 48 pixels high, the least a label band can be.
    #expect(respelled == [.label(text: "e\u{301}", width: 100, height: 48)])
    let before = ledger.state(of: composedKey)
    #expect(before == nil)
}

@Test("The label of a picture shown wider than a texture can be is made as wide as one can be, and its band stays as wide as the picture")
func labelOfWidestBand() throws {
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    func placement(width: Int, scale: Double) throws -> BoardLayout.Placement {
        let size = PixelSize(width: width, height: 20)!
        let panel = Panel(id: .generate(), label: "A", image: image, size: size, transform: try PictureTransform(source: size, scale: scale))
        let row = try #require(Round(id: .generate(), columns: ColumnCount(1)!, panels: [panel]))
        return try #require(BoardLayout(rounds: [row]).placements.first)
    }
    let widest = try placement(width: 16384, scale: 1), wider = try placement(width: 3277, scale: 5)
    #expect(widest.labelKey == .label(text: "A", width: 16384, height: 200) && wider.labelKey == .label(text: "A", width: 16384, height: 200))
    #expect(widest.labelFrame.size.width == 16384 && wider.labelFrame.size.width == 16385)
}

@Test("Of the labels of the same words the one with room for the most of them stands in for others, whichever was made last, and none that failed")
func labelOfSeveralBands() throws {
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let folder = FileID(device: 1, inode: 1)
    /// The pictures of a round, a twelfth of the widest of which is how high their bands are.
    func placements(_ widths: Int...) throws -> [BoardLayout.Placement] {
        let panels = widths.map { Panel(id: .generate(), label: "North", image: image, size: PixelSize(width: $0, height: 100)!) }
        return Array(BoardLayout(rounds: [try #require(Round(id: .generate(), columns: ColumnCount(2)!, panels: panels))]).placements)
    }
    let both = try placements(600, 1), wider = try placements(900)
    let error = TackError.uploadFailed(texture: "label", reason: "the GPU failed")
    for order in [[0, 1], [1, 0]] {
        var ledger = TextureLedger<Int, Int>()
        _ = ledger.want(both, from: folder)
        for picture in order {
            let key = try #require(both[picture].labelKey)
            _ = ledger.made(key, from: folder, .success(picture))
            for (key, pixels) in ledger.takeUploads(limit: .max) { ledger.ready(key, pixels) }
        }
        func label() -> [Double]? { ledger.label(of: wider[0]).map { [Double($0.texture), $0.scale, $0.isItsOwn ? 1 : 0] } }
        #expect(label() == [0, 1.5, 0])
        _ = ledger.want(wider, from: folder)
        #expect(label() == [0, 1.5, 0])
        // The GPU says so of a frame only once it is done with that.
        let isFailed = ledger.uploadFailed(try #require(both[0].labelKey), error)
        #expect(!isFailed && label() == nil && ledger.failures.isEmpty)
    }
}

@Test("Until the label of a picture is made for the band it has now, the last one of the same words is drawn at its size, and none of other words")
func labelOfAnotherBand() throws {
    let image = ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!
    let folder = FileID(device: 1, inode: 1), id = PanelID.generate()
    /// The one picture of a sheet. Its band is a twelfth as high as the picture is wide.
    func placement(_ label: String, width: Int) throws -> BoardLayout.Placement {
        let panel = Panel(id: id, label: label, image: image, size: PixelSize(width: width, height: 100)!)
        let row = try #require(Round(id: .generate(), columns: ColumnCount(1)!, panels: [panel]))
        return try #require(BoardLayout(rounds: [row]).placements.first)
    }
    let wide = try placement("A", width: 1200), narrow = try placement("A", width: 600), renamed = try placement("B", width: 600)
    var ledger = TextureLedger<Int, Int>()
    func make(_ keys: [TextureKey], as texture: Int) {
        for key in keys { _ = ledger.made(key, from: folder, .success(texture)) }
        for (key, pixels) in ledger.takeUploads(limit: .max) { ledger.ready(key, pixels) }
    }
    func label(_ placement: BoardLayout.Placement) -> [Double]? {
        ledger.label(of: placement).map { [Double($0.texture), $0.scale, $0.isItsOwn ? 1 : 0] }
    }
    #expect(label(wide) == nil)
    make(ledger.want([wide], from: folder), as: 1)
    #expect(label(wide) == [1, 1, 1] && label(narrow) == [1, 0.5, 0] && label(renamed) == nil)
    let missing = ledger.want([narrow], from: folder)
    #expect(label(narrow) == [1, 0.5, 0])
    make(missing, as: 2)
    #expect(label(narrow) == [2, 1, 1] && label(wide) == [2, 2, 0])
    // Nothing is called A any more.
    _ = ledger.want([renamed], from: folder)
    #expect(label(narrow) == nil)
}
