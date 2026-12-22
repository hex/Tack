import TackViewer
import Testing

@Test("The controls name a panel by its label, or by its number when it has none, which its place then leaves out")
func panelPlaceWords() {
    let labelled = PanelPlace(label: "B Noon", position: 1, total: 6)
    #expect(labelled.name == "B Noon")
    #expect(labelled.count == "2 of 6")
    let unlabelled = PanelPlace(label: nil, position: 1, total: 6)
    #expect(unlabelled.name == "Panel 2")
    #expect(unlabelled.count == "of 6")
}

@Test("The controls hide 2.5 s after the last use, but not under the pointer, with the focus inside them or with VoiceOver on")
func controlsHideAtRest() {
    func at(_ seconds: Double) -> MediaTime { MediaTime(seconds: seconds) }
    var rest = ControlsRest(usedAt: at(100))
    #expect(rest.wait(at: at(102.499), hovered: false, focused: false, voiceOver: false) != nil)
    #expect(rest.wait(at: at(102.5), hovered: false, focused: false, voiceOver: false) == nil)
    #expect(rest.wait(at: at(102.5), hovered: true, focused: false, voiceOver: false) == 2.5)
    #expect(rest.wait(at: at(102.5), hovered: false, focused: true, voiceOver: false) == 2.5)
    #expect(rest.wait(at: at(102.5), hovered: false, focused: false, voiceOver: true) == 2.5)

    // Used again 2 s in: half a second of the first wait is left, and 2 s of the second.
    rest.use(at: at(102))
    #expect(rest.wait(at: at(102.5), hovered: false, focused: false, voiceOver: false) == 2)
    #expect(rest.wait(at: at(104.5), hovered: false, focused: false, voiceOver: false) == nil)
}
