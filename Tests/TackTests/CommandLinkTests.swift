import Darwin
import Foundation
import Synchronization
@testable import TackCore
import Testing

/// The bytes of the link at `path`, exactly as stored, or nil when no link is there.
private func linkBytes(_ path: String) -> [UInt8]? {
    var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
    let count = readlink(path, &buffer, buffer.count - 1)
    guard count >= 0 else { return nil }
    return buffer[0..<count].map { UInt8(bitPattern: $0) }
}

/// The device and inode of the entry at `path`, links not followed.
private func entryIdentity(_ path: String) throws -> [UInt64] {
    var info = stat()
    try #require(lstat(path, &info) == 0, "lstat \(path)")
    return [UInt64(info.st_dev), UInt64(info.st_ino)]
}

/// A disposable home with no .local, and the command link from it to the built tack command.
private func freshHome(helper: String = productPath("tack")) throws -> (home: TemporaryFolder, link: CommandLink) {
    let home = try TemporaryFolder()
    return (home, CommandLink(home: home.url, helper: URL(filePath: helper)))
}

/// The plan for `link` that would do `work`, as its preflight gives it.
private func plan(_ work: LinkPlan.Work, for link: CommandLink) -> LinkPlan {
    LinkPlan(link: link.link.filePath, helper: link.helper.filePath, work: work)
}

/// A plan for `link`, confirmed before the refusal under test: what refuses is not the plan's work.
private func anyPlan(for link: CommandLink) -> LinkPlan {
    plan(.create(folders: []), for: link)
}

/// Makes the folders from `home` to the link's folder.
private func makeBin(in home: TemporaryFolder) throws {
    try FileManager.default.createDirectory(atPath: home.path(".local/bin"), withIntermediateDirectories: true)
}

