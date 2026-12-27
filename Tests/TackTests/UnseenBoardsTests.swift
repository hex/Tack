@testable import TackCore
@testable import TackViewer
import Testing

private let folder = FileID(device: 1, inode: 41)
private let other = FileID(device: 1, inode: 42)

@Test("The badge counts each board an agent showed or changed once, until the person looks at it or closes it")
func unseenBoardsCount() {
    var boards = UnseenBoards()
    let a = WindowID(), b = WindowID()
    boards.opened(a, inBackground: false)
    boards.read(Revision(7), in: folder, on: a, looking: false)
    #expect(boards.badge == nil)
    boards.opened(b, inBackground: true)
    boards.read(Revision(3), in: other, on: b, looking: false)
    #expect(boards.badge == "1")
    boards.read(Revision(8), in: folder, on: a, looking: false)
    boards.read(Revision(9), in: folder, on: a, looking: false)
    #expect(boards.badge == "2")
    boards.looked(at: a)
    boards.read(Revision(9), in: folder, on: a, looking: false)
    #expect(boards.badge == "1")
    boards.closed(b)
    boards.read(Revision(4), in: other, on: b, looking: false)
    #expect(boards.badge == nil)
    boards.broughtForward(a, inBackground: true)
    #expect(boards.badge == "1")
}

@Test("A change that comes while the person looks stays seen once they leave, and one after that counts")
func seenWhileLooking() {
    var boards = UnseenBoards()
    let window = WindowID()
    boards.opened(window, inBackground: false)
    boards.read(Revision(7), in: folder, on: window, looking: false)
    boards.read(Revision(8), in: folder, on: window, looking: true)
    boards.read(Revision(8), in: folder, on: window, looking: false)
    #expect(boards.badge == nil)
    boards.read(Revision(9), in: folder, on: window, looking: false)
    #expect(boards.badge == "1")
}

@Test("The app's own writes do not count, two in one reading neither, and an agent's beside them or after them does")
func ownWritesAreSeen() {
    var boards = UnseenBoards()
    let window = WindowID()
    boards.opened(window, inBackground: false)
    boards.read(Revision(7), in: folder, on: window, looking: false)
    boards.writes(on: window)
    boards.writes(on: window)
    boards.read(Revision(9), in: folder, on: window, looking: false)
    #expect(boards.badge == nil)
    boards.writes(on: window)
    boards.read(Revision(11), in: folder, on: window, looking: false)
    #expect(boards.badge == "1")
    boards.looked(at: window)
    boards.writes(on: window)
    boards.wroteNothing(on: window)
    boards.read(Revision(12), in: folder, on: window, looking: false)
    #expect(boards.badge == "1")
}

@Test("A batch claimed by a waiter does not count, beside the app's own Send neither, and the reply after it does")
func claimsAreNoNews() {
    var boards = UnseenBoards()
    let window = WindowID()
    boards.opened(window, inBackground: false)
    boards.read(Revision(7), in: folder, on: window, claims: [Revision(5)], looking: false)
    boards.read(Revision(8), in: folder, on: window, claims: [Revision(5), Revision(8)], looking: false)
    #expect(boards.badge == nil)
    boards.writes(on: window)
    boards.read(Revision(10), in: folder, on: window, claims: [Revision(5), Revision(8), Revision(10)], looking: false)
    #expect(boards.badge == nil)
    boards.read(Revision(11), in: folder, on: window, claims: [Revision(5), Revision(8), Revision(10)], looking: false)
    #expect(boards.badge == "1")
    boards.looked(at: window)
    // A claim and the reply after it can come in one reading.
    boards.read(Revision(13), in: folder, on: window, claims: [Revision(5), Revision(8), Revision(10), Revision(12)], looking: false)
    #expect(boards.badge == "1")
}

@Test("Another folder at the path of a board starts afresh, at a lower revision too")
func anotherFolderStartsAfresh() {
    var boards = UnseenBoards()
    let window = WindowID()
    boards.opened(window, inBackground: false)
    boards.read(Revision(7), in: folder, on: window, looking: false)
    boards.read(Revision(1), in: other, on: window, looking: false)
    #expect(boards.badge == nil)
    boards.read(Revision(2), in: other, on: window, looking: false)
    #expect(boards.badge == "1")
}
