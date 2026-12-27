@testable import TackCore
import TackViewer
import Testing

@Test("Escape restores the surviving range, a second attempt clears it, and a written stroke forgets it")
func drawingRestoresRange() {
    let folder = FileID(device: 1, inode: 2)
    let round = RoundID.generate()
    let panels = ["A", "B", "C"].map { name in
        Panel(
            id: .generate(), label: name,
            image: ImageRef(digest: ImageDigest(rawValue: String(repeating: "a", count: 64))!, fileExtension: "png")!,
            size: PixelSize(width: 200, height: 100)!)
    }
    func sheet(_ pictures: [Panel]) -> BoardSheet {
        let row = Round(id: round, columns: ColumnCount(3)!, panels: pictures)!
        return BoardSheet(id: .initial, name: .initial, rounds: [row], marks: [])
    }
    var selection = BoardSelection()
    selection.read(sheet(panels), in: folder)
    selection.select(.picture(panels[0].id))
    selection.move(.right, extending: true)
    selection.move(.right, extending: true)
    var mode = DrawingMode()
    mode.choose(.arrow, selection: &selection)
    mode.chooseTarget(.background)
    #expect(selection.isEmpty)
    mode.press(clicks: 1, selection: &selection)
    selection.read(sheet(Array(panels.dropLast())), in: folder)
    #expect(mode.action(for: .key(.escape), holder: .canvas, isRowOpen: true) == .cancelPress)
    mode.cancelPress(selection: &selection)
    #expect(selection.pictures == [panels[0].id, panels[1].id])
    #expect(selection.lead == .picture(panels[1].id))
    var restored = selection
    restored.move(.left, extending: true)
    #expect(restored.single == .picture(panels[0].id))
    let cancelled = mode.release()
    #expect(cancelled == .cancelled)
    mode.press(clicks: 1, selection: &selection)
    #expect(selection.isEmpty)
    let stroke = mode.release()
    #expect(stroke == .held)
    mode.written()
    #expect(mode.tool == .arrow && mode.target == .background)
    mode.choose(nil, selection: &selection)
    #expect(selection.isEmpty && mode.tool == nil && mode.target == .picture)

    // Appending C leaves A and B in place but changes the sheet under the press.
    let pair = BoardLayout(rounds: sheet(Array(panels.dropLast())).rounds)
    let three = BoardLayout(rounds: sheet(panels).rounds)
    selection.select(.picture(panels[1].id))
    mode.choose(.pen, selection: &selection)
    mode.press(clicks: 1, selection: &selection)
    mode.read(pair, replacing: pair, selection: &selection)
    #expect(mode.pressState == .held)
    mode.read(three, replacing: pair, selection: &selection)
    #expect(mode.pressState == .cancelled && selection.single == .picture(panels[1].id))
}

@Test("A held press blocks commands even after a switch, and a double-click has only one first press")
func drawingOwnsRelease() {
    var selection = BoardSelection()
    var mode = DrawingMode()
    func action(_ command: DrawingMode.Command) -> DrawingMode.Action {
        mode.action(for: command, holder: .canvas, isRowOpen: false)
    }
    #expect(action(.key(.delete)) == .pass)
    mode.choose(.pen, selection: &selection)
    #expect(action(.key(.return)) == .exact)
    #expect(action(.key(.arrow(.right, extending: true))) == .flip(.right))
    #expect(action(.key(.escape)) == .disarm)
    #expect(mode.action(for: .key(.escape), holder: .canvas, isRowOpen: true) == .pass)
    #expect(mode.action(for: .key(.escape), holder: .comments, isRowOpen: false) == .pass)
    let arrow = DrawingMode.Command.key(.arrow(.right, extending: false))
    #expect(mode.action(for: arrow, holder: .chip(.generate()), isRowOpen: false) == .ignore)
    #expect(mode.action(for: .key(.return), holder: .text, isRowOpen: false) == .pass)
    for key in [BoardKey.space, .delete, .selectAll, .paste, .placePin, .commentOnPicture, .moveBefore] {
        #expect(action(.key(key)) == .ignore)
    }
    let commands: [DrawingMode.Command] = [.comments, .hidePins, .placePinForComment, .key(.undo), .key(.redo), .tab]
    for command in commands { #expect(action(command) == .pass) }
    mode.press(clicks: 1, selection: &selection)
    mode.choose(nil, selection: &selection)
    mode.chooseTarget(.background)
    #expect(mode.tool == .pen && mode.target == .picture)
    for command in commands + [.key(.return), .key(.arrow(.left, extending: false))] {
        #expect(action(command) == .ignore)
    }
    mode.leaveSheet()
    mode.choose(.line, selection: &selection)
    #expect(mode.tool == nil && action(.key(.escape)) == .ignore)
    for command in commands { #expect(action(command) == .ignore) }
    let late = mode.release()
    #expect(late == .cancelled)
    mode.choose(.line, selection: &selection)
    mode.press(clicks: 2, selection: &selection)
    #expect(mode.pressState == .cancelled)
    let second = mode.release()
    #expect(second == .cancelled && mode.pressState == .free)
}
