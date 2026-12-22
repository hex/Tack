import Foundation
@testable import TackCore
import Synchronization
import Testing

private let processCount = 12
/// Panels on the board before the race. A larger board.json takes longer to read and write, which
/// widens the window in which two unguarded writers overlap.
private let seedPanels = 400

/// Separate tack processes add to one board at once. Every add must land as its own round with
/// its own revision.
@Test("Parallel adds from separate processes all land: one round and one revision each")
func parallelAddsAllLand() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    try writeImage(folder.path("shared.png"), width: 9, height: 9, shade: 7)
    for index in 0..<processCount {
        try writeImage(folder.path("own-\(index).png"), width: 9, height: 9, shade: 20 + index)
    }

    let seeded = try tack(["add", "b.tack"] + Array(repeating: "shared.png", count: seedPanels), in: folder)
    #expect(seeded.status == 0, "the seed add's stderr: \(seeded.stderr)")
    // As a board made before thumbnail files: the race's adds write the shared image's file too.
    try FileManager.default.removeItem(atPath: folder.path("b.tack/thumbnails"))

    // Started from parallel threads so the processes overlap as much as the machine allows.
    let started = Mutex<[Int: Result<RunningCommand, any Error>]>([:])
    DispatchQueue.concurrentPerform(iterations: processCount) { index in
        let command = Result {
            try startTack(["add", "b.tack", "-c", "2", "shared.png=Shared \(index)", "own-\(index).png=Own \(index)"], in: folder)
        }
        started.withLock { $0[index] = command }
    }
    let running = try started.withLock { commands in try (0..<processCount).map { try #require(commands[$0]).get() } }
    let results = try running.map { try $0.finish() }

    #expect(results.map(\.status) == Array(repeating: 0, count: processCount))
    #expect(results.map(\.stderr) == Array(repeating: "", count: processCount))
    let reported = try results.map { try $0.output(AddOutput.self).revision }
    #expect(reported.sorted() == Array(2...UInt64(processCount + 1)))

    let listed = try tack("list", "b.tack", in: folder).output(ListOutput.self)
    #expect(listed.revision == UInt64(processCount + 1))
    #expect(listed.rounds.count == processCount + 1)
    #expect(listed.rounds.flatMap(\.panels).count == seedPanels + 2 * processCount)
    #expect(Set(listed.rounds.dropFirst().map { $0.panels.map(\.label) }) == Set((0..<processCount).map { ["Shared \($0)", "Own \($0)"] }))
    #expect(try listing(folder.path("b.tack/images")).count == processCount + 1)

    // Every add wrote the thumbnail files it found missing: none failed, each image has one valid
    // file, and no temporary file is left.
    #expect(results.filter { $0.stdout.contains("thumbnailFailures") }.map(\.stdout) == [])
    let stored = try listing(folder.path("b.tack/images"))
    let thumbnails: [String] = stored.map { $0.replacingOccurrences(of: ".png", with: ".rgba") }.sorted()
    #expect(try listing(folder.path("b.tack/thumbnails/v1")).sorted() == thumbnails)
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let invalid = try board.read().rounds.flatMap(\.panels).filter { !board.hasValidThumbnail(of: $0.image, size: $0.size) }
    #expect(invalid.map(\.label) == [])
}

private let copiesPerAdd = 400

/// Separate tack processes each add many copies of one image to a board of their own at once, so
/// many processes read images at the same moment. Every add must take every copy.
@Test("Parallel adds of many copies of one image, from separate processes to boards of their own, all succeed")
func parallelAddsToSeparateBoardsAllSucceed() throws {
    let folder = try TemporaryFolder()
    try writeImage(folder.path("shared.png"), width: 9, height: 9, shade: 7)
    for index in 0..<processCount {
        try #require(try tack("new", "b\(index).tack", in: folder).status == 0)
    }

    let started = Mutex<[Int: Result<RunningCommand, any Error>]>([:])
    DispatchQueue.concurrentPerform(iterations: processCount) { index in
        let command = Result {
            try startTack(["add", "b\(index).tack"] + Array(repeating: "shared.png", count: copiesPerAdd), in: folder)
        }
        started.withLock { $0[index] = command }
    }
    let running = try started.withLock { commands in try (0..<processCount).map { try #require(commands[$0]).get() } }
    let results = try running.map { try $0.finish() }

    #expect(results.map(\.stderr) == Array(repeating: "", count: processCount))
    #expect(results.map(\.status) == Array(repeating: 0, count: processCount))
    for index in 0..<processCount {
        let listed = try tack("list", "b\(index).tack", in: folder).output(ListOutput.self)
        #expect(listed.revision == 1)
        #expect(listed.rounds.map(\.panels.count) == [copiesPerAdd])
    }
}

private let simultaneousWriters = 8

/// Adds overlap little in their sweeps, each committing under the lock in turn, so this starts the
/// writers itself: all at once, on the same images, on a board without thumbnail files.
@Test("Writers of the same thumbnail files at once all succeed: each image ends with one valid file and no temporary file is left")
func simultaneousThumbnailWritersAllSucceed() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    // The large image takes long enough to reduce that the writers overlap on it.
    try writeImage(folder.path("large.png"), width: 3000, height: 2000, shade: 40)
    try writeImage(folder.path("small.png"), width: 30, height: 20, shade: 41)
    #expect(try tack("add", "b.tack", "large.png", "small.png", in: folder).status == 0)
    try FileManager.default.removeItem(atPath: folder.path("b.tack/thumbnails"))
    let board = try BoardFolder.open(at: folder.url.appending(path: "b.tack"))
    let panels = try board.read().rounds.flatMap(\.panels)
    let images = panels.map { (ref: $0.image, size: $0.size) }

    let go = DispatchSemaphore(value: 0)
    let done = DispatchGroup()
    let failures = Mutex<[String]>([])
    for _ in 0..<simultaneousWriters {
        done.enter()
        Thread.detachNewThread {
            go.wait()
            let written = board.writeThumbnails(images)
            failures.withLock { $0 += written.map { "\($0.image.path): \($0.error.message)" } }
            done.leave()
        }
    }
    for _ in 0..<simultaneousWriters { go.signal() }
    done.wait()

    #expect(failures.withLock { $0 } == [])
    let thumbnails: [String] = try listing(folder.path("b.tack/images")).map { $0.replacingOccurrences(of: ".png", with: ".rgba") }.sorted()
    #expect(try listing(folder.path("b.tack/thumbnails/v1")).sorted() == thumbnails)
    #expect(panels.filter { !board.hasValidThumbnail(of: $0.image, size: $0.size) }.map(\.label) == [])
}

private let addsPerBatch = 6

/// Holds a board's write lock on its own thread until `release` is signalled.
private final class LockHolder: Sendable {
    let acquired = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    let failure = Mutex<TackError?>(nil)

    init(_ board: BoardFolder) {
        Thread.detachNewThread { [self] in
            do throws(TackError) {
                try board.withExclusiveLock { () throws(TackError) in
                    acquired.signal()
                    _ = release.wait(timeout: .now() + 120)
                }
            } catch {
                failure.withLock { $0 = error }
            }
            finished.signal()
        }
    }
}

/// Waits until `images` holds `count` files. An add stores its images before it takes the lock,
/// so after this every add has reached the lock or passed it.
private func waitForStoredImages(_ count: Int, in images: String) throws {
    let deadline = ContinuousClock.now + .seconds(60)
    while case let stored = try listing(images).count, stored < count {
        try #require(ContinuousClock.now < deadline, "adds stored \(stored) of \(count) images")
        usleep(10_000)
    }
    // Time for the last add to go from storing its image to waiting on the lock.
    usleep(300_000)
}

/// While one writer holds the lock, deleting or replacing files in the board folder must not let a
/// second writer in: every add waits, and after the release every add lands as its own round.
@Test("Deleting or replacing files in the board folder does not break the write lock")
func tamperingDoesNotBreakTheLock() throws {
    let folder = try TemporaryFolder()
    #expect(try tack("new", "b.tack", in: folder).status == 0)
    for index in 0..<(2 * addsPerBatch) {
        try writeImage(folder.path("image-\(index).png"), width: 4, height: 4, shade: 30 + index)
    }
    let boardPath = folder.path("b.tack")
    let boardFile = folder.path("b.tack/board.json")
    let board = try BoardFolder.open(at: URL(fileURLWithPath: boardPath))
    let boardBefore = try fileBytes(boardFile)

    let first = LockHolder(board)
    #expect(first.acquired.wait(timeout: .now() + 10) == .success)
    var running = try (0..<addsPerBatch).map { index in
        try startTack(["add", "b.tack", "image-\(index).png=Add \(index)"], in: folder)
    }
    try waitForStoredImages(addsPerBatch, in: folder.path("b.tack/images"))
    #expect(try fileBytes(boardFile) == boardBefore, "an add wrote board.json while the lock was held")

    // Delete everything in the board folder but board.json and images/, and replace board.json
    // with a copy of itself under a new inode.
    for name in try listing(boardPath) where name != "board.json" && name != "images" {
        try FileManager.default.removeItem(atPath: folder.path("b.tack/\(name)"))
    }
    let copy = folder.path("b.tack/.board.json.copy")
    try boardBefore.write(to: URL(fileURLWithPath: copy))
    #expect(rename(copy, boardFile) == 0)

    let second = LockHolder(board)
    #expect(second.acquired.wait(timeout: .now() + 1) == .timedOut, "a second writer took the lock while the first held it")
    running += try (addsPerBatch..<(2 * addsPerBatch)).map { index in
        try startTack(["add", "b.tack", "image-\(index).png=Add \(index)"], in: folder)
    }
    try waitForStoredImages(2 * addsPerBatch, in: folder.path("b.tack/images"))
    #expect(try fileBytes(boardFile) == boardBefore, "an add wrote board.json while the lock was held")

    first.release.signal()
    second.release.signal()
    #expect(first.finished.wait(timeout: .now() + 60) == .success)
    #expect(second.finished.wait(timeout: .now() + 60) == .success)
    #expect(first.failure.withLock { $0 } == nil)
    #expect(second.failure.withLock { $0 } == nil)
    let results = try running.map { try $0.finish() }

    #expect(results.map(\.status) == Array(repeating: 0, count: 2 * addsPerBatch))
    #expect(results.map(\.stderr) == Array(repeating: "", count: 2 * addsPerBatch))
    #expect(try results.map { try $0.output(AddOutput.self).revision }.sorted() == Array(1...UInt64(2 * addsPerBatch)))
    let listed = try tack("list", "b.tack", in: folder).output(ListOutput.self)
    #expect(listed.revision == UInt64(2 * addsPerBatch))
    #expect(listed.rounds.count == 2 * addsPerBatch)
    #expect(Set(listed.rounds.flatMap(\.panels).map(\.label)) == Set((0..<(2 * addsPerBatch)).map { Optional("Add \($0)") }))
}

/// Waits until `images` holds a stored image: a name without a leading dot, which an add gives a
/// copy only after checking it. The add takes the lock next.
private func waitForStoredImage(in images: String) throws {
    let deadline = ContinuousClock.now + .seconds(60)
    while try !listing(images).contains(where: { !$0.hasPrefix(".") }) {
        try #require(ContinuousClock.now < deadline, "the add stored no image")
        usleep(10_000)
    }
    // Time for the add to go from storing its image to waiting on the lock.
    usleep(300_000)
}

/// Everything under `folder` by relative path: the bytes of a regular file, nil for a folder.
private func contents(of folder: String) throws -> [String: Data?] {
    var contents: [String: Data?] = [:]
    for relative in try FileManager.default.subpathsOfDirectory(atPath: folder) {
        let path = "\(folder)/\(relative)"
        let type = try FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType
        contents[relative] = type == .typeRegular ? try fileBytes(path) : Data?.none
    }
    return contents
}

/// Makes a.png, the image the add under test imports; the empty board A.tack; and a board named
/// `other`, whatever its extension, holding one round of an image of its own with its thumbnail file.
private func makeBoardsForAMovedAdd(other: String, in folder: TemporaryFolder) throws {
    try writeImage(folder.path("a.png"), width: 8, height: 8, shade: 1)
    try writeImage(folder.path("seed.png"), width: 6, height: 6, shade: 2)
    try #require(try tack("new", "A.tack", in: folder).status == 0)
    try #require(try tack("new", "seeded.tack", in: folder).status == 0)
    try #require(try tack("add", "seeded.tack", "seed.png", in: folder).status == 0)
    try FileManager.default.moveItem(atPath: folder.path("seeded.tack"), toPath: folder.path(other))
}

/// Runs `tack add <board> a.png` while another writer holds the lock of the folder at A.tack, and
/// runs `change` once the add has stored its image and before the lock is released.
private func addWhileLocked(
    _ board: String, in folder: TemporaryFolder, change: () throws -> Void
) throws -> CommandResult {
    let holder = LockHolder(try BoardFolder.open(at: URL(fileURLWithPath: folder.path("A.tack"))))
    let acquired = holder.acquired.wait(timeout: .now() + 10)
    var running: RunningCommand?
    let changed = Result {
        try #require(acquired == .success)
        running = try startTack(["add", board, "a.png"], in: folder)
        try waitForStoredImage(in: folder.path("A.tack/images"))
        try change()
    }
    holder.release.signal()
    #expect(holder.finished.wait(timeout: .now() + 60) == .success)
    #expect(holder.failure.withLock { $0 } == nil)
    let result = try running.map { try $0.finish() }
    try changed.get()
    return try #require(result)
}

/// Expects the board at `path`, empty before, to hold the whole add of a.png: its round in
/// board.json, its stored image and its thumbnail file.
private func expectTheAddLanded(in path: String, of folder: TemporaryFolder) throws {
    let board = try BoardFolder.open(at: URL(fileURLWithPath: folder.path(path)))
    let read = try board.read()
    #expect(read.revision == Revision(1))
    #expect(read.rounds.map(\.panels.count) == [1])
    let panel = try #require(read.rounds.first?.panels.first)
    #expect(try listing(folder.path("\(path)/images")) == ["\(panel.image.digest.rawValue).png"])
    #expect(try fileBytes(board.path(of: panel.image)) == fileBytes(folder.path("a.png")))
    #expect(try listing(folder.path("\(path)/thumbnails/v1")) == ["\(panel.image.digest.rawValue).rgba"])
    #expect(board.hasValidThumbnail(of: panel.image, size: panel.size))
}

@Test("An add through a link lands whole in the board the link led to when it started, and leaves alone the folder the link is switched to while it waits for the lock")
func addLandsWhereItsLinkLedWhenItStarted() throws {
    let folder = try TemporaryFolder()
    try makeBoardsForAMovedAdd(other: "B.board", in: folder)
    try #require(symlink("A.tack", folder.path("x.tack")) == 0)
    let otherBefore = try contents(of: folder.path("B.board"))

    let result = try addWhileLocked("x.tack", in: folder) {
        // Renaming a link over x.tack switches it in one step.
        try #require(symlink("B.board", folder.path("next")) == 0)
        try #require(rename(folder.path("next"), folder.path("x.tack")) == 0)
    }

    #expect(result.status == 0)
    #expect(result.stderr == "")
    #expect(!result.stdout.contains("thumbnailFailures"))
    #expect(try result.output(AddOutput.self).board == folder.path("x.tack"))
    #expect(try contents(of: folder.path("B.board")) == otherBefore)
    try expectTheAddLanded(in: "A.tack", of: folder)
}

@Test("An add lands whole in the board folder it started on when that folder is renamed and another put at its path while it waits for the lock, and leaves the other alone")
func addLandsInTheFolderItStartedOnWhenThatIsRenamed() throws {
    let folder = try TemporaryFolder()
    try makeBoardsForAMovedAdd(other: "B.tack", in: folder)
    let otherBefore = try contents(of: folder.path("B.tack"))

    let result = try addWhileLocked("A.tack", in: folder) {
        try #require(rename(folder.path("A.tack"), folder.path("A2.tack")) == 0)
        try #require(rename(folder.path("B.tack"), folder.path("A.tack")) == 0)
    }

    #expect(result.status == 0)
    #expect(result.stderr == "")
    #expect(!result.stdout.contains("thumbnailFailures"))
    #expect(try result.output(AddOutput.self).board == folder.path("A.tack"))
    #expect(try contents(of: folder.path("A.tack")) == otherBefore)
    try expectTheAddLanded(in: "A2.tack", of: folder)
}

@Test("An add to a board opened through a link, when the link has since been switched to a folder whose real name does not end in .tack, is refused with board-name and writes to neither folder")
func addRefusesTheFolderItsLinkWasSwitchedTo() throws {
    let folder = try TemporaryFolder()
    try makeBoardsForAMovedAdd(other: "old.board", in: folder)
    try #require(symlink("A.tack", folder.path("x.tack")) == 0)
    let board = try BoardFolder.open(at: URL(fileURLWithPath: folder.path("x.tack")))
    let firstBefore = try contents(of: folder.path("A.tack"))
    let otherBefore = try contents(of: folder.path("old.board"))

    try #require(unlink(folder.path("x.tack")) == 0)
    try #require(symlink("old.board", folder.path("x.tack")) == 0)
    let request = ImportRequest(source: URL(fileURLWithPath: folder.path("a.png")), label: nil)
    #expect(throws: TackError.boardNameWithoutExtension(path: folder.path("old.board"))) {
        try board.addRound([request], columns: ColumnCount(1)!)
    }

    #expect(try contents(of: folder.path("A.tack")) == firstBefore)
    #expect(try contents(of: folder.path("old.board")) == otherBefore)
}
