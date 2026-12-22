import TackCore
import TackViewer
import Testing

private func at(_ seconds: Double) -> MediaTime {
    MediaTime(seconds: seconds)
}

@Test("An image fades in over its placeholder once, evenly over the time given, and shows at once however it is drawn after")
func fadesOncePerPanel() {
    var fades = ImageFades()
    let panel = PanelID.generate()
    fades.drewPlaceholder(of: panel)
    #expect(!fades.isRunning(at: at(0)))
    #expect(fades.opacity(of: panel, at: at(0), duration: 0.2) == 0)
    #expect(fades.isRunning(at: at(0)))
    #expect(fades.opacity(of: panel, at: at(0.1), duration: 0.2) == 0.5)
    #expect(fades.isRunning(at: at(0.1)))
    #expect(fades.opacity(of: panel, at: at(0.2), duration: 0.2) == 1)
    #expect(!fades.isRunning(at: at(0.2)))

    // Its texture went, the placeholder was drawn again, and another texture came.
    fades.drewPlaceholder(of: panel)
    #expect(fades.opacity(of: panel, at: at(5), duration: 0.2) == 1)
    #expect(!fades.isRunning(at: at(5)))

    // A second image that comes halfway through the first one's fade has a fade of its own.
    var two = ImageFades()
    let later = PanelID.generate()
    two.drewPlaceholder(of: panel)
    two.drewPlaceholder(of: later)
    #expect(two.opacity(of: panel, at: at(0), duration: 0.2) == 0)
    #expect(two.opacity(of: panel, at: at(0.1), duration: 0.2) == 0.5)
    #expect(two.opacity(of: later, at: at(0.1), duration: 0.2) == 0)
    #expect(two.opacity(of: panel, at: at(0.2), duration: 0.2) == 1)
    #expect(two.opacity(of: later, at: at(0.2), duration: 0.2) == 0.5)
    #expect(two.isRunning(at: at(0.29)))
    #expect(!two.isRunning(at: at(0.31)))
}

@Test("An image ready before its panel was first drawn does not fade, then or later")
func readyImageDoesNotFade() {
    var fades = ImageFades()
    let panel = PanelID.generate()
    #expect(fades.opacity(of: panel, at: at(0), duration: 0.2) == 1)
    fades.drewPlaceholder(of: panel)
    #expect(fades.opacity(of: panel, at: at(1), duration: 0.2) == 1)
    #expect(!fades.isRunning(at: at(1)))
}
