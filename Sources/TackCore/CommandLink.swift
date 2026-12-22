import Darwin
import Foundation

/// The command link: `<home>/.local/bin/tack`, a symbolic link to the tack command inside Tack.app.
/// A terminal whose PATH holds that folder runs the app's own command, and an app replaced in place
/// keeps the link working, which a copy of the command would not. Install makes only what is
/// missing, through real folders inside the home, and never replaces an entry.
public struct CommandLink: Sendable {
    public let home: URL
    /// The command the link leads to, as an absolute path: Tack.app/Contents/Helpers/tack.
    public let helper: URL

    public init(home: URL, helper: URL) {
        self.home = home
        self.helper = helper
    }

    /// The link's name in its folder.
    static let name = "tack"
    /// The folders from the home to the link's folder.
    static let folders = [".local", "bin"]

    public var link: URL { home.appending(path: (Self.folders + [Self.name]).joined(separator: "/")) }

    /// What `install` would do, without writing anything.
    public func preflight() throws(CommandLinkError) -> LinkPlan {
        try checkHelper()
        let work: LinkPlan.Work
        switch try walk() {
        case .missing(let folders):
            work = .create(folders: folders)
        case .reached(let folder):
            defer { close(folder) }
            work = try isFree(in: folder) ? .create(folders: []) : .alreadyInstalled
        }
        return LinkPlan(link: link.filePath, helper: helper.filePath, work: work)
    }

    /// Runs `tack list` through the link on `board`, a disposable board, once the link leads to the
    /// helper and the helper may be run; a link that leads elsewhere is never run. A run past `limit`
    /// is stopped. What is at the link's path is looked up again once the check ends. Whether the
    /// listing shows the board as it was made is the caller's to check: `BoardListing.isFresh` for a
    /// board made for the check.
    public func verify(listing board: URL, limit: Duration) -> LinkVerification {
        LinkVerification(outcome: verification(listing: board, limit: limit), link: linkState())
    }

    /// What is at the link's path now.
    private func linkState() -> LinkState {
        do throws(CommandLinkError) {
            return try isInstalled() ? .installed : .absent
        } catch {
            if case .occupied = error { return .occupied }
            return .unknown(error)
        }
    }

    private func verification(listing board: URL, limit: Duration) -> VerificationOutcome {
        do throws(CommandLinkError) {
            try checkHelper()
            guard try isInstalled() else { return .notRun(.lookup(path: link.filePath, errno: ENOENT)) }
        } catch {
            return .notRun(error)
        }
        let end: ProcessEnd
        do throws(TackError) {
            end = try runProcess(link.filePath, ["list", board.filePath], environment: [:], limit: limit)
        } catch {
            return .runFailed(error)
        }
        switch end {
        case .exited(status: 0, let stdout, _):
            return listing(stdout, of: board)
        case .exited(let status, _, let stderr):
            return .failed(status: status, stderr: String(decoding: stderr, as: UTF8.self))
        case .timedOut:
            return .timedOut
        }
    }

    /// `.listed` when `output` is tack list's document for `board`: one naming that board, with its
    /// revision, rounds and marks, read as far as `BoardListing` says; `.notAListing` for anything
    /// else.
    private func listing(_ output: Data, of board: URL) -> VerificationOutcome {
        let text = String(decoding: output, as: UTF8.self)
        guard let listed = try? JSONDecoder().decode(ListedBoard.self, from: output), listed.board == board.filePath else {
            return .notAListing(text)
        }
        return .listed(BoardListing(text: text, revision: listed.revision, rounds: listed.rounds.count, marks: listed.marks.count))
    }

    /// Whether the link is at its path, reached through real folders, leading to the helper.
    private func isInstalled() throws(CommandLinkError) -> Bool {
        guard case .reached(let folder) = try walk() else { return false }
        defer { close(folder) }
        return try !isFree(in: folder)
    }

