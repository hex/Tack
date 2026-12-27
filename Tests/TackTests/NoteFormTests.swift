import TackCore
import TackViewer
import Testing

private let picture = SceneSize(width: 200, height: 100)
private let room = SceneSize(width: 900, height: 900)
private let start = MarkPoint(x: 0, y: 0)!

@Test("A note exactly at the edge fits. One pixel over needs an explicit move, and extra lines need more room")
@MainActor
func noteAtFarEdge() throws {
    let panel = PanelID.generate()
    var form = NoteForm(press: MarkPoint(x: 97, y: 4)!, panel: panel, space: picture)
    form.setText("A", for: .note)
    let preview = try form.preview()
    #expect(preview?.box == SceneSize(width: 104, height: 96))
    do throws(NoteFormError) {
        _ = try form.apply()
        Issue.record("Moved without permission")
    } catch {
        #expect(error.field == .originX)
        let offered = try #require(error.suggestion)
        #expect(offered == ScenePoint(x: 96, y: 4))
        #expect(form.text(for: .originX) == "97")
        form.setOrigin(offered)
    }
    let accepted = try form.apply()
    #expect(accepted?.at == MarkPoint(x: 96, y: 4))
    #expect(form.panel == panel)
    for (words, height) in [("A\nB", 152.0), ("A\n\nB", 208.0)] {
        form.setText(words, for: .note)
        let taller = try form.preview()
        #expect(taller?.box == SceneSize(width: 104, height: height))
        do throws(NoteFormError) {
            _ = try form.apply()
            Issue.record("Accepted a note taller than the picture")
        } catch {
            #expect(error.suggestion == nil)
            #expect(error.field == .size)
        }
    }
}

@Test("A left drag fixes the width. A click follows the longest line and size until Width is typed")
@MainActor
func noteWidthsWhileTyping() throws {
    let press = MarkPoint(x: 150, y: 30)!
    var fixed = NoteForm(press: press, to: MarkPoint(x: 90, y: 70)!, panel: nil, space: room)
    var automatic = NoteForm(press: press, panel: nil, space: room)
    for (words, width) in [("A", "104"), ("AB\nC", "128")] {
        fixed.setText(words, for: .note)
        automatic.setText(words, for: .note)
        #expect(fixed.text(for: .width) == "60")
        #expect(automatic.text(for: .width) == width)
    }
    let dragged = try fixed.apply()
    #expect(dragged?.at == MarkPoint(x: 90, y: 30))
    automatic.setText("20", for: .size)
    #expect(automatic.text(for: .width) == "64")
    automatic.setText("60,5", for: .width)
    automatic.setText("ABC", for: .note)
    let typed = try automatic.apply()
    #expect(typed?.width.value == 60.5)
}

@Test("Note text keeps its spaces and blank lines. Clearing a saved note needs Delete")
@MainActor
func noteTextAndBlankSubmission() throws {
    var form = NoteForm(press: start, panel: nil, space: room)
    form.setText(" \n ", for: .note)
    let blank = try form.apply()
    #expect(blank == nil)
    let words = "  a\n\n b "
    form.setText(words, for: .note)
    let result = try form.apply()
    let note = try #require(result)
    #expect(note.text.rawValue.utf8.elementsEqual(words.utf8))
    var edit = NoteForm(note: note, panel: nil, space: room)
    edit.setText("A", for: .note)
    #expect(edit.text(for: .width) == "152")
    edit.setText(" \n", for: .note)
    do throws(NoteFormError) {
        _ = try edit.apply()
        Issue.record("Cleared the saved note")
    } catch {
        #expect(error.field == .note)
        #expect(error.message == "Type a note or use Delete in Select.")
    }
}

@Test("Moving and recolouring a note keep its measurement. A new note inherits only size and colours")
@MainActor
func noteMeasurementAndStyle() throws {
    var style = NoteStyle()
    var form = NoteForm(press: start, panel: nil, space: room, style: style)
    #expect(form.fields.map(\.name) == ["Origin X", "Origin Y", "Width", "Size", "Text Colour", "Fill"])
    form.setText("A", for: .note)
    form.setText("20", for: .size)
    form.setText("80", for: .width)
    let first = try form.preview()
    #expect(first?.box == SceneSize(width: 80, height: 48))
    form.setText("ABCDEF", for: .textColour)
    form.setText("#010203", for: .fill)
    form.setText(" +1,5 ", for: .originX)
    let moved = try form.preview()
    #expect(moved?.box == first?.box)
    let result = try form.apply()
    let made = try #require(result)
    #expect(made.at.x == 1.5)
    #expect(style.size.value == 40)
    style.created(made)
    var fresh = NoteForm(press: start, panel: nil, space: room, style: style)
    #expect(fresh.text(for: .note).isEmpty)
    #expect(fresh.text(for: .originX) == "0")
    #expect(fresh.text(for: .textColour) == "#abcdef")
    #expect(fresh.text(for: .fill) == "#010203")
    fresh.setText("A", for: .note)
    #expect(fresh.text(for: .width) == "52")
}

@Test("A bad size leaves automatic width unresolved and keeps focus on Size")
@MainActor
func invalidNoteSize() throws {
    var form = NoteForm(press: start, panel: nil, space: picture)
    form.setText("A", for: .note)
    form.setText("4e1", for: .size)
    do throws(NoteFormError) {
        _ = try form.apply()
        Issue.record("Accepted an exponent")
    } catch {
        #expect(error.field == .size)
        #expect(form.text(for: .size) == "4e1")
    }
    form.setText("40", for: .size)
    let note = try form.apply()
    #expect(note?.width.value == 104)
}