@Test("Install replaces nothing at the link's path, not even an entry made after its preflight; it makes nothing through a folder that is a link or a file, or for a helper that is missing, a link or not executable; a folder it cannot write to fails with the reason, and one it may search and write in but not list takes the link")
func commandLinkReplacesNothing() throws {
    // A file, a folder, a link elsewhere and a dangling link at the link's path, each read back as
    // it was made, the way its kind reads.
    let entries: [(make: (String) throws -> Void, isAsMade: (String) throws -> Bool)] = [
        ({ try Data("not tack".utf8).write(to: URL(filePath: $0)) }, { try fileBytes($0) == Data("not tack".utf8) }),
        ({ try FileManager.default.createDirectory(atPath: $0, withIntermediateDirectories: false) }, { try listing($0) == [] }),
        ({ try #require(symlink("/usr/bin/true", $0) == 0) }, { linkBytes($0) == Array("/usr/bin/true".utf8) }),
        ({ try #require(symlink($0 + "-nowhere", $0) == 0) }, { linkBytes($0) == Array(($0 + "-nowhere").utf8) }),
    ]
    for (make, isAsMade) in entries {
        let (home, link) = try freshHome()
        try makeBin(in: home)
        let linkPath = home.path(".local/bin/tack")
        try make(linkPath)
        let before = try entryIdentity(linkPath)
        try #require(try isAsMade(linkPath))
        #expect(throws: CommandLinkError.occupied(path: linkPath)) { try link.preflight() }
        #expect(throws: CommandLinkError.occupied(path: linkPath)) { try link.install(anyPlan(for: link)) }
        #expect(try entryIdentity(linkPath) == before)
        #expect(try isAsMade(linkPath))
    }

    // A link whose text is another spelling of the helper's path, the same characters in other
    // bytes, does not lead to the helper.
    do {
        let commands = try TemporaryFolder()
        let helper = commands.path("tack-\u{E9}")
        try Data("#!/bin/sh\n".utf8).write(to: URL(filePath: helper))
        try #require(chmod(helper, 0o755) == 0)
        let (home, link) = try freshHome(helper: helper)
        try makeBin(in: home)
        let spelled = link.helper.filePath
        let respelled = [spelled.decomposedStringWithCanonicalMapping, spelled.precomposedStringWithCanonicalMapping]
            .first { Array($0.utf8) != Array(spelled.utf8) }
        let other = try #require(respelled)
        let linkPath = home.path(".local/bin/tack")
        try #require(symlink(other, linkPath) == 0)
        #expect(throws: CommandLinkError.occupied(path: linkPath)) { try link.preflight() }
        #expect(throws: CommandLinkError.occupied(path: linkPath)) { try link.install(anyPlan(for: link)) }
        #expect(linkBytes(linkPath) == Array(other.utf8))
    }

    // A link made after the preflight, before the install.
    do {
        let (home, link) = try freshHome()
        let confirmed = try link.preflight()
        #expect(confirmed == plan(.create(folders: [home.path(".local"), home.path(".local/bin")]), for: link))
        try makeBin(in: home)
        try #require(symlink("/usr/bin/true", home.path(".local/bin/tack")) == 0)
        #expect(throws: CommandLinkError.occupied(path: home.path(".local/bin/tack"))) { try link.install(confirmed) }
        #expect(linkBytes(home.path(".local/bin/tack")) == Array("/usr/bin/true".utf8))
    }

    // .local a link to another folder, .local/bin a link, and .local a file.
    do {
        let (home, link) = try freshHome()
        let elsewhere = try TemporaryFolder()
        try #require(symlink(elsewhere.url.filePath, home.path(".local")) == 0)
        #expect(throws: CommandLinkError.unsafeParent(path: home.path(".local"))) { try link.preflight() }
        #expect(throws: CommandLinkError.unsafeParent(path: home.path(".local"))) { try link.install(anyPlan(for: link)) }
        #expect(try listing(elsewhere.url.filePath) == [])
    }
    do {
        let (home, link) = try freshHome()
        let elsewhere = try TemporaryFolder()
        try FileManager.default.createDirectory(atPath: home.path(".local"), withIntermediateDirectories: false)
        try #require(symlink(elsewhere.url.filePath, home.path(".local/bin")) == 0)
        #expect(throws: CommandLinkError.unsafeParent(path: home.path(".local/bin"))) { try link.preflight() }
        #expect(throws: CommandLinkError.unsafeParent(path: home.path(".local/bin"))) { try link.install(anyPlan(for: link)) }
        #expect(try listing(elsewhere.url.filePath) == [])
    }
    do {
        let (home, link) = try freshHome()
        try Data("a file".utf8).write(to: home.url.appending(path: ".local"))
        #expect(throws: CommandLinkError.unsafeParent(path: home.path(".local"))) { try link.preflight() }
        #expect(throws: CommandLinkError.unsafeParent(path: home.path(".local"))) { try link.install(anyPlan(for: link)) }
        #expect(try fileBytes(home.path(".local")) == Data("a file".utf8))
    }

    // A link's folder this user cannot write to.
    do {
        let (home, link) = try freshHome()
        try makeBin(in: home)
        try #require(chmod(home.path(".local/bin"), 0o555) == 0)
        #expect(try link.preflight() == plan(.create(folders: []), for: link))
        #expect(throws: CommandLinkError.create(path: home.path(".local/bin/tack"), errno: EACCES)) { try link.install(plan(.create(folders: []), for: link)) }
        #expect(try listing(home.path(".local/bin")) == [])
    }

    // A link at the link's path that cannot be read is not taken for something else there: the
    // lookup's error is given, and the link stays.
    do {
        let (home, link) = try freshHome()
        try makeBin(in: home)
        let linkPath = home.path(".local/bin/tack")
        try #require(symlink(productPath("tack"), linkPath) == 0)
        try #require(lchmod(linkPath, 0) == 0)
        let before = try entryIdentity(linkPath)
        #expect(throws: CommandLinkError.lookup(path: linkPath, errno: EACCES)) { try link.preflight() }
        #expect(throws: CommandLinkError.lookup(path: linkPath, errno: EACCES)) { try link.install(anyPlan(for: link)) }
        #expect(try entryIdentity(linkPath) == before)
    }

    // A link's folder this user may search and write in, but not list, takes the link.
    do {
        let (home, link) = try freshHome()
        try makeBin(in: home)
        try #require(chmod(home.path(".local/bin"), 0o300) == 0)
        #expect(try link.preflight() == plan(.create(folders: []), for: link))
        #expect(try link.install(plan(.create(folders: []), for: link)) == .created)
        #expect(linkBytes(home.path(".local/bin/tack")) == Array(productPath("tack").utf8))
        try #require(chmod(home.path(".local/bin"), 0o755) == 0)
    }

    // A helper that is itself a link, here to the built command, is not the app's own command.
    do {
        let folder = try TemporaryFolder()
        let linked = folder.path("tack")
        try #require(symlink(productPath("tack"), linked) == 0)
        let (home, link) = try freshHome(helper: linked)
        #expect(throws: CommandLinkError.notExecutable(path: linked)) { try link.preflight() }
        #expect(throws: CommandLinkError.notExecutable(path: linked)) { try link.install(anyPlan(for: link)) }
        #expect(try listing(home.url.filePath) == [])
    }

    // A helper that is missing, and one that is a file without execute permission.
    do {
        let missing = try TemporaryFolder().path("tack")
        let (home, link) = try freshHome(helper: missing)
        #expect(throws: CommandLinkError.missingHelper(path: missing)) { try link.preflight() }
        #expect(throws: CommandLinkError.missingHelper(path: missing)) { try link.install(anyPlan(for: link)) }
        #expect(try listing(home.url.filePath) == [])
    }
    do {
        let folder = try TemporaryFolder()
        let plain = folder.path("tack")
        try Data("echo not a command".utf8).write(to: URL(filePath: plain))
        try #require(chmod(plain, 0o644) == 0)
        let (home, link) = try freshHome(helper: plain)
        #expect(throws: CommandLinkError.notExecutable(path: plain)) { try link.preflight() }
        #expect(throws: CommandLinkError.notExecutable(path: plain)) { try link.install(anyPlan(for: link)) }
        #expect(try listing(home.url.filePath) == [])
    }
}

/// The JSON document `text` holds, as Foundation reads it, for comparing whole outputs.
/// What `body` gives, run on a thread of its own, or nil when it has not returned within `limit`:
/// a watchdog of the test's own for a call that may never return, apart from any limit the call
/// keeps. A call that never returns keeps its thread.
private func returning<Value: Sendable>(within limit: Duration, _ body: @escaping @Sendable () throws -> Value) throws -> Value? {
    let done = DispatchSemaphore(value: 0)
    let result = Mutex<Result<Value, any Error>?>(nil)
    Thread {
        let outcome = Result { try body() }
        result.withLock { $0 = outcome }
        done.signal()
    }.start()
    let (seconds, attoseconds) = limit.components
    guard done.wait(timeout: .now() + Double(seconds) + Double(attoseconds) / 1e18) == .success else {
        Issue.record("the call did not return within \(limit)")
        return nil
    }
    guard let outcome = result.withLock({ $0 }) else { preconditionFailure("the thread signalled before giving its result") }
    return try outcome.get()
}

private func jsonDocument(_ text: String) throws -> NSDictionary {
    try #require(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? NSDictionary)
}

@Test("Verification runs list through the link only once the link leads to the helper, and gives the listing of the board, never other output of a command that exits 0, or the command's failure, apart from what is at the link's path then; a shell finds the link in the first PATH folder that has a tack")
func commandLinkVerification() throws {
    let (home, link) = try freshHome()
    let boards = try TemporaryFolder()
    #expect(try tack("new", "empty.tack", in: boards).status == 0)
    let board = boards.url.appending(path: "empty.tack")

    // Nothing installed yet: nothing is run.
    #expect(link.verify(listing: board, limit: .seconds(30))
        == LinkVerification(outcome: .notRun(.lookup(path: link.link.filePath, errno: ENOENT)), link: .absent))

    #expect(try link.install(link.preflight()) == .created)
    let verified = link.verify(listing: board, limit: .seconds(30))
    #expect(verified.link == .installed)
    guard case .listed(let listed) = verified.outcome else {
        Issue.record("expected a listing, got \(verified.outcome)")
        return
    }
    let direct = try tack("list", board.filePath, in: boards)
    #expect(direct.status == 0)
    #expect(try jsonDocument(listed.text) == jsonDocument(direct.stdout))
    #expect([listed.revision, UInt64(listed.rounds), UInt64(listed.marks)] == [0, 0, 0])
    #expect(listed.isFresh)
    let document = try jsonDocument(listed.text)
    #expect(document["board"] as? String == board.filePath)
    #expect(document["revision"] as? Int == 0)
    #expect(document["rounds"] as? [Any] != nil && (document["rounds"] as? [Any])?.isEmpty == true)
    #expect(document["marks"] as? [Any] != nil && (document["marks"] as? [Any])?.isEmpty == true)

    // A link to a command that exits 0 without listing the board is not verified: what it printed is
    // given.
    let notTack = try freshHome(helper: "/usr/bin/true")
    #expect(try notTack.link.install(notTack.link.preflight()) == .created)
    #expect(notTack.link.verify(listing: board, limit: .seconds(30)) == LinkVerification(outcome: .notAListing(""), link: .installed))
    // Nor is one that lists another board, whatever board it is given.
    #expect(try tack("new", "other.tack", in: boards).status == 0)
    let lister = boards.path("lists-other")
    try Data("#!/bin/sh\nexec '\(productPath("tack"))' list '\(boards.path("other.tack"))'\n".utf8).write(to: URL(filePath: lister))
    try #require(chmod(lister, 0o755) == 0)
    let otherLister = try freshHome(helper: lister)
    #expect(try otherLister.link.install(otherLister.link.preflight()) == .created)
    let otherListing = try tack("list", boards.path("other.tack"), in: boards)
    #expect(otherLister.link.verify(listing: board, limit: .seconds(30))
        == LinkVerification(outcome: .notAListing(otherListing.stdout), link: .installed))
    // One that names the board is a listing, and what it says of the board is given, for the caller
    // to find it is not the fresh board it gave: revision 0, no round and no mark.
    let printed = "{\"board\": \"\(board.filePath)\", \"revision\": 99, \"rounds\": [42], \"marks\": [false]}"
    let stateLister = boards.path("lists-another-state")
    try Data("#!/bin/sh\nprintf '%s\\n' '\(printed)'\n".utf8).write(to: URL(filePath: stateLister))
    try #require(chmod(stateLister, 0o755) == 0)
    let wrongState = try freshHome(helper: stateLister)
    #expect(try wrongState.link.install(wrongState.link.preflight()) == .created)
    #expect(wrongState.link.verify(listing: board, limit: .seconds(30))
        == LinkVerification(outcome: .listed(BoardListing(text: printed + "\n", revision: 99, rounds: 1, marks: 1)), link: .installed))
    #expect(!BoardListing(text: printed + "\n", revision: 99, rounds: 1, marks: 1).isFresh)

    let missing = boards.url.appending(path: "missing.tack")
    #expect(link.verify(listing: missing, limit: .seconds(30)) == LinkVerification(
        outcome: .failed(status: 1, stderr: errorLine("board-not-found", "no board at \(missing.filePath)")), link: .installed))

    // The link switched to another command: verification refuses it and does not run it.
    let marker = boards.path("ran")
    let other = boards.path("other-command")
    try Data("#!/bin/sh\n/usr/bin/touch '\(marker)'\n".utf8).write(to: URL(filePath: other))
    try #require(chmod(other, 0o755) == 0)
    try #require(unlink(link.link.filePath) == 0 && symlink(other, link.link.filePath) == 0)
    #expect(link.verify(listing: board, limit: .seconds(30))
        == LinkVerification(outcome: .notRun(.occupied(path: link.link.filePath)), link: .occupied))
    #expect(!FileManager.default.fileExists(atPath: marker))
    try #require(unlink(link.link.filePath) == 0)
    #expect(try link.install(link.preflight()) == .created)

    // A link that cannot be read is not run, and is neither absent nor something else: its lookup's
    // error is given.
    try #require(lchmod(link.link.filePath, 0) == 0)
    let unreadable = CommandLinkError.lookup(path: link.link.filePath, errno: EACCES)
    #expect(link.verify(listing: board, limit: .seconds(30)) == LinkVerification(outcome: .notRun(unreadable), link: .unknown(unreadable)))
    try #require(lchmod(link.link.filePath, 0o755) == 0)

    // A shell started with the link's folder first in PATH finds the link; with another folder first
    // that holds a link to the same command, it finds that one.
    let bin = home.path(".local/bin")
    #expect(try runProcess("/bin/sh", ["-c", "command -v tack"], environment: ["PATH": "\(bin):/usr/bin:/bin"], limit: .seconds(30))
        == .exited(status: 0, stdout: Data("\(bin)/tack\n".utf8), stderr: Data()))
    let shadow = try TemporaryFolder()
    try #require(symlink(productPath("tack"), shadow.path("tack")) == 0)
    #expect(try runProcess("/bin/sh", ["-c", "command -v tack"], environment: ["PATH": "\(shadow.url.filePath):\(bin):/usr/bin:/bin"], limit: .seconds(30))
        == .exited(status: 0, stdout: Data("\(shadow.url.filePath)/tack\n".utf8), stderr: Data()))
}

