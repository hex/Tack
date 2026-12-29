import TackViewer
import Testing

/// 112 for the tabs and 32 for their plus.
private let tabsRoom = 144.0

@Test("Beside the tabs the name has what 40 to drag by, the tabs and their plus leave it, up to 280, and under 56 it goes away")
func nameBesideTabs() {
    func check(
        _ width: Double, after buttonsEnd: Double = 80, natural: Double = 500, _ name: Double?, tabsAt start: Double,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let fit = TitleRowFit(width: width, buttonsEnd: buttonsEnd, name: natural, tabs: tabsRoom)
        #expect(fit.nameWidth == name && fit.tabsStart == start, "\(fit)", sourceLocation: sourceLocation)
    }
    // 12 before the name and 8 after it, 144 and 40: the name has the width less 284 after 80, and less 276 after 72.
    check(360, 76, tabsAt: 176)
    check(360, after: 72, 84, tabsAt: 176)
    check(563, 279, tabsAt: 379)
    check(564, 280, tabsAt: 380)
    check(565, 280, tabsAt: 380)
    check(340, 56, tabsAt: 156)
    check(339, nil, tabsAt: 100)
    check(332, after: 72, 56, tabsAt: 148)
    check(331, after: 72, nil, tabsAt: 92)
    // One that needs less is as wide as it needs, and whole it stays under 56 too.
    check(403, natural: 120, 119, tabsAt: 219)
    check(404, natural: 120, 120, tabsAt: 220)
    check(405, natural: 120, 120, tabsAt: 220)
    check(324, natural: 40, 40, tabsAt: 140)
    check(323, natural: 40, nil, tabsAt: 100)
}

@Test("With the tabs elsewhere the name has all but the 40 to drag by, and a row without a name has its tabs 20 after the window buttons")
func nameOrTabsAlone() {
    // 12 before the name and 40 after it: the width less 124 after 72.
    for (width, name) in [(403, 279), (404, 280), (405, 280), (360, 236), (180, 56), (179, nil)] as [(Double, Double?)] {
        let fit = TitleRowFit(width: width, buttonsEnd: 72, name: 500, tabs: nil)
        #expect(fit.nameWidth == name && fit.nameStart == 84, "\(width)")
    }
    for (buttonsEnd, start) in [(72, 92), (80, 100)] as [(Double, Double)] {
        let fit = TitleRowFit(width: 1200, buttonsEnd: buttonsEnd, name: nil, tabs: tabsRoom)
        #expect(fit.nameWidth == nil && fit.tabsStart == start)
    }
}
