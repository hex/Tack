import TackViewer
import Testing

private typealias Slots = ReadSlots<String>

@Test("A window's reads hold at most its slots: with none given back it is granted no more, while another window's read is granted at once")
func windowHoldsAtMostItsSlots() {
    var a = Slots(capacity: 64)
    a.request((1...65).map { "a\($0)" })
    #expect(a.grant().map(\.key) == (1...64).map { "a\($0)" })
    #expect(a.grant().isEmpty)
    #expect(a.held == 64)
    #expect(a.waited == 1)

    var b = Slots(capacity: 64)
    b.request(["b1"])
    #expect(b.grant().map(\.key) == ["b1"])
    #expect(b.waited == 0)

    // A read still waiting counts once, however many grant passes it waits through.
    #expect(a.grant().isEmpty)
    #expect(b.grant().isEmpty)
    #expect(a.waited == 1)
    #expect(b.waited == 0)
}

@Test("Reads are granted in the order asked as slots come back; a read not granted when asked counts as having waited, once")
func readsTakeSlotsInOrder() {
    var slots = Slots(capacity: 2)
    slots.request(["a1", "a2", "a3", "a4"])
    let first = slots.grant()
    #expect(first.map(\.key) == ["a1", "a2"])
    #expect(slots.grant().isEmpty)
    slots.release(first[0].slot)
    let third = slots.grant()
    #expect(third.map(\.key) == ["a3"])
    slots.release(first[1].slot)
    slots.release(third[0].slot)
    #expect(slots.grant().map(\.key) == ["a4"])
    #expect(slots.held == 1)
    #expect(slots.waited == 2)
}

@Test("A read withdrawn while it waits is never granted: a window withdraws the reads its board no longer shows, and all of them when it closes")
func withdrawnReadsAreNotGranted() {
    var slots = Slots(capacity: 1)
    slots.request(["a1", "a2", "a3"])
    let a1 = slots.grant()
    #expect(a1.map(\.key) == ["a1"])
    slots.withdraw { $0 == "a3" }

    slots.release(a1[0].slot)
    let a3 = slots.grant()
    #expect(a3.map(\.key) == ["a3"])
    slots.release(a3[0].slot)
    #expect(slots.grant().isEmpty)
    #expect(slots.held == 0)
}

@Test("A read withdrawn after its grant finishes as not wanted, also once its key is asked for again; the read granted since finishes as wanted, and every slot stays held until given back")
func readWithdrawnAfterItsGrantIsNotWanted() {
    var slots = Slots(capacity: 4)
    slots.request(["x", "y", "z"])
    let first = slots.grant()
    #expect(first.map(\.key) == ["x", "y", "z"])
    // While the reads run, the board stops showing x and z, then shows x again.
    slots.withdraw { $0 == "y" }
    slots.request(["x"])
    let again = slots.grant()
    #expect(again.map(\.key) == ["x"])

    #expect(slots.finish(first[0]) == false)
    #expect(slots.finish(first[2]) == false)
    #expect(slots.finish(again[0]) == true)
    #expect(slots.finish(first[1]) == true)
    #expect(slots.held == 4)
}

@Test("Giving back a slot twice stops the app: it would let one read more than the cap in; giving it back once does not")
func slotGivenBackTwiceTraps() async {
    await #expect(processExitsWith: .success) {
        var slots = ReadSlots<String>(capacity: 1)
        slots.request(["a"])
        slots.release(slots.grant()[0].slot)
    }
    await #expect(processExitsWith: .failure) {
        var slots = ReadSlots<String>(capacity: 1)
        slots.request(["a"])
        let slot = slots.grant()[0].slot
        slots.release(slot)
        slots.release(slot)
    }
}
