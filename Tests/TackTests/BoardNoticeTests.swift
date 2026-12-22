import TackCore
import TackViewer
import Testing

@Test("The command an empty board shows quotes the board's path for a shell only when the path needs it", arguments: [
    ("/Users/alice/review.tack", "tack add /Users/alice/review.tack a.png b.png"),
    ("/Users/alice/my board.tack", "tack add '/Users/alice/my board.tack' a.png b.png"),
    ("/tmp/A B's.tack", #"tack add '/tmp/A B'\''s.tack' a.png b.png"#),
    // An accent that joins the quote before it into one character leaves the quote a quote to the shell.
    ("/tmp/A'\u{301}; ls.tack", "tack add '/tmp/A'\\''\u{301}; ls.tack' a.png b.png"),
])
func addCommandQuotesThePath(path: String, command: String) {
    #expect(addCommand(forBoardAt: path) == command)
}

@Test("A message is said as its first sentence, without the period, and the rest", arguments: [
    ("Couldn’t add the images. The disk is full. No round was added.", "Couldn’t add the images", "The disk is full. No round was added."),
    ("This temporary board is open in another copy of Tack.", "This temporary board is open in another copy of Tack", ""),
])
func messageSplitsAfterItsFirstSentence(message: String, first: String, rest: String) {
    let split = headline(of: message)
    #expect(split.first == first)
    #expect(split.rest == rest)
}

@Test("A closed problem card stays closed while the window's problems stay the same, and shows again when only the fourth of them changes")
func problemCardReturnsWhenTheFourthProblemChanges() {
    let marks = [TackError.uploadFailed(texture: "marks", reason: "the GPU lost the device")]
    let images = (1...3).map { TackError.imageNotFound(path: "/missing-\($0).png") }
    let gone = TackError.boardNotFound(path: "/review.tack")
    var notice = ProblemNotice()
    #expect(!notice.isShown)
    _ = notice.update(board: gone, marks: marks, images: Array(images.prefix(2)))
    #expect(notice.isShown)
    #expect(notice.title == "4 things can’t be shown")
    let shown = notice.lines(shown: 3)
    notice.close()
    #expect(!notice.isShown)
    _ = notice.update(board: gone, marks: marks, images: Array(images.prefix(2)))
    #expect(!notice.isShown)
    _ = notice.update(board: gone, marks: marks, images: [images[0], images[2]])
    #expect(notice.isShown)
    #expect(notice.lines(shown: 3) == shown)
    #expect(notice.lines(shown: .max).last?.contains("/missing-3.png") == true)
}

@Test("A closed problem card shows again when its problem comes back after it was gone")
func problemCardReturnsWithAProblemThatWasGone() {
    let gone = TackError.boardNotFound(path: "/review.tack")
    var notice = ProblemNotice()
    _ = notice.update(board: gone, marks: [], images: [])
    #expect(notice.title == "1 thing can’t be shown")
    notice.close()
    _ = notice.update(board: nil, marks: [], images: [])
    #expect(!notice.isShown)
    _ = notice.update(board: gone, marks: [], images: [])
    #expect(notice.isShown)
}