@Test("The runner reads all of an output larger than a pipe holds, gives the child no descriptor of this process but its standard three, and stops and reaps a command still waiting on its open input at its time limit")
func commandRunnerLimits() throws {
    let boards = try TemporaryFolder()
    let command = productPath("tack")
    #expect(try tack("new", "big.tack", in: boards).status == 0)
    try writeImage(boards.path("a.png"), width: 1, height: 1, shade: 1)
    #expect(try tack(["add", "big.tack"] + Array(repeating: "a.png", count: 300), in: boards).status == 0)
    let direct = try tack("list", boards.path("big.tack"), in: boards)
    #expect(direct.status == 0)
    // More than the 64 KiB a pipe holds before its writer waits.
    #expect(direct.stdout.utf8.count > 65536)
    guard case .exited(status: 0, let stdout, let stderr) = try returning(within: .seconds(60), {
        try runProcess(command, ["list", boards.path("big.tack")], environment: [:], limit: .seconds(20))
    })
    else {
        Issue.record("tack list did not exit 0 within its limit")
        return
    }
    #expect(stderr == Data())
    #expect(try jsonDocument(String(decoding: stdout, as: UTF8.self)) == jsonDocument(direct.stdout))

    let fresh = try freshHome()
    #expect(try fresh.link.install(fresh.link.preflight()) == .created)
    let verified = fresh.link.verify(listing: boards.url.appending(path: "big.tack"), limit: .seconds(20))
    guard case .listed(let listed) = verified.outcome else {
        Issue.record("expected a listing, got \(verified.outcome)")
        return
    }
    #expect(try jsonDocument(listed.text) == jsonDocument(direct.stdout))
    #expect([listed.revision, UInt64(listed.rounds), UInt64(listed.marks)] == [1, 1, 0])

    // Both pipes are read while the child writes: more than a pipe holds on standard error, then on
    // standard output, is all read.
    let pressure = "/usr/bin/yes e | /usr/bin/head -c 100000 >&2; /usr/bin/yes o | /usr/bin/head -c 100000"
    let both = try returning(within: .seconds(60)) {
        try runProcess("/bin/sh", ["-c", pressure], environment: [:], limit: .seconds(10))
    }
    #expect(both == .exited(
        status: 0, stdout: Data(String(repeating: "o\n", count: 50000).utf8), stderr: Data(String(repeating: "e\n", count: 50000).utf8)))

    // A child whose standard input cannot be given is never started: its setup refuses the descriptor.
    let marker = boards.path("started")
    #expect(throws: TackError.io(operation: "run", path: "/bin/sh", errno: EBADF)) {
        try runProcess("/bin/sh", ["-c", "/usr/bin/touch \"$0\"", marker], environment: [:], input: -1, limit: .seconds(5))
    }
    #expect(!FileManager.default.fileExists(atPath: marker))

    // A descriptor of this process that is not closed on exec, at a number ls never opens itself,
    // does not reach the child, which has its standard three.
    let opened = open("/dev/null", O_RDONLY)
    try #require(opened >= 0)
    defer { close(opened) }
    // F_DUPFD gives the lowest free descriptor from 200 on, not closed on exec.
    let inherited = fcntl(opened, F_DUPFD, 200)
    try #require(inherited >= 200)
    defer { close(inherited) }
    guard case .exited(status: 0, let descriptors, _) = try runProcess("/bin/ls", ["/dev/fd"], environment: [:], limit: .seconds(20)) else {
        Issue.record("ls /dev/fd did not exit 0")
        return
    }
    let open = String(decoding: descriptors, as: UTF8.self).split(separator: "\n").map(String.init)
    #expect(Set(["0", "1", "2"]).isSubset(of: open), "\(open)")
    #expect(!open.contains(String(inherited)), "\(open)")

    // tack mark reads its batch from standard input to its end, which an open pipe nobody writes to never reaches.
    #expect(try tack("new", "D.tack", in: boards).status == 0)
    var ends: [Int32] = [-1, -1]
    try #require(pipe(&ends) == 0)
    defer {
        close(ends[0])
        close(ends[1])
    }
    let started = ContinuousClock.now
    guard case .timedOut(let pid, _, _) = try runProcess(
        command, ["mark", boards.path("D.tack"), "-"], environment: [:], input: ends[0], limit: .seconds(2))
    else {
        Issue.record("tack mark with an open, empty input ended before its limit")
        return
    }
    // Stopped at its limit, not before it and not long after.
    let ran = ContinuousClock.now - started
    #expect(ran >= .seconds(2) && ran < .seconds(10), "\(ran)")
    // Reaped: no child of this process has that id any more.
    var status: Int32 = 0
    #expect(waitpid(pid, &status, WNOHANG) == -1 && errno == ECHILD)
    let after = try tack("list", boards.path("D.tack"), in: boards)
    #expect(try jsonDocument(after.stdout)["revision"] as? Int == 0)
}

