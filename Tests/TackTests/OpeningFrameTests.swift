import Foundation
import TackViewer
import Testing

/// The visible area of a 1800 x 1169 screen under its menu bar, and where a window opens on it by itself. Y grows up.
private let area = CGRect(x: 0, y: 0, width: 1800, height: 1130)
private let centred = CGRect(x: 300, y: 165, width: 1200, height: 800)

@Test("Windows that would open on top of each other step right and down, and go on from the opposite edge past the bottom and the right one")
func windowsStep() {
    var open: [CGRect] = []
    for _ in 1...11 { open.append(openingFrame(centred, besides: open, on: [area])) }
    let origins = [
        (300, 165), (332, 133), (364, 101), (396, 69), (428, 37), (460, 5), (492, 330), (524, 298), (556, 266), (588, 234), (0, 202),
    ]
    #expect(open == origins.map { CGRect(x: $0.0, y: $0.1, width: 1200, height: 800) })
}

@Test("A window steps off the top left corner of one of another size, also half a point away, and off no other corner")
func windowsStepOffTopLeftCorners() {
    let stepped = CGRect(x: 332, y: 133, width: 1200, height: 800)
    #expect(openingFrame(centred, besides: [CGRect(x: 300, y: 465, width: 700, height: 500)], on: [area]) == stepped)
    #expect(openingFrame(centred, besides: [CGRect(x: 300, y: 165.5, width: 1200, height: 800)], on: [area]) == stepped)
    #expect(openingFrame(centred, besides: [CGRect(x: 300, y: 165, width: 700, height: 500)], on: [area]) == centred)
    #expect(openingFrame(centred, besides: [CGRect(x: 332, y: 165, width: 1200, height: 800)], on: [area]) == centred)
}

@Test("A window steps inside the visible area of the screen that shows the most of it, also one left of the main screen")
func windowsStepOnAnotherScreen() {
    let areas = [area, CGRect(x: -1920, y: 90, width: 1920, height: 960)]
    var open: [CGRect] = []
    for _ in 1...4 { open.append(openingFrame(CGRect(x: -1560, y: 170, width: 1200, height: 800), besides: open, on: areas)) }
    #expect(open == [(-1560, 170), (-1528, 138), (-1496, 106), (-1464, 250)].map { CGRect(x: $0.0, y: $0.1, width: 1200, height: 800) })
}

@Test("A window opens right of and below the last of those that stepped from its place, also when one before it closed")
func windowsStepPastTheLast() {
    func at(_ origins: (Int, Int)...) -> [CGRect] { origins.map { CGRect(x: $0.0, y: $0.1, width: 1200, height: 800) } }
    #expect(openingFrame(centred, besides: at((332, 133), (396, 69)), on: [area]) == at((428, 37))[0])
    // A board placed by hand over there is none of them, also ten points right and down.
    #expect(openingFrame(centred, besides: at((340, 100), (310, 155)), on: [area]) == centred)
}

@Test("On a screen with little room every window still gets a corner of its own while one is free")
func windowsShareASmallScreen() {
    let small = CGRect(x: 0, y: 0, width: 1264, height: 864)
    var open: [CGRect] = []
    for _ in 1...4 { open.append(openingFrame(CGRect(x: 32, y: 32, width: 1200, height: 800), besides: open, on: [small])) }
    #expect(open == [(32, 32), (64, 0), (0, 64), (32, 64)].map { CGRect(x: $0.0, y: $0.1, width: 1200, height: 800) })
}

@Test("A window opens at its own place over one that fills the screen, and still steps off others")
func windowsStayOverOneThatFillsTheScreen() {
    let corner = CGRect(x: 0, y: 530, width: 900, height: 600)
    #expect(openingFrame(corner, besides: [area], on: [area]) == corner)
    #expect(openingFrame(corner, besides: [area, corner], on: [area]) == CGRect(x: 32, y: 498, width: 900, height: 600))
}

@Test("A window with no free corner to step to opens where it would have")
func windowsWithoutRoomStay() {
    #expect(openingFrame(area, besides: [area], on: [area]) == area)
    let narrow = CGRect(x: 0, y: 0, width: 1200, height: 864)
    let taken = [64, 32, 0].map { CGRect(x: 0, y: $0, width: 1200, height: 800) }
    #expect(openingFrame(taken[0], besides: taken, on: [narrow]) == taken[0])
    #expect(openingFrame(taken[0], besides: Array(taken.dropLast()), on: [narrow]) == taken[2])
}
