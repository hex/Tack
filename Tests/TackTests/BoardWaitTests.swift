import Darwin
import Foundation
import Testing
@testable import TackCore

private struct WaitFixture {
    let folder: TemporaryFolder
    let parent: String
    let board: URL

    init() throws {
        folder = try TemporaryFolder()
        parent = folder.path("review")
        board = URL(filePath: parent + "/A.tack", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: board, withIntermediateDirectories: true)
        try Data("first".utf8).write(to: board.appending(path: "board.json"))
    }

    func move(_ from: String, to path: String) throws(TackError) {
        guard rename(from, path) == 0 else { throw .io(operation: "rename", path: from, errno: errno) }
    }
}

@Test("A rename over board.json during the first look wakes the next look before the deadline")
func boardWaitPublication() throws {
    let fixture = try WaitFixture()
    let staged = fixture.board.appending(path: "new")
    try Data("second".utf8).write(to: staged)
    let manifest = fixture.board.appending(path: "board.json").filePath
    var first = true
    let deadline = ContinuousClock.now + .seconds(5)
    let found = try BoardWait.run(at: fixture.board, until: deadline) { root, _, last throws(TackError) -> Data? in
        let bytes = try readFile("board.json", in: root, path: manifest)
        if first {
            first = false
            #expect(bytes == Data("first".utf8))
            try fixture.move(staged.filePath, to: manifest)
            return nil
        }
        #expect(!last)
        return bytes
    }
    #expect(found == Data("second".utf8))
}

@Test("Work found by the last look at the deadline counts")
func boardWaitDeadline() throws {
    let fixture = try WaitFixture()
    let deadline = ContinuousClock.now + .seconds(1)
    var looked = false
    let found = try BoardWait.run(at: fixture.board, until: deadline) { _, _, last throws(TackError) -> Int? in
        if !last {
            looked = true
            return nil
        }
        #expect(ContinuousClock.now >= deadline)
        return 17
    }
    #expect(looked && found == 17)
}

@Test("Replacing a board with identical bytes or moving just its parent ends the wait", arguments: [false, true])
func boardWaitLosesPath(moveParent: Bool) throws {
    let fixture = try WaitFixture()
    let path = fixture.board.filePath
    let replacement = fixture.folder.path("replacement.tack")
    if !moveParent { try FileManager.default.copyItem(atPath: path, toPath: replacement) }
    let deadline = ContinuousClock.now + .seconds(5)
    var calls = 0
    #expect(throws: TackError.boardNotFound(path: path)) {
        try BoardWait.run(at: fixture.board, until: deadline) { _, _, _ throws(TackError) -> Int? in
            calls += 1
            if moveParent {
                try fixture.move(fixture.parent, to: fixture.folder.path("moved"))
            } else {
                try fixture.move(path, to: fixture.folder.path("old.tack"))
                try fixture.move(replacement, to: path)
            }
            return nil
        }
    }
    #expect(calls == 1)
    #expect(ContinuousClock.now < deadline)
}

@Test("A zero timeout looks once and returns when there is nothing to take")
func boardWaitZero() throws {
    let fixture = try WaitFixture()
    var looks: [Bool] = []
    let found = try BoardWait.run(at: fixture.board, until: ContinuousClock.now) { _, _, last throws(TackError) -> Int? in
        looks.append(last)
        return nil
    }
    #expect(found == nil && looks == [true])
}
