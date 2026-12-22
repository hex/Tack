import Foundation
import Synchronization
import Testing

/// scripts/build-app in this checkout. The tests copy it into fixture packages and never run it in
/// place, so no test packages into the real build products.
private let buildAppScript = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appending(path: "scripts/build-app").path(percentEncoded: false)

/// What a build-app run printed and how it exited.
struct BuildAppResult: Equatable {
    let status: Int32
    let stdout: String
    let stderr: String
}

/// One line a double wrote to the fixture's event log: the run's label, the tool and what it saw.
struct FixtureEvent: Equatable {
    let label: String
    let tool: String
    let detail: String
}

struct WatchdogExpired: Error, CustomStringConvertible {
    let what: String
    let seconds: Double
    var description: String { "the watchdog expired after \(seconds) seconds \(what)" }
}

/// Kills every fixture process group it still owns once its deadline passes, from a thread of its
/// own, and creates every registered release file so a paused double goes on. The deadline is on
/// the monotonic clock DispatchTime reads. Expiry fails the test: it is never evidence that the
/// script refused anything.
final class Watchdog: Sendable {
    private struct State {
        var groups: Set<pid_t> = []
        var releases: [String] = []
        var expired = false
    }

    let seconds: Double
    private let state = Mutex(State())
    private let stopped = DispatchSemaphore(value: 0)

    init(seconds: Double) {
        self.seconds = seconds
        let deadline = DispatchTime.now() + seconds
        Thread.detachNewThread { [self] in
            if stopped.wait(timeout: deadline) == .timedOut { expire() }
        }
    }

    var expired: Bool { state.withLock { $0.expired } }

    /// A group the watchdog may kill: its leader has not been reaped, so its id cannot be reused.
    func own(_ group: pid_t) { state.withLock { _ = $0.groups.insert(group) } }

    /// Takes a group back before the test kills and reaps it.
    func disown(_ group: pid_t) { state.withLock { _ = $0.groups.remove(group) } }

    func releaseOnExpiry(_ path: String) { state.withLock { $0.releases.append(path) } }

    func stop() { stopped.signal() }

    private func expire() {
        let releases = state.withLock { state -> [String] in
            state.expired = true
            for group in state.groups { killpg(group, SIGKILL) }
            return state.releases
        }
        for path in releases { FileManager.default.createFile(atPath: path, contents: nil) }
    }
}

/// A run of the copied script, the leader of a process group of its own.
struct BuildAppRun {
    let label: String
    let pid: pid_t
    let stdoutPath: String
    let stderrPath: String
}

/// A pause point in the codesign double: the double creates the reached file at its first
/// --verify and waits there until the test creates the release file.
struct Barrier {
    let prefix: String
    var reached: String { prefix + ".reached" }
    var release: String { prefix + ".release" }
}

/// A package of its own in a private temporary folder: a copy of scripts/build-app, a disposable
/// Info.plist, and a bin folder that is the script's whole PATH. In it, swift, xcrun, iconutil,
/// assetutil and codesign are doubles that log what they see; lockf and plutil forward to the real
/// tools after logging; every other tool the script runs forwards to the real one. The fake products
/// folder is <package>/.build/products/<configuration>. Every run is spawned in a process group of
/// its own and is reaped only after terminate() kills that group.
final class BuildAppFixture {
    let folder: TemporaryFolder
    /// The folder's path, without the slash a folder URL's path ends with.
    let root: String
    let package: String
    let products: String
    let log: String
    let bin: String
    let watchdog: Watchdog
    private var runs: [BuildAppRun] = []

    /// Starts the watchdog before anything else, so it also bounds whatever the test sets up.
    init(watchdogSeconds: Double, infoPlist: String = infoPlistText()) throws {
        watchdog = Watchdog(seconds: watchdogSeconds)
        folder = try TemporaryFolder()
        var root = folder.url.path(percentEncoded: false)
        if root.hasSuffix("/") { root.removeLast() }
        self.root = root
        #expect(chmod(root, 0o700) == 0)
        package = folder.path("pkg")
        products = package + "/.build/products/debug"
        log = folder.path("events.log")
        bin = folder.path("bin")
        let manager = FileManager.default
        for created in ["/scripts", "/Sources/TackApp", "/Icon/AppIcon.icon"] {
            try manager.createDirectory(atPath: package + created, withIntermediateDirectories: true)
        }
        try manager.createDirectory(atPath: bin, withIntermediateDirectories: false)
        try manager.copyItem(atPath: buildAppScript, toPath: package + "/scripts/build-app")
        #expect(chmod(package + "/scripts/build-app", 0o755) == 0)
        try infoPlist.write(toFile: package + "/Sources/TackApp/Info.plist", atomically: false, encoding: .utf8)
        try "// fixture shaders\n".write(toFile: package + "/Sources/TackApp/Shaders.metal", atomically: false, encoding: .utf8)
        try "{}\n".write(toFile: package + "/Icon/AppIcon.icon/icon.json", atomically: false, encoding: .utf8)
        #expect(manager.createFile(atPath: log, contents: nil))
        for (name, body) in fixtureTools {
            let path = bin + "/" + name
            try (toolPrelude + body).write(toFile: path, atomically: false, encoding: .utf8)
            #expect(chmod(path, 0o755) == 0)
        }
    }

