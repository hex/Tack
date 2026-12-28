import TackViewer
import Testing

@Test("The numbers of the sheets show once Command was held for a moment, and until it is let go")
func numbersShowWhileHeld() {
    var hold = CommandHold()
    hold.press(alone: true, at: 10)
    hold.look(at: 10.29)
    #expect(!hold.showsNumbers)
    hold.look(at: 10.3)
    #expect(hold.showsNumbers)
    // Keys that go to sheets leave them, and so does a click on a tab.
    hold.key(goesToSheet: true)
    hold.click()
    #expect(hold.showsNumbers)
    hold.letGo()
    #expect(!hold.showsNumbers)
    // What was to look at the first press does not show them early for a second one.
    hold.press(alone: true, at: 11)
    hold.letGo()
    hold.press(alone: true, at: 11.25)
    hold.look(at: 11.375)
    #expect(!hold.showsNumbers)
    hold.key(goesToSheet: true)
    hold.look(at: 11.75)
    #expect(hold.showsNumbers)
}

@Test("Command used for something else shows no numbers, or takes them away, until it is let go")
func numbersGoWithAnotherUseOfCommand() {
    /// Whether the numbers show at last when `use` comes before they would, and when it comes after.
    func shows(after use: (inout CommandHold) -> Void) -> [Bool] {
        [true, false].map { isEarly in
            var hold = CommandHold()
            hold.press(alone: true, at: 10)
            if isEarly { use(&hold) }
            hold.look(at: 10.5)
            if !isEarly { use(&hold) }
            // Another modifier let go again is no new press of Command.
            hold.press(alone: true, at: 11)
            hold.look(at: 12)
            return hold.showsNumbers
        }
    }
    #expect(shows { $0.key(goesToSheet: false) } == [false, false])
    #expect(shows { $0.press(alone: false, at: 10.125) } == [false, false])
    // A click on the board picks one more picture. One on a tab, once its number shows, leaves the others.
    #expect(shows { $0.click() } == [false, true])
    // Down with Shift first, or with the button of the mouse.
    var hold = CommandHold()
    hold.press(alone: false, at: 10)
    hold.press(alone: true, at: 11)
    hold.look(at: 12)
    #expect(!hold.showsNumbers)
    // A key without Command before, as in another window, uses up nothing.
    hold.letGo()
    hold.key(goesToSheet: false)
    hold.press(alone: true, at: 13)
    hold.look(at: 14)
    #expect(hold.showsNumbers)
}
