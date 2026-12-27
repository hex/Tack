import TackViewer
import Testing

@Test("Without tools the sheet button and place break at the same widths as BarFit and fitPlace")
func controlsWithoutTools() {
    // Six 32-point buttons, two dividers, percentage, insets and Comments take 343. Outside takes 16.
    func check(_ width: Double, _ button: Double?, _ stacked: Bool, _ place: Double?) {
        let fit = ControlsFit(width: width, controls: 343, tools: false, bottom: button != nil, widestShown: 147)
        #expect(fit.tools == .absent && fit.zoom == .percentage)
        #expect(fit.buttonWidth == button && fit.isStacked == stacked)
        #expect(fit.placeWidth == place)
    }
    check(454, nil, false, nil)
    check(455, nil, false, 147)
    check(454, 224, true, nil)
    check(455, 224, true, 147)
    check(561, 224, true, 147)
    check(562, 192, false, nil)
    check(593, 192, false, nil)
    check(594, 224, false, nil)
    check(689, 224, false, nil)
    check(690, 224, false, 96)
    check(793, 224, false, 199)
    check(794, 224, false, 200)
    check(795, 224, false, 200)
    // Without Comments the same break comes 71 points earlier.
    let plain = ControlsFit(width: 491, controls: 272, tools: false, bottom: true, widestShown: 147)
    #expect(!plain.isStacked && plain.buttonWidth == 192 && plain.placeWidth == nil)
}

@Test("With room for 100 comments, both tool symbols and zoom fit at 360 even under the stacked sheet button")
func controlsWithTools() {
    func fit(_ width: Double, bottom: Bool = false) -> ControlsFit {
        ControlsFit(width: width, controls: 343, tools: true, bottom: bottom, widestShown: 147)
    }
    // Symbols need 359 + 64. Hiding 46 leaves 377. One 32-point zoom menu replaces two buttons.
    for bottom in [false, true] {
        let narrow = fit(360, bottom: bottom)
        #expect(narrow.tools == .symbols && narrow.zoom == .menu && narrow.placeWidth == nil)
        #expect(narrow.isStacked == bottom)
        #expect(fit(376, bottom: bottom).zoom == .menu)
        #expect(fit(377, bottom: bottom).zoom == .buttons)
        #expect(fit(422, bottom: bottom).zoom == .buttons)
        #expect(fit(423, bottom: bottom).zoom == .percentage)
    }
    #expect(fit(518).placeWidth == nil && fit(519).placeWidth == 96)
    #expect(fit(550).tools == .symbols && fit(550).placeWidth == 127)
    #expect(fit(551).tools == .words && fit(551).placeWidth == nil)
    #expect(fit(646).placeWidth == nil && fit(647).placeWidth == 96)
    #expect(fit(751).placeWidth == 200)
    #expect(fit(625, bottom: true).isStacked && fit(625, bottom: true).placeWidth == 200)
    #expect(fit(626, bottom: true).buttonWidth == 192 && !fit(626, bottom: true).isStacked)
    #expect(fit(657, bottom: true).buttonWidth == 192 && fit(658, bottom: true).buttonWidth == 224)
    #expect(fit(753, bottom: true).placeWidth == nil && fit(754, bottom: true).placeWidth == 96)
    #expect(fit(785, bottom: true).tools == .symbols && fit(785, bottom: true).placeWidth == 127)
    #expect(fit(786, bottom: true).tools == .words && fit(786, bottom: true).placeWidth == nil)
    #expect(fit(881, bottom: true).placeWidth == nil && fit(882, bottom: true).placeWidth == 96)
    #expect(fit(987, bottom: true).placeWidth == 200)
}