    /// Spawns the copied script with only the fixture's bin folder on PATH. `label` names the run in
    /// the event log and its output files, and is the marker the swift double writes into the products.
    func start(_ label: String, _ arguments: [String] = [], environment: [String: String] = [:]) throws -> BuildAppRun {
        let stdoutPath = folder.path("\(label).stdout")
        let stderrPath = folder.path("\(label).stderr")
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_addopen(&actions, STDOUT_FILENO, stdoutPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_addopen(&actions, STDERR_FILENO, stderrPath, O_WRONLY | O_CREAT | O_TRUNC, 0o644)
        posix_spawn_file_actions_addchdir(&actions, root)
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // A group of its own, so the test can kill every process a run leaves; no descriptor of the
        // test process reaches the script except the three opened above. A spawned process inherits the
        // signal mask of the thread that spawns it, and lockf -t never times out while SIGALRM is
        // blocked, so the script starts with no signal blocked and every signal at its default action,
        // as from a terminal.
        posix_spawnattr_setflags(
            &attributes,
            Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attributes, 0)
        var noSignals = sigset_t()
        sigemptyset(&noSignals)
        posix_spawnattr_setsigmask(&attributes, &noSignals)
        var everySignal = sigset_t()
        sigfillset(&everySignal)
        posix_spawnattr_setsigdefault(&attributes, &everySignal)
        var variables = [
            "PATH": bin, "HOME": NSHomeDirectory(), "FIXTURE_LOG": log, "FIXTURE_LABEL": label,
            "FIXTURE_DIR": root, "FIXTURE_PRODUCTS_ROOT": package + "/.build/products",
            "FIXTURE_MARKER": label,
        ]
        variables.merge(environment) { _, given in given }
        let executable = package + "/scripts/build-app"
        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        let envp = variables.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { envp.forEach { free($0) } }
        var pid: pid_t = 0
        let status = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        guard status == 0 else { throw POSIXError(POSIXErrorCode(rawValue: status) ?? .EINVAL) }
        watchdog.own(pid)
        let run = BuildAppRun(label: label, pid: pid, stdoutPath: stdoutPath, stderrPath: stderrPath)
        runs.append(run)
        return run
    }

    /// The run's exit status once its leader has exited, read without reaping it, so its group id
    /// stays reserved; nil while it runs.
    func exitStatus(_ run: BuildAppRun) throws -> Int32? {
        var info = siginfo_t()
        guard waitid(P_PID, id_t(run.pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0 else {
            if errno == EINTR { return nil }
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EINVAL)
        }
        guard info.si_pid == run.pid else { return nil }
        return info.si_code == CLD_EXITED ? info.si_status : 128 + info.si_status
    }

    /// Waits for the run's leader to exit; the watchdog bounds the wait.
    func finish(_ run: BuildAppRun) throws -> BuildAppResult {
        while true {
            if let status = try exitStatus(run) {
                let result = BuildAppResult(
                    status: status, stdout: try String(contentsOfFile: run.stdoutPath, encoding: .utf8),
                    stderr: try stderr(run))
                if watchdog.expired {
                    throw WatchdogExpired(what: "before run \(run.label) exited; it printed \(result)", seconds: watchdog.seconds)
                }
                return result
            }
            usleep(2000)
        }
    }

    /// Polls `condition` until it holds; the watchdog bounds the wait.
    func waitUntil(_ what: String, _ condition: () throws -> Bool) throws {
        while try !condition() {
            if watchdog.expired { throw WatchdogExpired(what: "waiting until \(what)", seconds: watchdog.seconds) }
            usleep(2000)
        }
    }

    func barrier(_ name: String) -> Barrier {
        let barrier = Barrier(prefix: folder.path(name))
        watchdog.releaseOnExpiry(barrier.release)
        return barrier
    }

    func release(_ barrier: Barrier) {
        #expect(FileManager.default.createFile(atPath: barrier.release, contents: nil))
    }

    func stderr(_ run: BuildAppRun) throws -> String {
        try String(contentsOfFile: run.stderrPath, encoding: .utf8)
    }

    /// Kills each run's process group, then reaps its leader, and stops the watchdog.
    func terminate() {
        for run in runs {
            watchdog.disown(run.pid)
            killpg(run.pid, SIGKILL)
            var status: Int32 = 0
            waitpid(run.pid, &status, 0)
        }
        runs = []
        watchdog.stop()
    }

    /// The files a clean build of a fixture locks, relative to the package, in the order it locks them,
    /// as the lockf double saw them. A clean build finds none of them in place, so this is also the
    /// check that a lock path with nothing at it works.
    static func lockPaths() throws -> [String] {
        let fixture = try BuildAppFixture(watchdogSeconds: 30)
        defer { fixture.terminate() }
        let result = try fixture.finish(fixture.start("clean"))
        #expect(result == BuildAppResult(status: 0, stdout: fixture.products + "/Tack.app\n", stderr: ""))
        var paths: [String] = []
        for detail in try fixture.details("clean", "lockf") where detail.hasPrefix("lock ") {
            let path = String(detail.dropFirst("lock ".count).components(separatedBy: " timeout=")[0])
            #expect(path.hasPrefix(fixture.package + "/"))
            let relative = String(path.dropFirst(fixture.package.count + 1))
            if !paths.contains(relative) { paths.append(relative) }
        }
        try #require(!paths.isEmpty)
        return paths
    }

    /// Each codesign --verify of the run `label`: the path, its device and inode, and the marker the
    /// swift double wrote into the verified executable.
    func verifications(_ label: String) throws -> [(path: String, identity: String, marker: String)] {
        try details(label, "codesign").compactMap { detail in
            guard detail.hasPrefix("verify ") else { return nil }
            let path = detail.dropFirst("verify ".count).components(separatedBy: " id=")
            let rest = path[1].components(separatedBy: " marker=")
            return (path[0], rest[0], rest[1])
        }
    }

    func events() throws -> [FixtureEvent] {
        try String(contentsOfFile: log, encoding: .utf8).split(separator: "\n").map { line in
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            return FixtureEvent(
                label: String(fields[0]), tool: String(fields[1]), detail: fields.count > 2 ? String(fields[2]) : "")
        }
    }

    /// What the `tool` double logged for the run `label`, in order.
    func details(_ label: String, _ tool: String) throws -> [String] {
        try events().filter { $0.label == label && $0.tool == tool }.map(\.detail)
    }

    func compiled(_ label: String) throws -> Bool {
        try details(label, "swift").contains { $0.hasPrefix("compile ") }
    }

    /// The bundle each codesign --sign of a bundle got from the run `label`, with the permission bits
    /// of the folder that holds it.
    func signedBundles(_ label: String) throws -> [(path: String, folderMode: String)] {
        try details(label, "codesign").compactMap { detail in
            guard detail.hasPrefix("sign "), !detail.contains("/Contents/Helpers/tack mode=") else { return nil }
            let parts = detail.dropFirst("sign ".count).components(separatedBy: " mode=")
            return (parts[0], parts[1])
        }
    }
}

/// An Info.plist with the two icon keys holding the given XML values, such as <string>AppIcon</string>;
/// nil leaves the key out.
func infoPlistText(
    iconFile: String? = "<string>AppIcon</string>", iconName: String? = "<string>AppIcon</string>"
) -> String {
    var entries = "    <key>CFBundleExecutable</key>\n    <string>Tack</string>\n"
    if let iconFile { entries += "    <key>CFBundleIconFile</key>\n    \(iconFile)\n" }
    if let iconName { entries += "    <key>CFBundleIconName</key>\n    \(iconName)\n" }
    return """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
        \(entries)</dict>
        </plist>

        """
}

/// The kind of directory entry at `path`, read with lstat so a link is never followed.
func entryKind(_ path: String) -> String {
    var info = stat()
    guard lstat(path, &info) == 0 else { return "missing" }
    switch info.st_mode & S_IFMT {
    case S_IFREG: return "file"
    case S_IFDIR: return "folder"
    case S_IFLNK: return "link"
    case S_IFIFO: return "fifo"
    default: return "other"
    }
}

/// Device and inode, as the doubles log them.
func deviceAndInode(_ path: String) -> String? {
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    return "\(UInt32(bitPattern: info.st_dev)):\(info.st_ino)"
}

/// The start of every tool in the fixture's bin folder. A tool logs one tab-separated line per event
/// to FIXTURE_LOG. With FIXTURE_AUDIT=1 it first logs every numbered descriptor it inherited, as
/// fd=device:inode, which is what the real tool it stands for would inherit.
private let toolPrelude = #"""
    #!/bin/bash
    set -euo pipefail
    PATH=/usr/bin:/bin:/usr/sbin:/sbin
    tool="${0##*/}"
    note() { printf '%s\t%s\t%s\n' "$FIXTURE_LABEL" "$tool" "$*" >> "$FIXTURE_LOG"; }
    unexpected() { echo "$tool double: unexpected arguments: $*" >&2; exit 64; }
    if [ "${FIXTURE_AUDIT-}" = 1 ]; then
        held="" fd="" device=""
        while IFS= read -r line; do
            case "$line" in
                f*) fd="${line#f}" device="" ;;
                D0x*) device="$((16#${line#D0x}))" ;;
                i*) case "$fd" in "" | *[!0-9]*) ;; *) held="$held $fd=$device:${line#i}" ;; esac ;;
            esac
        done < <(lsof -nP -a -p $$ -F fDi)
        note "fds$held"
    fi

    """#

private let forwardedTools = ["realpath", "stat", "mkdir", "mktemp", "cp", "ditto", "mv", "rm", "rmdir"]

private let fixtureTools: [(String, String)] = forwardedTools.map { ($0, "exec \"$tool\" \"$@\"\n") } + [
    ("swift", #"""
        case "$*" in
            "build --configuration debug --show-bin-path" | "build --configuration release --show-bin-path")
                note "query $3"
                if [ -n "${SWIFT_QUERY_FAILS-}" ]; then
                    echo "swift double: products query failed" >&2
                    exit 1
                fi
                echo "$FIXTURE_PRODUCTS_ROOT/$3"
                ;;
            "build --configuration debug" | "build --configuration release")
                # OBSERVE names a file whose contents, with line feeds written as \n, go in the log line.
                observed="" newline=$'\n'
                if [ -n "${OBSERVE-}" ]; then
                    observed="$(cat "$OBSERVE"; echo x)"
                    observed="${observed%x}"
                    observed="${observed//$newline/\\n}"
                fi
                note "compile $3 observed=$observed"
                mkdir -p "$FIXTURE_PRODUCTS_ROOT/$3"
                printf 'TackApp %s\n' "$FIXTURE_MARKER" > "$FIXTURE_PRODUCTS_ROOT/$3/TackApp"
                printf 'tack %s\n' "$FIXTURE_MARKER" > "$FIXTURE_PRODUCTS_ROOT/$3/tack"
                # Sparkle.framework, laid out as the real one: one version, and links that lead into it.
                framework="$FIXTURE_PRODUCTS_ROOT/$3/Sparkle.framework"
                rm -rf "$framework"
                mkdir -p "$framework/Versions/B/Resources"
                printf 'Sparkle %s\n' "$FIXTURE_MARKER" > "$framework/Versions/B/Sparkle"
                echo "framework plist" > "$framework/Versions/B/Resources/Info.plist"
                ln -s B "$framework/Versions/Current"
                ln -s Versions/Current/Sparkle "$framework/Sparkle"
                ln -s Versions/Current/Resources "$framework/Resources"
                # SPARKLE_MISSING takes the framework away again.
                if [ -n "${SPARKLE_MISSING-}" ]; then rm -r "$framework"; fi
                ;;
            *) unexpected "$@" ;;
        esac

        """#),
    ("xcrun", #"""
        output="" resources="" partial="" previous=""
        for argument in "$@"; do
            case "$previous" in
                -o) output="$argument" ;;
                --compile) resources="$argument" ;;
                --output-partial-info-plist) partial="$argument" ;;
            esac
            previous="$argument"
        done
        case "$1" in
            metal | metallib)
                note "$1"
                echo "$1 output" > "$output"
                ;;
            actool)
                note "actool $resources"
                # ACTOOL_MODE is empty, fail:<status>, or <change>:<file>: write both files, then change one.
                mode="${ACTOOL_MODE-}"
                case "$mode" in
                    fail:*)
                        echo "actool double: failed with status ${mode#fail:}" >&2
                        exit "${mode#fail:}"
                        ;;
                esac
                echo "compiled car" > "$resources/Assets.car"
                echo "compiled icns" > "$resources/AppIcon.icns"
                echo "partial plist" > "$partial"
                name="${mode#*:}"
                target="$resources/$name"
                case "$mode" in
                    "") ;;
                    aside:*) mv "$target" "$FIXTURE_DIR/$name.aside" ;;
                    dangling-link:*) rm "$target" && ln -s "$FIXTURE_DIR/absent" "$target" ;;
                    live-link:*) mv "$target" "$FIXTURE_DIR/$name.target" && ln -s "$FIXTURE_DIR/$name.target" "$target" ;;
                    folder:*) rm "$target" && mkdir "$target" ;;
                    empty:*) : > "$target" ;;
                    *) unexpected "ACTOOL_MODE=$mode" ;;
                esac
                ;;
            *) unexpected "$@" ;;
        esac

        """#),
    ("iconutil", #"""
        [ "$#" = 5 ] && [ "$1 $2 $3" = "--convert iconset --output" ] || unexpected "$@"
        note "convert $5"
        mkdir "$4"

        """#),
    ("assetutil", #"""
        [ "$#" = 2 ] && [ "$1" = --info ] || unexpected "$@"
        note "info $2"
        # PARK_DESCENDANT names a file for the pid of an inert process this double leaves running.
        if [ -n "${PARK_DESCENDANT-}" ]; then
            sleep 120 < /dev/null > /dev/null 2>&1 &
            echo "$!" > "$PARK_DESCENDANT"
        fi
        echo "[]"

        """#),
    ("codesign", #"""
        case "$1 $#" in
            "--sign 4")
                path="$4"
                folder="${path%/*}"
                note "sign $path mode=$(stat -f %Lp "$folder")"
                # SIGN_FAILS fails the bundle's signing with status 37: status alone, or after the
                # folder holding a bundle named Tack.app is moved aside and replaced by a folder or a link.
                if [ -n "${SIGN_FAILS-}" ] && [ "${path##*/}" != tack ]; then
                    if [ "${path##*/}" = Tack.app ]; then
                        case "$SIGN_FAILS" in
                            status) ;;
                            replace-with-folder)
                                mv "$folder" "$FIXTURE_DIR/moved-staging"
                                mkdir "$folder"
                                echo intruder > "$folder/intruder"
                                ;;
                            replace-with-link)
                                mv "$folder" "$FIXTURE_DIR/moved-staging"
                                mkdir "$FIXTURE_DIR/elsewhere"
                                echo intruder > "$FIXTURE_DIR/elsewhere/intruder"
                                ln -s "$FIXTURE_DIR/elsewhere" "$folder"
                                ;;
                            *) unexpected "SIGN_FAILS=$SIGN_FAILS" ;;
                        esac
                    fi
                    echo "codesign double: failed with status 37" >&2
                    exit 37
                fi
                ;;
            "--verify 3")
                path="$3"
                if [ -d "$path" ]; then marker="$(cat "$path/Contents/MacOS/Tack")"; else marker="$(cat "$path")"; fi
                note "verify $path id=$(stat -f %d:%i "$path") marker=$marker"
                # PAUSE_VERIFY is a barrier prefix: the first --verify waits for its release file.
                if [ -n "${PAUSE_VERIFY-}" ] && [ ! -e "$PAUSE_VERIFY.reached" ]; then
                    : > "$PAUSE_VERIFY.reached"
                    polls=0
                    while [ ! -e "$PAUSE_VERIFY.release" ]; do
                        sleep 0.02
                        polls=$((polls + 1))
                        if [ "$polls" -gt 3000 ]; then
                            echo "codesign double: never released" >&2
                            exit 98
                        fi
                    done
                fi
                ;;
            *) unexpected "$@" ;;
        esac

        """#),
    ("plutil", #"""
        for path in "$@"; do :; done
        note "read $path"
        # PLIST_SUBSTITUTE replaces the plist the first plutil call of a run reads, after the script
        # copied it and before the real plutil reads it.
        if [ -n "${PLIST_SUBSTITUTE-}" ] && [ ! -e "$FIXTURE_DIR/substituted.$FIXTURE_LABEL" ]; then
            cp "$PLIST_SUBSTITUTE" "$path"
            : > "$FIXTURE_DIR/substituted.$FIXTURE_LABEL"
        fi
        exec plutil "$@"

        """#),
    ("lockf", #"""
        # Logs the path of the descriptor it is asked to lock and the timeout asked for. LOCKF_FAILS
        # exits with that status instead of locking; LOCKF_WAIT_SECONDS replaces a timeout other than 0.
        timeout="" previous=""
        for argument in "$@"; do
            if [ "$previous" = -t ]; then timeout="$argument"; fi
            previous="$argument"
        done
        note "lock $(lsof -nP -a -p $$ -d "$previous" -F n | sed -n 's/^n//p') timeout=${timeout:-none}"
        if [ -n "${LOCKF_FAILS-}" ]; then exit "$LOCKF_FAILS"; fi
        forwarded=() previous=""
        for argument in "$@"; do
            if [ "$previous" = -t ] && [ "$argument" != 0 ] && [ -n "${LOCKF_WAIT_SECONDS-}" ]; then
                argument="$LOCKF_WAIT_SECONDS"
            fi
            forwarded+=("$argument")
            previous="$argument"
        done
        exec lockf "${forwarded[@]}"

        """#),
]

enum StagingCase: String, CaseIterable, Sendable {
    /// .Tack.app.staging is a folder, a file or a dangling link before two builds.
    case folder, file, danglingLink
    /// The bundle's signing fails; then it fails after the staging folder was replaced.
    case failedSigning, replacedByFolder, replacedByLink
}

/// A staged Info.plist from which plutil cannot read one icon key as a string.
enum UnreadablePlist: String, CaseIterable, Sendable {
    case iconFileMissing, iconFileInteger, iconNameMissing, iconNameInteger, notAPropertyList

    var text: String {
        switch self {
        case .iconFileMissing: infoPlistText(iconFile: nil)
        case .iconFileInteger: infoPlistText(iconFile: "<integer>3</integer>")
        case .iconNameMissing: infoPlistText(iconName: nil)
        case .iconNameInteger: infoPlistText(iconName: "<integer>3</integer>")
        case .notAPropertyList: "not a property list\n"
        }
    }

    var key: String {
        switch self {
        case .iconFileMissing, .iconFileInteger, .notAPropertyList: "CFBundleIconFile"
        case .iconNameMissing, .iconNameInteger: "CFBundleIconName"
        }
    }

    /// What plutil -extract prints after the plist's path, as plutil on macOS 27 words it.
    var plutilMessage: String {
        switch self {
        case .iconFileMissing, .iconNameMissing:
            "Could not extract value, error: No value at that key path or invalid key path: \(key)"
        case .iconFileInteger, .iconNameInteger:
            "Value at [\(key)] expected to be string but is integer"
        case .notAPropertyList:
            "Property List error: Unexpected character n at line 1 / JSON error: JSON text did not start with array"
                + " or object and option to allow fragments not set. around line 1, column 0."
        }
    }
}

/// A source and a staged Info.plist; only the staged copy is the one build-app must judge.
enum MismatchedPlist: String, CaseIterable, Sendable {
    case iconFileOther, iconFileLineFeed, iconNameOther, iconNameLineFeed, onlySourceWrong

    var source: String {
        switch self {
        case .onlySourceWrong: infoPlistText(iconFile: "<string>Other</string>", iconName: "<string>AppIcon\n</string>")
        default: infoPlistText()
        }
    }

    var staged: String {
        switch self {
        case .iconFileOther: infoPlistText(iconFile: "<string>Other</string>")
        case .iconFileLineFeed: infoPlistText(iconFile: "<string>AppIcon\n</string>")
        case .iconNameOther: infoPlistText(iconName: "<string>Other</string>")
        case .iconNameLineFeed: infoPlistText(iconName: "<string>AppIcon\n</string>")
        case .onlySourceWrong: infoPlistText()
        }
    }

    /// The key the staged copy gets wrong; nil when the staged copy is right.
    var key: String? {
        switch self {
        case .iconFileOther, .iconFileLineFeed: "CFBundleIconFile"
        case .iconNameOther, .iconNameLineFeed: "CFBundleIconName"
        case .onlySourceWrong: nil
        }
    }
}

/// What the actool double leaves in the staged Resources folder, and what build-app must say about it.
enum IconResourceCase: String, CaseIterable, Sendable {
    case bothWritten, actoolFails
    case carMovedAside, carDanglingLink, carLiveLink, carFolder, carEmpty
    case icnsMovedAside, icnsDanglingLink, icnsLiveLink, icnsFolder, icnsEmpty

    enum Problem {
        case actoolFailed
        case file(String, String)
    }

    var actoolMode: String {
        switch self {
        case .bothWritten: ""
        case .actoolFails: "fail:3"
        case .carMovedAside: "aside:Assets.car"
        case .carDanglingLink: "dangling-link:Assets.car"
        case .carLiveLink: "live-link:Assets.car"
        case .carFolder: "folder:Assets.car"
        case .carEmpty: "empty:Assets.car"
        case .icnsMovedAside: "aside:AppIcon.icns"
        case .icnsDanglingLink: "dangling-link:AppIcon.icns"
        case .icnsLiveLink: "live-link:AppIcon.icns"
        case .icnsFolder: "folder:AppIcon.icns"
        case .icnsEmpty: "empty:AppIcon.icns"
        }
    }

    var problem: Problem? {
        switch self {
        case .bothWritten: nil
        case .actoolFails: .actoolFailed
        case .carMovedAside: .file("Assets.car", "is missing")
        case .carDanglingLink, .carLiveLink: .file("Assets.car", "is a symbolic link")
        case .carFolder: .file("Assets.car", "is not a regular file")
        case .carEmpty: .file("Assets.car", "is empty")
        case .icnsMovedAside: .file("AppIcon.icns", "is missing")
        case .icnsDanglingLink, .icnsLiveLink: .file("AppIcon.icns", "is a symbolic link")
        case .icnsFolder: .file("AppIcon.icns", "is not a regular file")
        case .icnsEmpty: .file("AppIcon.icns", "is empty")
        }
    }
}

/// An entry seeded at a path where build-app takes a lock.
enum LockEntry: String, CaseIterable, Sendable {
    case regularFile, fifoWithoutReader, fifoWithReader, folder, linkToRegularFile, danglingLink

    var refusal: String {
        switch self {
        case .linkToRegularFile, .danglingLink: "it is a symbolic link"
        case .regularFile, .fifoWithoutReader, .fifoWithReader, .folder: "it is not a regular file"
        }
    }
}

/// What goes while one build is paused after publishing, before its checks.
enum LockLoss: String, CaseIterable, Sendable {
    /// The products folder's lock, if a build left one there, as cleaning the products folder would.
    case productsCleanup
    /// One of the files a clean build locks, each in a fixture of its own.
    case lockNameRemoved
}

/// Who holds a build's locks, or what lockf does with them.
enum LockHolding: String, CaseIterable, Sendable {
    /// A tool of the first build leaves an inert process running, then the first build ends.
    case descendantOutlivesBuild
    /// Every tool logs the descriptors it inherited.
    case toolDescriptors
    /// The test holds each lock file in turn past the build's wait, which the lockf double shortens to a second.
    case heldPastDeadline
    /// The test holds the first lock file until the build says it waits.
    case releasedEarly
    /// lockf fails with status 71 instead of locking.
    case lockfFails
}

@Suite(.serialized)
struct BuildAppTests {
    @Test(
        "build-app leaves an entry already at .Tack.app.staging as it was, stages each build in a private folder of its own, and removes only that folder",
        arguments: StagingCase.allCases)
    func preservesExistingStaging(_ staging: StagingCase) throws {
        let fixture = try BuildAppFixture(watchdogSeconds: 30)
        defer { fixture.terminate() }
        let manager = FileManager.default
        let app = fixture.products + "/Tack.app"
        let oldStaging = fixture.products + "/.Tack.app.staging"
        let absent = fixture.folder.path("absent")
        let sentinel = Data([0x6b, 0x65, 0x65, 0x70, 0x00, 0xff, 0x0a])
        try manager.createDirectory(atPath: fixture.products, withIntermediateDirectories: true)
        switch staging {
        case .file:
            try sentinel.write(to: URL(fileURLWithPath: oldStaging))
        case .danglingLink:
            try manager.createSymbolicLink(atPath: oldStaging, withDestinationPath: absent)
        case .folder, .failedSigning, .replacedByFolder, .replacedByLink:
            try manager.createDirectory(atPath: oldStaging, withIntermediateDirectories: false)
            try sentinel.write(to: URL(fileURLWithPath: oldStaging + "/note"))
        }

        /// Where a build staged `bundle`: a Tack.app in a folder of its own, directly in the products
        /// folder and readable by its owner alone.
        func expectPrivateStaging(_ bundle: (path: String, folderMode: String)) -> String {
            let stagingFolder = (bundle.path as NSString).deletingLastPathComponent
            #expect((bundle.path as NSString).lastPathComponent == "Tack.app")
            #expect((stagingFolder as NSString).deletingLastPathComponent == fixture.products)
            #expect(bundle.folderMode == "700")
            return stagingFolder
        }

        switch staging {
        case .folder, .file, .danglingLink:
            let first = try fixture.finish(fixture.start("A"))
            let second = try fixture.finish(fixture.start("B"))
            #expect(first == BuildAppResult(status: 0, stdout: app + "\n", stderr: ""))
            #expect(second == BuildAppResult(status: 0, stdout: app + "\n", stderr: ""))
            let bundles = try fixture.signedBundles("A") + fixture.signedBundles("B")
            #expect(bundles.count == 2)
            #expect(Set(bundles.map(\.path)).count == 2)
            for bundle in bundles {
                #expect(entryKind(expectPrivateStaging(bundle)) == "missing")
            }
            #expect(try String(contentsOfFile: app + "/Contents/MacOS/Tack", encoding: .utf8) == "TackApp B\n")
        case .failedSigning:
            let result = try fixture.finish(fixture.start("A", environment: ["SIGN_FAILS": "status"]))
            #expect(result == BuildAppResult(status: 37, stdout: "", stderr: "codesign double: failed with status 37\n"))
            let bundles = try fixture.signedBundles("A")
            #expect(bundles.count == 1)
            for bundle in bundles {
                #expect(entryKind(expectPrivateStaging(bundle)) == "missing")
            }
            #expect(entryKind(app) == "missing")
        case .replacedByFolder, .replacedByLink:
            let replacement = staging == .replacedByFolder ? "replace-with-folder" : "replace-with-link"
            let result = try fixture.finish(fixture.start("A", environment: ["SIGN_FAILS": replacement]))
            let bundles = try fixture.signedBundles("A")
            try #require(bundles.count == 1)
            let stagingFolder = expectPrivateStaging(bundles[0])
            #expect(result == BuildAppResult(
                status: 37, stdout: "",
                stderr: "codesign double: failed with status 37\n"
                    + "scripts/build-app: left \(stagingFolder) in place: it is no longer the folder this build made\n"))
            if staging == .replacedByFolder {
                #expect(entryKind(stagingFolder) == "folder")
                if entryKind(stagingFolder) == "folder" {
                    #expect(try listing(stagingFolder) == ["intruder"])
                }
            } else {
                #expect(entryKind(stagingFolder) == "link")
                if entryKind(stagingFolder) == "link" {
                    #expect(try manager.destinationOfSymbolicLink(atPath: stagingFolder) == fixture.folder.path("elsewhere"))
                    #expect(try listing(fixture.folder.path("elsewhere")) == ["intruder"])
                }
            }
            #expect(entryKind(app) == "missing")
        }

        switch staging {
        case .file:
            #expect(entryKind(oldStaging) == "file")
            if entryKind(oldStaging) == "file" {
                #expect(try fileBytes(oldStaging) == sentinel)
            }
        case .danglingLink:
            #expect(entryKind(oldStaging) == "link")
            if entryKind(oldStaging) == "link" {
                #expect(try manager.destinationOfSymbolicLink(atPath: oldStaging) == absent)
            }
            #expect(entryKind(absent) == "missing")
        case .folder, .failedSigning, .replacedByFolder, .replacedByLink:
            #expect(entryKind(oldStaging) == "folder")
            if entryKind(oldStaging) == "folder" {
                #expect(try listing(oldStaging) == ["note"])
                if entryKind(oldStaging + "/note") == "file" {
                    #expect(try fileBytes(oldStaging + "/note") == sentinel)
                }
            }
        }
    }
    @Test(
        "build-app says it could not read an icon key as a string, naming the staged Info.plist and the key, after plutil's own message",
        arguments: UnreadablePlist.allCases)
    func distinguishesPlistReadFailure(_ unreadable: UnreadablePlist) throws {
        let fixture = try BuildAppFixture(watchdogSeconds: 30)
        defer { fixture.terminate() }
        let substitute = fixture.folder.path("substitute.plist")
        try unreadable.text.write(toFile: substitute, atomically: false, encoding: .utf8)
        let result = try fixture.finish(fixture.start("A", environment: ["PLIST_SUBSTITUTE": substitute]))
        let reads = try fixture.details("A", "plutil")
        try #require(!reads.isEmpty)
        let staged = String(reads[0].dropFirst("read ".count))
        #expect(staged.hasPrefix(fixture.products + "/.Tack.app."))
        #expect(staged.hasSuffix("/Tack.app/Contents/Info.plist"))
        #expect(result == BuildAppResult(
            status: 1, stdout: "",
            stderr: "\(staged): \(unreadable.plutilMessage)\ncould not read \(unreadable.key) from \(staged) as a string\n"))
        #expect(try String(contentsOfFile: fixture.package + "/Sources/TackApp/Info.plist", encoding: .utf8) == infoPlistText())
        #expect(try !fixture.details("A", "xcrun").contains { $0.hasPrefix("actool ") })
    }

    @Test(
        "build-app names the staged Info.plist, the key and the expected AppIcon when an icon key holds another string, and goes on when only the source is wrong",
        arguments: MismatchedPlist.allCases)
    func identifiesStagedPlistAndKey(_ mismatched: MismatchedPlist) throws {
        let fixture = try BuildAppFixture(watchdogSeconds: 30, infoPlist: mismatched.source)
        defer { fixture.terminate() }
        let substitute = fixture.folder.path("substitute.plist")
        try mismatched.staged.write(toFile: substitute, atomically: false, encoding: .utf8)
        let result = try fixture.finish(fixture.start("A", environment: ["PLIST_SUBSTITUTE": substitute]))
        let reads = try fixture.details("A", "plutil")
        try #require(!reads.isEmpty)
        let staged = String(reads[0].dropFirst("read ".count))
        #expect(staged.hasPrefix(fixture.products + "/.Tack.app."))
        #expect(staged.hasSuffix("/Tack.app/Contents/Info.plist"))
        if let key = mismatched.key {
            #expect(result == BuildAppResult(
                status: 1, stdout: "", stderr: "expected \(key) in \(staged) to be the string AppIcon\n"))
        } else {
            #expect(result == BuildAppResult(status: 0, stdout: fixture.products + "/Tack.app\n", stderr: ""))
            #expect(try String(contentsOfFile: fixture.products + "/Tack.app/Contents/Info.plist", encoding: .utf8) == infoPlistText())
        }
    }

    @Test(
        "build-app reports an icon file actool did not leave in place as missing, without blaming actool, and keeps its other icon file checks",
        arguments: IconResourceCase.allCases)
    func reportsMissingResourceWithoutBlame(_ icon: IconResourceCase) throws {
        let fixture = try BuildAppFixture(watchdogSeconds: 30)
        defer { fixture.terminate() }
        let result = try fixture.finish(fixture.start("A", environment: ["ACTOOL_MODE": icon.actoolMode]))
        let compiles = try fixture.details("A", "xcrun").filter { $0.hasPrefix("actool ") }
        try #require(compiles.count == 1)
        let resources = String(compiles[0].dropFirst("actool ".count))
        #expect(resources.hasPrefix(fixture.products + "/.Tack.app."))
        #expect(resources.hasSuffix("/Tack.app/Contents/Resources"))
        switch icon.problem {
        case .none:
            #expect(result == BuildAppResult(status: 0, stdout: fixture.products + "/Tack.app\n", stderr: ""))
        case .some(.actoolFailed):
            #expect(result == BuildAppResult(status: 3, stdout: "", stderr: "actool double: failed with status 3\n"))
        case .some(.file(let name, let problem)):
            #expect(result == BuildAppResult(status: 1, stdout: "", stderr: "\(resources)/\(name) \(problem)\n"))
        }
    }

    @Test("build-app puts Sparkle.framework in the app with its links intact, and without one exits 1 naming its path and leaves the app already there as it was")
    func embedsSparkleOrKeepsTheApp() throws {
        let fixture = try BuildAppFixture(watchdogSeconds: 30)
        defer { fixture.terminate() }
        let app = fixture.products + "/Tack.app"
        let built = try fixture.finish(fixture.start("A"))
        #expect(built == BuildAppResult(status: 0, stdout: app + "\n", stderr: ""))
        let builtApp = try #require(deviceAndInode(app))
        let refused = try fixture.finish(fixture.start("B", environment: ["SPARKLE_MISSING": "1"]))
        #expect(refused == BuildAppResult(
            status: 1, stdout: "", stderr: "\(fixture.products)/Sparkle.framework is missing or not a folder\n"))
        // What A built, the framework included, is still there after B.
        #expect(deviceAndInode(app) == builtApp)
        #expect(try String(contentsOfFile: app + "/Contents/MacOS/Tack", encoding: .utf8) == "TackApp A\n")
        let framework = app + "/Contents/Frameworks/Sparkle.framework"
        for (link, target) in [
            ("Versions/Current", "B"), ("Sparkle", "Versions/Current/Sparkle"), ("Resources", "Versions/Current/Resources"),
        ] {
            #expect(try FileManager.default.destinationOfSymbolicLink(atPath: framework + "/" + link) == target)
        }
        #expect(try String(contentsOfFile: framework + "/Sparkle", encoding: .utf8) == "Sparkle A\n")
    }

    @Test(
        "build-app refuses a lock path that is a FIFO, a folder or a link before it runs lockf or compiles, and leaves the entry as it was",
        arguments: LockEntry.allCases)
    func refusesUnsafeLockPaths(_ entry: LockEntry) throws {
        for lock in try BuildAppFixture.lockPaths() {
            let seconds: Double = entry == .regularFile ? 30 : 3
            let fixture = try BuildAppFixture(watchdogSeconds: seconds)
            defer { fixture.terminate() }
            let manager = FileManager.default
            let path = fixture.package + "/" + lock
            let target = fixture.folder.path("lock-target")
            try manager.createDirectory(
                atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            var reader: Int32 = -1
            defer { if reader >= 0 { close(reader) } }
            switch entry {
            case .regularFile:
                #expect(manager.createFile(atPath: path, contents: nil))
            case .fifoWithoutReader, .fifoWithReader:
                #expect(mkfifo(path, 0o644) == 0)
                if entry == .fifoWithReader {
                    reader = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
                    #expect(reader >= 0)
                }
            case .folder:
                try manager.createDirectory(atPath: path, withIntermediateDirectories: false)
                #expect(manager.createFile(atPath: path + "/content", contents: Data("content\n".utf8)))
            case .linkToRegularFile:
                #expect(manager.createFile(atPath: target, contents: Data("target\n".utf8)))
                try manager.createSymbolicLink(atPath: path, withDestinationPath: target)
            case .danglingLink:
                try manager.createSymbolicLink(atPath: path, withDestinationPath: target)
            }
            let result = try fixture.finish(fixture.start("A"))
            switch entry {
            case .regularFile:
                #expect(result == BuildAppResult(status: 0, stdout: fixture.products + "/Tack.app\n", stderr: ""))
                #expect(entryKind(path) == "file")
                continue
            case .fifoWithoutReader, .fifoWithReader:
                #expect(entryKind(path) == "fifo")
            case .folder:
                #expect(entryKind(path) == "folder")
                #expect(try listing(path) == ["content"])
            case .linkToRegularFile, .danglingLink:
                #expect(entryKind(path) == "link")
                #expect(try manager.destinationOfSymbolicLink(atPath: path) == target)
                if entry == .linkToRegularFile {
                    #expect(try fileBytes(target) == Data("target\n".utf8))
                } else {
                    #expect(entryKind(target) == "missing")
                }
            }
            #expect(result == BuildAppResult(
                status: 1, stdout: "", stderr: "scripts/build-app: will not lock \(path): \(entry.refusal)\n"))
            #expect(try fixture.details("A", "lockf").isEmpty)
            #expect(try !fixture.compiled("A"))
        }
    }

    @Test(
        "A second build waits for the first through its checks and printed path, even after the products folder's lock or a lock file was removed",
        arguments: LockLoss.allCases)
    func keepsOneLockAcrossProductsCleanup(_ loss: LockLoss) throws {
        let removals: [String?] = loss == .productsCleanup ? [nil] : try BuildAppFixture.lockPaths()
        for removed in removals {
            let fixture = try BuildAppFixture(watchdogSeconds: 30)
            defer { fixture.terminate() }
            let app = fixture.products + "/Tack.app"
            let waiting = "scripts/build-app: waiting for the other debug build in \(fixture.package) to finish\n"
            let pause = fixture.barrier("pause-A")
            let runA = try fixture.start("A", environment: ["PAUSE_VERIFY": pause.prefix])
            try fixture.waitUntil("A reaches its first verification") { entryKind(pause.reached) == "file" }
            let removedPath = removed.map { fixture.package + "/" + $0 }
            if let removedPath {
                #expect(entryKind(removedPath) == "file")
                try FileManager.default.removeItem(atPath: removedPath)
            } else {
                // What cleaning the products folder takes, if a lock is there.
                let productsLock = fixture.products + "/.Tack.app.lock"
                if entryKind(productsLock) != "missing" { try FileManager.default.removeItem(atPath: productsLock) }
                // A build whose products query fails stops before it reaches the lock.
                let runC = try fixture.start("C", environment: ["SWIFT_QUERY_FAILS": "1"])
                #expect(try fixture.finish(runC) == BuildAppResult(
                    status: 1, stdout: "", stderr: "swift double: products query failed\n"))
            }
            let runB = try fixture.start("B", environment: ["OBSERVE": removed == nil ? runA.stdoutPath : runA.stderrPath])
            try fixture.waitUntil("B waits, compiles or exits") {
                try fixture.stderr(runB) == waiting || fixture.compiled("B") || fixture.exitStatus(runB) != nil
            }
            #expect(try !fixture.compiled("B"), "B compiled while A was paused before its checks")
            #expect(try fixture.stderr(runB) == waiting)
            fixture.release(pause)
            let resultA = try fixture.finish(runA)
            let resultB = try fixture.finish(runB)
            #expect(resultB == BuildAppResult(status: 0, stdout: app + "\n", stderr: waiting))
            let verifiedA = try fixture.verifications("A")
            let verifiedB = try fixture.verifications("B")
            if let removedPath {
                let lost = "scripts/build-app: \(removedPath) is no longer the file this build locked\n"
                #expect(resultA == BuildAppResult(status: 1, stdout: "", stderr: lost))
                // B compiled only after A had stopped.
                #expect(try fixture.details("B", "swift").contains("compile debug observed=" + lost.replacingOccurrences(of: "\n", with: "\\n")))
                #expect(verifiedA.map(\.marker) == ["tack A"])
            } else {
                #expect(resultA == BuildAppResult(status: 0, stdout: app + "\n", stderr: ""))
                // B compiled only after A had printed its path.
                #expect(try fixture.details("B", "swift").contains("compile debug observed=\(app)\\n"))
                #expect(verifiedA.map(\.marker) == ["tack A", "TackApp A"])
                #expect(verifiedA.map(\.path) == [app + "/Contents/Helpers/tack", app])
                if verifiedA.count == 2, verifiedB.count == 2 {
                    #expect(verifiedA[1].identity != verifiedB[1].identity)
                }
            }
            #expect(verifiedB.map(\.marker) == ["tack B", "TackApp B"])
            #expect(verifiedB.map(\.path) == [app + "/Contents/Helpers/tack", app])
            #expect(try String(contentsOfFile: app + "/Contents/MacOS/Tack", encoding: .utf8) == "TackApp B\n")
            #expect(try String(contentsOfFile: app + "/Contents/Helpers/tack", encoding: .utf8) == "tack B\n")
        }
    }

    @Test(
        "No process a build leaves running holds its locks, no tool but lockf sees a lock descriptor, and a build waits a bounded time for a held lock",
        arguments: LockHolding.allCases)
    func boundsWaitAndPreventsLockInheritance(_ holding: LockHolding) throws {
        let locks = try BuildAppFixture.lockPaths()
        switch holding {
        case .descendantOutlivesBuild:
            let fixture = try BuildAppFixture(watchdogSeconds: 15)
            defer { fixture.terminate() }
            let app = fixture.products + "/Tack.app"
            let parked = fixture.folder.path("parked.pid")
            let resultA = try fixture.finish(fixture.start("A", environment: ["PARK_DESCENDANT": parked]))
            #expect(resultA == BuildAppResult(status: 0, stdout: app + "\n", stderr: ""))
            let descendant = try #require(pid_t(String(contentsOfFile: parked, encoding: .utf8).dropLast()))
            #expect(kill(descendant, 0) == 0)
            let resultB = try fixture.finish(fixture.start("B"))
            #expect(resultB == BuildAppResult(status: 0, stdout: app + "\n", stderr: ""))
            #expect(try fixture.compiled("B"))
            #expect(kill(descendant, 0) == 0, "the descendant A left running exited before B finished")
        case .toolDescriptors:
            let fixture = try BuildAppFixture(watchdogSeconds: 30)
            defer { fixture.terminate() }
            let result = try fixture.finish(fixture.start("A", environment: ["FIXTURE_AUDIT": "1"]))
            #expect(result == BuildAppResult(status: 0, stdout: fixture.products + "/Tack.app\n", stderr: ""))
            let lockIdentities = Set(locks.compactMap { deviceAndInode(fixture.package + "/" + $0) })
            #expect(lockIdentities.count == locks.count)
            let audits = try fixture.events().filter { $0.label == "A" && $0.detail.hasPrefix("fds") }
            #expect(Set(audits.map(\.tool)).isSuperset(of: [
                "realpath", "swift", "stat", "lockf", "mkdir", "mktemp", "cp", "plutil", "xcrun", "iconutil", "rm",
                "assetutil", "codesign", "mv", "rmdir",
            ]))
            for audit in audits {
                let inherited = audit.detail.split(separator: " ").dropFirst().map { String($0.split(separator: "=")[1]) }
                let held = inherited.filter { lockIdentities.contains($0) }
                if audit.tool == "lockf" {
                    #expect(held.count == 1, "lockf saw these lock descriptors: \(audit.detail)")
                } else {
                    #expect(held.isEmpty, "\(audit.tool) inherited a lock descriptor: \(audit.detail)")
                }
            }
        case .heldPastDeadline, .releasedEarly:
            for lock in holding == .heldPastDeadline ? locks : [locks[0]] {
                let fixture = try BuildAppFixture(watchdogSeconds: 15)
                defer { fixture.terminate() }
                let path = fixture.package + "/" + lock
                let waiting = "scripts/build-app: waiting for the other debug build in \(fixture.package) to finish\n"
                let holder = open(path, O_WRONLY | O_CREAT | O_APPEND | O_CLOEXEC, 0o644)
                try #require(holder >= 0)
                defer { close(holder) }
                #expect(flock(holder, LOCK_EX | LOCK_NB) == 0)
                if holding == .heldPastDeadline {
                    let result = try fixture.finish(fixture.start("A", environment: ["LOCKF_WAIT_SECONDS": "1"]))
                    #expect(result == BuildAppResult(
                        status: 75, stdout: "",
                        stderr: waiting + "scripts/build-app: gave up after waiting 60 seconds for \(path) (lockf status 75)\n"))
                    #expect(try !fixture.compiled("A"))
                } else {
                    let run = try fixture.start("A")
                    try fixture.waitUntil("A waits for the held lock") { try fixture.stderr(run) == waiting }
                    #expect(flock(holder, LOCK_UN) == 0)
                    #expect(try fixture.finish(run) == BuildAppResult(
                        status: 0, stdout: fixture.products + "/Tack.app\n", stderr: waiting))
                }
                let asked = try fixture.details("A", "lockf")
                #expect(!asked.contains { $0.hasSuffix(" timeout=none") }, "lockf was asked to wait without a bound: \(asked)")
                #expect(asked.contains("lock \(path) timeout=60"))
            }
        case .lockfFails:
            let fixture = try BuildAppFixture(watchdogSeconds: 15)
            defer { fixture.terminate() }
            let result = try fixture.finish(fixture.start("A", environment: ["LOCKF_FAILS": "71"]))
            #expect(result == BuildAppResult(
                status: 71, stdout: "",
                stderr: "scripts/build-app: lockf could not lock \(fixture.package + "/" + locks[0]) (status 71)\n"))
            #expect(try !fixture.compiled("A"))
        }
    }

}
