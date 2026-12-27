import Darwin
import Foundation
import Testing
@testable import TackCore

private let firstBoard = FileID(device: 41, inode: 73)
private let secondBoard = FileID(device: 41, inode: 74)

private func entry(_ path: String) throws -> stat {
    var info = stat()
    try #require(lstat(path, &info) == 0)
    return info
}

private func registered(_ result: WaitRegistration.Result) -> WaitRegistration? {
    guard case .registered(let registration) = result else { return nil }
    return registration
}

@Test("Each board has its own private file, named by device and inode")
func privateWaitFiles() throws {
    let folder = try TemporaryFolder()
    let directory = try WaitDirectory(at: folder.url.appending(path: "wait"))
    #expect(directory.path == folder.path("wait"))
    let root = try entry(directory.path)
    #expect(root.st_uid == geteuid() && root.st_mode == (S_IFDIR | 0o700))
    #expect(directory.probe(firstBoard) == .nobody)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    let one = try #require(registered(try directory.register(firstBoard)))
    let two = try #require(registered(try directory.register(secondBoard)))
    let a = try entry(folder.path("wait/41-73.lock"))
    let b = try entry(folder.path("wait/41-74.lock"))
    #expect(a.st_uid == geteuid() && a.st_mode == (S_IFREG | 0o600))
    #expect(b.st_uid == geteuid() && b.st_mode == (S_IFREG | 0o600))
    #expect(FileID(a) != FileID(b))
    try one.end()
    #expect(directory.probe(firstBoard) == .nobody)
    #expect(directory.probe(secondBoard) == .waiting(getpid()))
    try two.end()
}

@Test("A link, a readable lock file and a shared directory refuse registration")
func unsafeWaitFiles() throws {
    let folder = try TemporaryFolder()
    let url = folder.url.appending(path: "wait")
    let directory = try WaitDirectory(at: url)
    let link = folder.path("wait/41-73.lock")
    let readable = folder.path("wait/41-74.lock")
    try #require(symlink("41-74.lock", link) == 0)
    try #require(FileManager.default.createFile(atPath: readable, contents: nil))
    try #require(chmod(readable, 0o644) == 0)
    do throws(TackError) {
        _ = try directory.register(firstBoard)
        Issue.record("Registered through a link")
    } catch { #expect(error.message == "open \(link): Too many levels of symbolic links") }
    do throws(TackError) {
        _ = try directory.register(secondBoard)
        Issue.record("Registered on a file others can read")
    } catch { #expect(error.message == "check \(readable): Permission denied") }
    #expect(directory.probe(firstBoard) == .unknown(.io(operation: "open", path: link, errno: ELOOP)))
    #expect(directory.probe(secondBoard) == .unknown(.io(operation: "check", path: readable, errno: EACCES)))
    try #require(chmod(readable, 0o600) == 0)
    try #require(Darwin.link(readable, folder.path("alias")) == 0)
    #expect(directory.probe(secondBoard) == .unknown(.io(operation: "check", path: readable, errno: EMLINK)))
    try #require(chmod(directory.path, 0o755) == 0)
    do throws(TackError) {
        _ = try WaitDirectory(at: url)
        Issue.record("Opened a directory others can read")
    } catch { #expect(error.message == "check \(folder.path("wait")): Permission denied") }
}

@Test("The same process sees its own waiter and can register again on the same inode after it ends")
func reuseWaitFile() throws {
    let folder = try TemporaryFolder()
    let url = folder.url.appending(path: "wait")
    let directory = try WaitDirectory(at: url)
    let other = try WaitDirectory(at: url)
    let one = try #require(registered(try directory.register(firstBoard)))
    let original = try entry(folder.path("wait/41-73.lock"))
    #expect(other.probe(firstBoard) == .waiting(getpid()))
    guard case .alreadyWaiting(let pid) = try other.register(firstBoard) else {
        Issue.record("A second registration took the same board")
        return
    }
    #expect(pid == getpid())
    try one.end()
    #expect(other.probe(firstBoard) == .nobody)
    let two = try #require(registered(try other.register(firstBoard)))
    try one.end()
    #expect(directory.probe(firstBoard) == .waiting(getpid()))
    try two.end()
    #expect(try FileID(entry(folder.path("wait/41-73.lock"))) == FileID(original))
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["41-73.lock"])
}
