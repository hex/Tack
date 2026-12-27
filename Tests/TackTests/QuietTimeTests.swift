import TackViewer
import Testing

@Test("A window goes to new pictures 1.5 seconds after the last input at the soonest, also when the count of the Mac does not have that input yet")
func quietTime() {
    var quiet = QuietTime()
    #expect(quiet.isLongEnough(at: 100, macCount: 1.5) && !quiet.isLongEnough(at: 100, macCount: 1.4))
    // A key at 100. The Mac has the one before for up to a second more.
    quiet.gotInput(at: 100)
    #expect(!quiet.isLongEnough(at: 100.25, macCount: 1.75) && !quiet.isLongEnough(at: 101.25, macCount: 2.75))
    #expect(quiet.isLongEnough(at: 101.5, macCount: 1.5))
    // Another app was given one since.
    #expect(!quiet.isLongEnough(at: 109, macCount: 0.5))
}