    /// Makes what `confirmed`, the plan the user agreed to, says is missing, and nothing else: the
    /// folders it names that are still missing, then the link; for `.alreadyInstalled` nothing. A
    /// plan for another link or another helper makes nothing, and neither does one whose folder or
    /// link is gone since: both are refused with the plan for this link as it is now. The link
    /// replaces nothing: a link already leading to the helper is left as it is, and anything else at
    /// the link's path, also one made since the preflight, is refused.
    public func install(_ confirmed: LinkPlan) throws(CommandLinkError) -> LinkInstalled {
        try checkHelper()
        guard confirmed.link == link.filePath, confirmed.helper == helper.filePath else { throw .planChanged(try preflight()) }
        return try apply(confirmed.work)
    }

    /// What install does once the helper and the plan's paths are checked; tests change the folders
    /// and the link between the two.
    func apply(_ confirmed: LinkPlan.Work) throws(CommandLinkError) -> LinkInstalled {
        let making: [String]
        switch confirmed {
        case .alreadyInstalled:
            guard try isInstalled() else { throw .planChanged(try preflight()) }
            return .alreadyInstalled
        case .create(let folders):
            making = folders
        }
        guard case .reached(let folder) = try walk(making: making) else { throw .planChanged(try preflight()) }
        defer { close(folder) }
        // symlinkat fails with EEXIST on any entry at the name, a dangling link included.
        if symlinkat(helper.filePath, folder, Self.name) == 0 { return .created }
        let failure = errno
        guard failure == EEXIST, try !isFree(in: folder) else { throw .create(path: link.filePath, errno: failure) }
        return .alreadyInstalled
    }

