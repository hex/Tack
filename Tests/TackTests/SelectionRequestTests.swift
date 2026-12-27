import Foundation
@testable import TackCore
@testable import TackViewer
import Testing

private func openForExport(_ board: CommentedBoard, in routing: inout AppRouting) throws -> WindowID {
    var window: WindowID?
    for case .window(.resolve(let request, let url)) in routing.request(board.url) {
        let found = Resolution(url, drafts: routing.drafts)
        for case .window(.openBoard(let id, _, _, _, _)) in routing.resolved(request, found, active: true) { window = id }
    }
    return try #require(window)
}

private func pictureJob(_ effects: [AppEffect]) throws -> BoardPicture {
    try #require(effects.count == 1)
    var job: BoardPicture?
    for case .picture(let picture) in effects { job = picture }
    return try #require(job)
}

@Test("Export Selection keeps the round's pictures across Save, uses their new places on X and leaves Share the whole sheet")
func exportKeepsRoundPictures() throws -> Void {
    let board = try transformBoard([200, 200], height: 100)
    defer { withExtendedLifetime(board) {} }
    let round = try board.onDisk.sheets[0].rounds[0]
    let a = round.panels[0], b = round.panels[1]
    let mark = exportLine(on: a.id, from: 20, to: 180, y: 50, color: "#ffffff", width: 4)
    let x = BoardSheet(id: .initial, name: SheetName("X")!, rounds: [round], marks: [mark])
    let y = BoardSheet(id: .generate(), name: SheetName("Y")!, rounds: [], marks: [])
    let seven = Board(revision: Revision(7), sheets: [x, y], comments: Comments())
    try BoardFile.encode(seven).write(to: URL(filePath: board.file))
    let store = DraftStore(root: board.folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
    var routing = AppRouting(bench: false, store: store)
    let window = try openForExport(board, in: &routing)
    var status = BoardStatus()
    _ = status.apply(.success(try readSnapshot(board.url.filePath)))
    let sheet = try #require(status.picturedSheet)
    var selection = BoardSelection()
    selection.read(x, in: sheet.folderID)
    #expect(selection.picturesForExport(in: status) == nil)
    selection.select(mark: mark.id)
    #expect(selection.picturesForExport(in: status) == nil)
    selection.selectAll()
    #expect(selection.picturesForExport(in: status) == [a.id, b.id])
    selection.select(round.id)
    let ids = try #require(selection.picturesForExport(in: status))
    #expect(ids == [a.id, b.id])

    let size = a.transform.displayed
    let c = Panel(id: .generate(), label: "C", image: a.image, size: a.size)
    let abc = try Round(id: round.id, columns: ColumnCount(3)!, panels: [
        a.placed(at: SheetPosition(x: 0, y: 0, image: size, band: 48)),
        b.placed(at: SheetPosition(x: 300, y: 0, image: size, band: 48)),
        c.placed(at: SheetPosition(x: 800, y: 0, image: size, band: 48)),
    ])!
    try BoardFile.encode(seven.putting(x.with(rounds: [abc]))).write(to: URL(filePath: board.file))
    _ = status.apply(.success(try readSnapshot(board.url.filePath)))
    #expect(selection.picturesForExport(in: status) == [a.id, b.id, c.id])
    _ = status.select(y.id, leaving: nil)
    #expect(selection.picturesForExport(in: status) == nil)

    let url = board.folder.url.appending(path: BoardPicture.name(of: sheet, on: board.url))
    let job = try pictureJob(routing.picture(of: window, showing: sheet, for: .selection(ids, to: url)))
    let written = job.perform()
    #expect(try written.outcome.get() == url)
    let finished = routing.pictured(written)
    #expect(finished.isEmpty)
    // 500 × 148 at 4×, including the 100-pixel gap.
    let image = try openImage(atPath: url.filePath, size: PixelSize(width: 2000, height: 592)!).get()
    var pixels = [UInt8](repeating: 0, count: 2000 * 592 * 4)
    pixels.withUnsafeMutableBytes { flattenOntoCanvas(image, into: $0) }
    // The white line on A crosses (100, 48 + 50) before scaling.
    let center = 4 * (392 * 2000 + 400)
    #expect(Array(pixels[center..<(center + 3)]) == [255, 255, 255])

    let folder = ShareFolder()
    defer { folder.remove() }
    let share = try pictureJob(routing.picture(of: window, showing: sheet, for: .share(folder, fromControls: false)))
    let shared = share.perform()
    let place = try shared.outcome.get()
    let offered = routing.pictured(shared)
    #expect(offered == [.offer(place, in: folder, on: window, fromControls: false)])
    // C extends the sheet to 1000 × 148 at 2×.
    _ = try openImage(atPath: place.filePath, size: PixelSize(width: 2000, height: 296)!).get()
}

@Test("Losing B or replacing the board before the read writes nothing and stops a waiting quit")
func selectionRefusesMissingPicturesAndReplacement() throws -> Void {
    for replace in [false, true] {
        let board = try transformBoard([200, 200], height: 100)
        let store = DraftStore(root: board.folder.url.appending(path: "Drafts", directoryHint: .isDirectory))
        var routing = AppRouting(bench: false, store: store)
        let window = try openForExport(board, in: &routing)
        var status = BoardStatus()
        _ = status.apply(.success(try readSnapshot(board.url.filePath)))
        let sheet = try #require(status.picturedSheet)
        var selection = BoardSelection()
        selection.read(status.shownSheet, in: sheet.folderID)
        selection.selectAll()
        let ids = try #require(selection.picturesForExport(in: status))
        let url = board.folder.url.appending(path: "AB.png")
        let job = try pictureJob(routing.picture(of: window, showing: sheet, for: .selection(ids, to: url)))
        let quit = routing.requestQuit()
        #expect(quit == .later([]))
        let reason: String
        if replace {
            let aside = board.folder.url.appending(path: "Aside.tack")
            try FileManager.default.moveItem(at: board.url, to: aside)
            try FileManager.default.copyItem(at: aside, to: board.url)
            reason = "no board at \(board.url.filePath)"
        } else {
            let delete = #"{"op":"deletePanel","panels":["\#(ids[1])"]}"#
            try #require(try board.edit(at: 7, delete).status == 0)
            reason = "A picture you selected is no longer on that sheet. Select again."
        }
        let failed = job.perform()
        if case .failure(.panelNotFound(let id, _)) = failed.outcome {
            #expect(id == ids[1] && !replace)
        } else {
            #expect(replace)
        }
        let news = WindowNews.notExported(reason: reason)
        let effects = routing.pictured(failed)
        #expect(effects == [.window(.say(news, on: window)), .replyToQuit(false)])
        #expect(!FileManager.default.fileExists(atPath: url.filePath))
        _ = status.apply(.success(try readSnapshot(board.url.filePath)))
        #expect(selection.picturesForExport(in: status) == nil)
    }
}
