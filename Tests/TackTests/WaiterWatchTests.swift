import Darwin
import Foundation
import Synchronization
import Testing
@testable import TackCore
@testable import TackViewer

private let board = FileID(device: 41, inode: 73)
private let other = FileID(device: 41, inode: 74)

private func hold(_ id: FileID, in directory: WaitDirectory) throws -> WaitRegistration {
    guard case .registered(let registration) = try directory.register(id) else {
        throw POSIXError(.EBUSY)
    }
    return registration
}

@Test("A first visit makes no lock file. An unsafe entry is unknown, and removing it wakes the watch.",
      .timeLimit(.minutes(1)))
@MainActor
func waiterProbeFailure() async throws {
    let folder = try TemporaryFolder()
    let url = folder.url.appending(path: "wait")
    let (events, report) = AsyncStream<CommentWaiter>.makeStream()
    var next = events.makeAsyncIterator()
    let watch = WaiterWatch(board, directory: { try WaitDirectory(at: url) }) { report.yield($0) }
    defer { watch.stop() }

    let first = await next.next(isolation: MainActor.shared)
    try #require(first == .absent)
    #expect(try listing(folder.path("wait")).isEmpty)
    let name = folder.path("wait/41-73.lock")
    try #require(symlink("missing", name) == 0)
    let failure = await next.next(isolation: MainActor.shared)
    try #require(failure == .unknown)
    try #require(unlink(name) == 0)
    let recovered = await next.next(isolation: MainActor.shared)
    #expect(recovered == .absent)
}

@Test("An unrelated registration never repeats a status, and a stopped card cannot speak for its replacement",
      .timeLimit(.minutes(1)))
@MainActor
func waiterCardReplaced() async throws {
    let folder = try TemporaryFolder()
    let directory = try WaitDirectory(at: folder.url.appending(path: "wait"))
    let (events, report) = AsyncStream<CommentWaiter>.makeStream()
    var next = events.makeAsyncIterator()
    let isClosed = Mutex(false)
    let first = WaiterWatch(board, directory: { directory }) { status in
        #expect(!isClosed.withLock { $0 })
        report.yield(status)
    }
    defer { first.stop() }
    let initial = await next.next(isolation: MainActor.shared)
    try #require(initial == .absent)
    let second = try hold(other, in: directory)
    let one = try hold(board, in: directory)
    let arrived = await next.next(isolation: MainActor.shared)
    try #require(arrived == .waiting)
    try one.end()
    first.stop()
    isClosed.withLock { $0 = true }

    let replacement = WaiterWatch(other, directory: { directory }) { report.yield($0) }
    defer { replacement.stop() }
    let stillWaiting = await next.next(isolation: MainActor.shared)
    try #require(stillWaiting == .waiting)
    let again = try hold(board, in: directory)
    try second.end()
    let left = await next.next(isolation: MainActor.shared)
    #expect(left == .absent)
    #expect(directory.probe(board) == .waiting(getpid()))
    try again.end()
}

@Test("The holder exits without touching the directory. A second holder of the same file gets its own exit watch.",
      .timeLimit(.minutes(1)))
@MainActor
func waiterProcessExit() async throws {
    let folder = try TemporaryFolder()
    let directory = try WaitDirectory(at: folder.url.appending(path: "wait"))
    try hold(board, in: directory).end()
    let (events, report) = AsyncStream<CommentWaiter>.makeStream()
    var next = events.makeAsyncIterator()
    let watch = WaiterWatch(board, directory: { directory }) { report.yield($0) }
    defer { watch.stop() }
    let initial = await next.next(isolation: MainActor.shared)
    try #require(initial == .absent)

    for marker in ["first", "second"] {
        // zsystem takes a POSIX write lock. Only arrival changes the directory.
        let input = Pipe()
        let child = Process()
        child.executableURL = URL(fileURLWithPath: "/bin/zsh")
        child.currentDirectoryURL = URL(fileURLWithPath: directory.path, isDirectory: true)
        child.standardInput = input
        child.arguments = ["-f", "-c", """
            zmodload zsh/system || exit 1
            zsystem flock -t 0 -f descriptor 41-73.lock || exit 2
            /bin/mkdir "$1" || exit 3
            read -t 20 answer
            """, "waiter", marker]
        try child.run()
        defer { if child.isRunning { child.terminate() } }
        let arrived = await next.next(isolation: MainActor.shared)
        try #require(arrived == .waiting)
        #expect(directory.probe(board) == .waiting(child.processIdentifier))
        try input.fileHandleForWriting.close()
        let left = await next.next(isolation: MainActor.shared)
        try #require(left == .absent)
    }
}