    /// Refuses a helper that is missing, or is not a regular file this user may run: a link in its
    /// place, even to a command, is not the app's own.
    private func checkHelper() throws(CommandLinkError) {
        let path = helper.filePath
        var info = stat()
        guard lstat(path, &info) == 0 else {
            if errno == ENOENT { throw .missingHelper(path: path) }
            throw .lookup(path: path, errno: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFREG, access(path, X_OK) == 0 else { throw .notExecutable(path: path) }
    }

    /// Whether the link's name in `folder` is free: false when a link leading to the helper is there.
    /// Anything else there is refused as occupied.
    private func isFree(in folder: Int32) throws(CommandLinkError) -> Bool {
        var info = stat()
        guard fstatat(folder, Self.name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno == ENOENT { return true }
            throw .lookup(path: link.filePath, errno: errno)
        }
        guard (info.st_mode & S_IFMT) == S_IFLNK, try linkBytes(in: folder) == Array(helper.filePath.utf8) else {
            throw .occupied(path: link.filePath)
        }
        return false
    }

    /// The bytes of the link named `name` in `folder`, as stored; refused with the lookup's error when
    /// they cannot be read. Compared as bytes, another spelling of the same characters is another link.
    private func linkBytes(in folder: Int32) throws(CommandLinkError) -> [UInt8] {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let count = readlinkat(folder, Self.name, &buffer, buffer.count - 1)
        guard count >= 0 else { throw .lookup(path: link.filePath, errno: errno) }
        return buffer[0..<count].map { UInt8(bitPattern: $0) }
    }

    private enum Walk {
        /// The link's folder, open.
        case reached(Int32)
        /// The folders not there yet, outermost first.
        case missing([String])
    }

    /// Opens each folder from the home to the link's folder from the one before it, a link in a
    /// folder's place not followed but refused; makes a missing one when `making` names its path, and
    /// otherwise stops there.
    private func walk(making: [String] = []) throws(CommandLinkError) -> Walk {
        let paths = Self.folders.indices.map { last in ([home.filePath] + Self.folders[...last]).joined(separator: "/") }
        // O_SEARCH needs no permission to list a folder, only to search it.
        var folder = open(home.filePath, O_SEARCH | O_DIRECTORY | O_CLOEXEC)
        guard folder >= 0 else { throw .lookup(path: home.filePath, errno: errno) }
        for (index, name) in Self.folders.enumerated() {
            let path = paths[index]
            var next = openat(folder, name, O_SEARCH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            if next < 0, errno == ENOENT {
                guard making.contains(path) else {
                    close(folder)
                    return .missing(Array(paths[index...]))
                }
                if mkdirat(folder, name, 0o755) != 0, errno != EEXIST {
                    let failure = errno
                    close(folder)
                    throw .create(path: path, errno: failure)
                }
                next = openat(folder, name, O_SEARCH | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
            }
            let failure = errno
            close(folder)
            guard next >= 0 else {
                // O_NOFOLLOW with O_DIRECTORY refuses a link with ELOOP, and a file with ENOTDIR.
                if failure == ELOOP || failure == ENOTDIR { throw .unsafeParent(path: path) }
                throw .lookup(path: path, errno: failure)
            }
            folder = next
        }
        return .reached(folder)
    }
}

/// A listing of a board that `tack list` printed: the output, and what it says of the board.
public struct BoardListing: Equatable, Sendable {
    /// The output, as printed.
    public let text: String
    public let revision: UInt64
    /// How many rounds the listing names.
    public let rounds: Int
    /// How many marks the listing names.
    public let marks: Int

    /// Whether the listing shows the board as `tack new` made it: revision 0, no round and no mark.
    public var isFresh: Bool { revision == 0 && rounds == 0 && marks == 0 }
}

/// What tack list prints, as far as verification reads it.
private struct ListedBoard: Decodable {
    let board: String
    let revision: UInt64
    let rounds: [Unread]
    let marks: [Unread]
}

/// A JSON value, of any kind, not read.
private struct Unread: Decodable {
    init(from decoder: any Decoder) throws {}
}

/// What installing the command link at `link`, leading to `helper`, would do. Only a preflight
/// makes one, and install takes it only for that link and helper.
public struct LinkPlan: Equatable, Sendable {
    /// The link's path.
    public let link: String
    /// The path the link leads to.
    public let helper: String
    public let work: Work

    public enum Work: Equatable, Sendable {
        /// Make these folders, outermost first, then the link.
        case create(folders: [String])
        /// The link is there and leads to the helper: nothing to do.
        case alreadyInstalled
    }
}

/// What installing the command link did.
public enum LinkInstalled: Equatable, Sendable {
    case created
    /// The link was there already, leading to the helper, and was left as it was.
    case alreadyInstalled
}

/// What verifying the command link found.
public struct LinkVerification: Equatable, Sendable {
    public let outcome: VerificationOutcome
    /// What was at the link's path when the check ended, whatever the outcome.
    public let link: LinkState

    public init(outcome: VerificationOutcome, link: LinkState) {
        self.outcome = outcome
        self.link = link
    }
}

/// What is at the command link's path.
public enum LinkState: Equatable, Sendable {
    /// The link, leading to the helper's path, also when nothing is there any more.
    case installed
    /// Nothing, or not every folder on the way.
    case absent
    /// Something other than the link: it stays, and is not the app's to remove.
    case occupied
    /// It could not be looked up, for this reason: what is there is not known.
    case unknown(CommandLinkError)
}

public enum VerificationOutcome: Equatable, Sendable {
    /// `tack list` run through the link exited 0, printing this listing of the board.
    case listed(BoardListing)
    /// The link, or the helper it should lead to, failed its check, so nothing was run.
    case notRun(CommandLinkError)
    /// `tack list` exited with `status`, other than 0, or a signal ended it (128 + the signal),
    /// writing `stderr`.
    case failed(status: Int32, stderr: String)
    /// `tack list` ran past its time limit and was stopped.
    case timedOut
    /// The command exited 0 but printed this, which is not tack list's listing of the board.
    case notAListing(String)
    /// The command could not be started, or its output not read.
    case runFailed(TackError)
}

/// Why the command link was not installed.
public enum CommandLinkError: Error, Equatable, Sendable {
    /// The helper is not at its path.
    case missingHelper(path: String)
    /// The helper is not a regular file this user may run: a link, a folder, or a file without execute
    /// permission.
    case notExecutable(path: String)
    /// A folder on the way to the link, at `path`, is a link or not a folder: nothing is made through it.
    case unsafeParent(path: String)
    /// Something other than a link to the helper is at `path`, the link's path, and stays there.
    case occupied(path: String)
    /// Looking up `path` failed with `errno`.
    case lookup(path: String, errno: Int32)
    /// Making `path`, a folder or the link, failed with `errno`.
    case create(path: String, errno: Int32)
    /// What install would do is no longer the plan confirmed: it is this one now, to confirm.
    case planChanged(LinkPlan)
}

/// How a process `runProcess` started ended.
public enum ProcessEnd: Equatable, Sendable {
    /// It exited with `status`, or a signal ended it (128 + the signal), having written `stdout` and
    /// `stderr`.
    case exited(status: Int32, stdout: Data, stderr: Data)
    /// It ran past its time limit, so it was killed and reaped: `pid` was its process id, and
    /// `stdout` and `stderr` what it had written by then.
    case timedOut(pid: pid_t, stdout: Data, stderr: Data)
}

/// Runs `executable` with `arguments` and only `environment`, its standard input `input` when given,
/// an open descriptor, and otherwise /dev/null; it inherits no other open file. Waits until it exits
/// or `limit` passes, when it is killed with SIGKILL and reaped.
public func runProcess(
    _ executable: String, _ arguments: [String], environment: [String: String], input: Int32? = nil, limit: Duration
) throws(TackError) -> ProcessEnd {
    let deadline = ContinuousClock.now + limit
    let output = try makePipe(for: executable)
    let errors: (read: Int32, write: Int32)
    do throws(TackError) {
        errors = try makePipe(for: executable)
    } catch {
        close(output.read)
        close(output.write)
        throw error
    }
    let pid: pid_t
    do throws(TackError) {
        pid = try spawn(executable, arguments, environment: environment, input: input, output: output.write, errors: errors.write)
    } catch {
        [output.read, output.write, errors.read, errors.write].forEach { close($0) }
        throw error
    }
    close(output.write)
    close(errors.write)
    defer {
        close(output.read)
        close(errors.read)
    }
    var stdout = Data()
    var stderr = Data()
    // Both pipes are read while the child runs, so one that fills a pipe goes on. The end of the
    // output is not awaited: another process started meanwhile can share a write end, and keep it
    // open, until it execs. Once the child is reaped, what the pipes hold is all it wrote.
    var waiting = [pollfd(fd: output.read, events: Int16(POLLIN), revents: 0), pollfd(fd: errors.read, events: Int16(POLLIN), revents: 0)]
    // The child's wait status, or nil once it was killed at the deadline; either way it is reaped.
    let status: Int32?
    do throws(TackError) {
        status = try wait(for: pid, of: executable, until: deadline) { () throws(TackError) in
            guard poll(&waiting, nfds_t(waiting.count), 10) > 0 else { return }
            for index in waiting.indices where waiting[index].revents != 0 {
                let ended = index == 0
                    ? try drain(output.read, into: &stdout, of: executable)
                    : try drain(errors.read, into: &stderr, of: executable)
                // poll leaves out a negative descriptor: an ended pipe is not watched again.
                if ended { waiting[index].fd = -1 }
            }
        }
    } catch {
        kill(pid, SIGKILL)
        reap(pid)
        throw error
    }
    _ = try drain(output.read, into: &stdout, of: executable)
    _ = try drain(errors.read, into: &stderr, of: executable)
    guard let status else { return .timedOut(pid: pid, stdout: stdout, stderr: stderr) }
    let signal = status & 0x7f
    return .exited(status: signal == 0 ? (status >> 8) & 0xff : 128 + signal, stdout: stdout, stderr: stderr)
}

/// Runs `step` until the child `pid`, running `executable`, exits, giving its wait status, or until
/// `deadline` passes, when it kills the child with SIGKILL, reaps it and gives nil.
private func wait(
    for pid: pid_t, of executable: String, until deadline: ContinuousClock.Instant, step: () throws(TackError) -> Void
) throws(TackError) -> Int32? {
    var status: Int32 = 0
    while true {
        let reaped = waitpid(pid, &status, WNOHANG)
        if reaped == pid { return status }
        if reaped == -1, errno != EINTR { throw .io(operation: "wait for", path: executable, errno: errno) }
        if ContinuousClock.now > deadline {
            kill(pid, SIGKILL)
            reap(pid)
            return nil
        }
        try step()
    }
}

/// A pipe whose read end is closed on exec and does not block, and whose write end is closed on exec:
/// the child gets its write end through its file actions.
private func makePipe(for executable: String) throws(TackError) -> (read: Int32, write: Int32) {
    var ends: [Int32] = [-1, -1]
    guard pipe(&ends) == 0 else { throw .io(operation: "make a pipe for", path: executable, errno: errno) }
    guard fcntl(ends[0], F_SETFD, FD_CLOEXEC) == 0, fcntl(ends[1], F_SETFD, FD_CLOEXEC) == 0,
          fcntl(ends[0], F_SETFL, O_NONBLOCK) == 0
    else {
        let failure = errno
        close(ends[0])
        close(ends[1])
        throw .io(operation: "make a pipe for", path: executable, errno: failure)
    }
    return (ends[0], ends[1])
}

/// Starts `executable` with descriptors 0, 1 and 2 only.
private func spawn(
    _ executable: String, _ arguments: [String], environment: [String: String], input: Int32?, output: Int32, errors: Int32
) throws(TackError) -> pid_t {
    // Each step of the setup is checked: a child missing a redirection or the descriptor rule is not
    // started.
    func check(_ status: Int32) throws(TackError) {
        guard status == 0 else { throw .io(operation: "run", path: executable, errno: status) }
    }
    var actions: posix_spawn_file_actions_t?
    try check(posix_spawn_file_actions_init(&actions))
    defer { posix_spawn_file_actions_destroy(&actions) }
    if let input {
        try check(posix_spawn_file_actions_adddup2(&actions, input, STDIN_FILENO))
    } else {
        try check(posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0))
    }
    try check(posix_spawn_file_actions_adddup2(&actions, output, STDOUT_FILENO))
    try check(posix_spawn_file_actions_adddup2(&actions, errors, STDERR_FILENO))
    var attributes: posix_spawnattr_t?
    try check(posix_spawnattr_init(&attributes))
    defer { posix_spawnattr_destroy(&attributes) }
    // Every descriptor the file actions do not name is closed in the child, so it holds no draft's
    // lease or other pipe of this process.
    try check(posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)))
    var argv: [UnsafeMutablePointer<CChar>?] = []
    var envp: [UnsafeMutablePointer<CChar>?] = []
    defer { (argv + envp).forEach { free($0) } }
    for argument in [executable] + arguments {
        guard let copy = strdup(argument) else { throw .io(operation: "run", path: executable, errno: ENOMEM) }
        argv.append(copy)
    }
    for (key, value) in environment.sorted(by: { $0.key < $1.key }) {
        guard let copy = strdup("\(key)=\(value)") else { throw .io(operation: "run", path: executable, errno: ENOMEM) }
        envp.append(copy)
    }
    argv.append(nil)
    envp.append(nil)
    var pid: pid_t = 0
    let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
    guard status == 0 else { throw .io(operation: "run", path: executable, errno: status) }
    return pid
}

/// Waits for the killed child `pid` to end.
private func reap(_ pid: pid_t) {
    var status: Int32 = 0
    while waitpid(pid, &status, 0) == -1, errno == EINTR {}
}

/// Reads what the pipe `descriptor` holds now, without waiting for more, appending it to `data`;
/// gives whether the pipe has ended, every write end closed.
private func drain(_ descriptor: Int32, into data: inout Data, of executable: String) throws(TackError) -> Bool {
    var buffer = [UInt8](repeating: 0, count: 1 << 16)
    while true {
        let count = buffer.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
        if count > 0 {
            data.append(contentsOf: buffer[0..<count])
            continue
        }
        if count == 0 { return true }
        if errno == EAGAIN { return false }
        if errno == EINTR { continue }
        throw .io(operation: "read the output of", path: executable, errno: errno)
    }
}