@Test("Install shows the folders it would make and writes nothing until confirmed; confirmed, it makes them and a link to the helper; installing again finds the same link and leaves it; a plan that changed since it was confirmed makes nothing")
func commandLinkLifecycle() throws {
    let home = try TemporaryFolder()
    let helper = productPath("tack")
    let link = CommandLink(home: home.url, helper: URL(filePath: helper))
    let linkPath = home.path(".local/bin/tack")
    #expect(link.link.filePath == linkPath)

    #expect(try link.preflight() == plan(.create(folders: [home.path(".local"), home.path(".local/bin")]), for: link))
    // Cancelled after the preflight: nothing is made.
    #expect(try listing(home.url.filePath) == [])

    #expect(try link.install(plan(.create(folders: [home.path(".local"), home.path(".local/bin")]), for: link)) == .created)
    #expect(linkBytes(linkPath) == Array(helper.utf8))
    let installed = try entryIdentity(linkPath)

    #expect(try link.preflight() == plan(.alreadyInstalled, for: link))
    #expect(try link.install(plan(.alreadyInstalled, for: link)) == .alreadyInstalled)
    #expect(try entryIdentity(linkPath) == installed)
    #expect(linkBytes(linkPath) == Array(helper.utf8))

    // A confirmed plan stands for what it showed: once install would make something else, it makes
    // nothing and gives the plan as it is now, to confirm.
    let other = try TemporaryFolder()
    let changing = CommandLink(home: other.url, helper: URL(filePath: helper))
    try FileManager.default.createDirectory(atPath: other.path(".local/bin"), withIntermediateDirectories: true)
    let confirmed = try changing.preflight()
    #expect(confirmed == plan(.create(folders: []), for: changing))
    try #require(rmdir(other.path(".local/bin")) == 0)
    #expect(throws: CommandLinkError.planChanged(plan(.create(folders: [other.path(".local/bin")]), for: changing))) { try changing.install(confirmed) }
    #expect(try listing(other.path(".local")) == [])
    // The link removed after the plan said it was there is a plan to make it again.
    #expect(try link.preflight() == plan(.alreadyInstalled, for: link))
    try #require(unlink(linkPath) == 0)
    #expect(throws: CommandLinkError.planChanged(plan(.create(folders: []), for: link))) { try link.install(plan(.alreadyInstalled, for: link)) }
    #expect(try listing(home.path(".local/bin")) == [])
    // A change once install has found the plan stands, before it makes anything, is refused the same
    // way: a folder or the link the plan was made on, gone, is not made.
    let racing = try TemporaryFolder()
    let racingLink = CommandLink(home: racing.url, helper: URL(filePath: helper))
    try FileManager.default.createDirectory(atPath: racing.path(".local/bin"), withIntermediateDirectories: true)
    #expect(try racingLink.preflight() == plan(.create(folders: []), for: racingLink))
    try #require(rmdir(racing.path(".local/bin")) == 0)
    #expect(throws: CommandLinkError.planChanged(plan(.create(folders: [racing.path(".local/bin")]), for: racingLink))) { try racingLink.apply(.create(folders: [])) }
    #expect(try listing(racing.path(".local")) == [])
    #expect(try link.install(link.preflight()) == .created)
    #expect(try link.preflight() == plan(.alreadyInstalled, for: link))
    try #require(unlink(linkPath) == 0)
    #expect(throws: CommandLinkError.planChanged(plan(.create(folders: []), for: link))) { try link.apply(.alreadyInstalled) }
    #expect(try listing(home.path(".local/bin")) == [])

    // A plan stands for the link and the helper it showed: given to the link of another home, or to
    // a link leading to another command, it makes nothing and gives that link's plan, to confirm.
    let homeA = try TemporaryFolder()
    let homeB = try TemporaryFolder()
    try makeBin(in: homeA)
    try makeBin(in: homeB)
    let linkA = CommandLink(home: homeA.url, helper: URL(filePath: helper))
    let linkB = CommandLink(home: homeB.url, helper: URL(filePath: helper))
    let toTrue = CommandLink(home: homeA.url, helper: URL(filePath: "/usr/bin/true"))
    let planA = try linkA.preflight()
    #expect(throws: CommandLinkError.planChanged(try linkB.preflight())) { try linkB.install(planA) }
    #expect(throws: CommandLinkError.planChanged(try toTrue.preflight())) { try toTrue.install(planA) }
    #expect(try listing(homeA.path(".local/bin")) == [])
    #expect(try listing(homeB.path(".local/bin")) == [])
}
