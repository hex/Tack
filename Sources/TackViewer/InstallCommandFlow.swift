import Darwin
import Foundation
import TackCore

/// One installation at a time. The caller keeps the CommandLink that gave the plan and runs
/// the work off the main thread. Each answer belongs to the presentation that asked for it.
public struct InstallCommandFlow: ~Copyable, Sendable {
    public static let title = "Install tack command"

    /// The resolved bundle and home folders, and the absolute paths from the current CommandLink.
    public struct Paths: Equatable, Sendable {
        public let bundle: String
        public let home: String
        public let helper: String
        public let link: String

        public init(bundle: String, home: String, helper: String, link: String) {
            self.bundle = bundle
            self.home = home
            self.helper = helper
            self.link = link
        }

        /// A volume can distinguish names that Swift considers equal.
        public static func == (lhs: Self, rhs: Self) -> Bool {
            lhs.bundle.utf8.elementsEqual(rhs.bundle.utf8) && lhs.home.utf8.elementsEqual(rhs.home.utf8)
                && lhs.helper.utf8.elementsEqual(rhs.helper.utf8) && lhs.link.utf8.elementsEqual(rhs.link.utf8)
        }

        fileprivate var allowed: Bool {
            guard bundle.hasPrefix("/"), home.hasPrefix("/") else { return false }
            for path in [bundle, home] {
                let parts = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                guard !parts.contains(where: { $0.isEmpty || $0 == "." || $0 == ".." }) else { return false }
            }
            return bundle.utf8.starts(with: "/Applications/".utf8)
                || bundle.utf8.starts(with: "\(home)/Applications/".utf8)
        }

        fileprivate func matches(_ plan: LinkPlan) -> Bool {
            helper.utf8.elementsEqual(plan.helper.utf8) && link.utf8.elementsEqual(plan.link.utf8)
        }

        fileprivate var lines: [String] { ["Command: \(helper)", "Link: \(link)"] }
    }

    public enum Button: String, Sendable {
        case install = "Install"
        case verify = "Verify"
        case cancel = "Cancel"
        case done = "Done"
        case copyInstructions = "Copy Instructions"
        case reveal = "Reveal"
    }

    /// The panel's heading and the paths it shows separately while asking for permission.
    public enum Step: Equatable, Sendable {
        case working
        case asking(folders: [String], words: [String])
        case verified
        case cancelled
        case stopped
    }

    /// The text to show together. Empty output still has a Details disclosure.
    public struct Presentation: Equatable, Sendable {
        public let id = UUID()
        public let title = InstallCommandFlow.title
        public let paths: Paths
        public let step: Step
        public let lines: [String]
        public let buttons: [Button]
        public let details: String?
        fileprivate var manualAlternative = false

        public var instructions: String? {
            guard buttons.contains(.copyInstructions) else { return nil }
            var lines = paths.lines + [
                "In Terminal, run command -v tack. Check type -a tack for aliases and other commands.",
                "Expect \(paths.link). Finder cannot know your shell’s PATH.",
                "If you use Homebrew’s link, keep it.",
            ]
            if buttons.contains(.reveal) {
                lines.append("Leave the existing command alone. You can put a link to this helper in another writable folder on your PATH.")
            } else if manualAlternative {
                lines.append("You can put a link to this helper in another writable folder on your PATH.")
            }
            lines += [
                "If the command is missing or shadowed, use this for the current session:",
                #"export PATH="$HOME/.local/bin:$PATH""#,
                "To keep this change, add the line once to ~/.zshrc for interactive zsh or ~/.bashrc for non-login bash.",
                "For login bash, use the first readable file among ~/.bash_profile, ~/.bash_login and ~/.profile unless it sources the configured ~/.bashrc.",
                "Check again in a fresh shell.",
            ]
            return lines.joined(separator: "\n")
        }

        public func copied(_ success: Bool) -> String {
            success ? "Instructions copied." : "Couldn’t copy the instructions."
        }

        public var revealFailure: String { "Couldn’t reveal \(paths.link)." }
    }

    /// Only an answer to the current plan gives the worker permission to apply it.
    public struct Approval: Equatable, Sendable {
        public let id: UUID
        public let plan: LinkPlan

        fileprivate init(id: UUID, plan: LinkPlan) {
            self.id = id
            self.plan = plan
        }
    }

    public enum Effect: Equatable, Sendable {
        case show(Presentation)
        case preflight(UUID, Paths)
        case install(Approval)
        case verify(UUID)
    }

    private enum Phase: Sendable {
        case checking
        case asking(LinkPlan)
        case installing(Approval)
        case verifying(LinkInstalled)
        case finished
    }

    private var phase = Phase.finished
    public private(set) var presentation: Presentation?
    public var busy: Bool { presentation != nil }

    public init() {}

    /// No attempt starts in bench mode or while one is under way, also when invoked directly.
    public mutating func start(bench: Bool, paths: Paths) -> [Effect] {
        guard !bench, !busy else { return [] }
        return check(paths)
    }

    private mutating func check(_ paths: Paths) -> [Effect] {
        guard paths.allowed else {
            return finish(paths, ["Move Tack to Applications or ~/Applications and open it there."])
        }
        let screen = Presentation(paths: paths, step: .working, lines: ["Checking installation…"], buttons: [], details: nil)
        phase = .checking
        presentation = screen
        return [.show(screen), .preflight(screen.id, paths)]
    }

    public mutating func preflight(_ result: Result<LinkPlan, CommandLinkError>, for id: UUID, current: Paths) -> [Effect] {
        guard case .checking = phase, let shown = presentation, shown.id == id else { return [] }
        guard shown.paths == current else { return check(current) }
        switch result {
        case .success(let plan): return ask(plan, at: current, changed: false)
        case .failure(let error): return refused(error, at: current)
        }
    }

    private mutating func ask(_ plan: LinkPlan, at paths: Paths, changed: Bool, warning: [String] = []) -> [Effect] {
        guard paths.matches(plan) else { return check(paths) }
        var lines = changed ? [CommandLinkError.planChanged(plan).installationMessage] : []
        lines += warning
        var words = lines + [paths.lines[0]]
        lines += paths.lines
        var newFolders: [String] = []
        let buttons: [Button]
        switch plan.work {
        case .create(let folders):
            newFolders = folders
            lines += folders.isEmpty ? ["No folders needed."] : ["Create these folders:"] + folders
            if folders.isEmpty { words.append("No folders needed.") }
            let consent = ["Create the link?", "Keep Tack in this location. Updates here keep the link working."]
            lines += consent
            words += consent
            buttons = [.install, .cancel]
        case .alreadyInstalled:
            let question = "This link already points to Tack. Verify it?"
            lines.append(question)
            words.append(question)
            buttons = [.verify, .cancel]
        }
        let screen = Presentation(paths: paths, step: .asking(folders: newFolders, words: words), lines: lines, buttons: buttons, details: nil)
        phase = .asking(plan)
        presentation = screen
        return [.show(screen)]
    }

    /// A changed location or command needs its own preflight and its own answer.
    public mutating func answer(_ button: Button, for id: UUID, current: Paths) -> [Effect] {
        guard case .asking(let plan) = phase, let shown = presentation, shown.id == id,
              shown.buttons.contains(button) else { return [] }
        if button == .cancel { return closed(id) }
        guard current == shown.paths, current.matches(plan) else { return check(current) }
        let text = button == .verify ? "Checking link…" : "Installing…"
        let screen = Presentation(paths: current, step: .working, lines: [text], buttons: [], details: nil)
        let approval = Approval(id: screen.id, plan: plan)
        phase = .installing(approval)
        presentation = screen
        return [.show(screen), .install(approval)]
    }

    /// The worker found different paths before calling install. The approval is spent.
    public mutating func changed(to paths: Paths, before approval: Approval) -> [Effect] {
        guard case .installing(let pending) = phase, pending.id == approval.id,
              presentation?.paths != paths else { return [] }
        return check(paths)
    }

    public mutating func installed(_ result: Result<LinkInstalled, CommandLinkError>, for approval: Approval) -> [Effect] {
        guard case .installing(let pending) = phase, pending.id == approval.id, let paths = presentation?.paths else { return [] }
        switch result {
        case .success(let history):
            let screen = Presentation(paths: paths, step: .working, lines: [history.report, "Verifying command…"], buttons: [], details: nil)
            phase = .verifying(history)
            presentation = screen
            return [.show(screen), .verify(screen.id)]
        case .failure(let error):
            var warning: [String] = []
            if case .create(let folders) = pending.plan.work, !folders.isEmpty {
                warning = ["Some approved folders may remain. Tack didn’t remove them."]
            }
            if case .planChanged(let plan) = error { return ask(plan, at: paths, changed: true, warning: warning) }
            return refused(error, at: paths, warning: warning)
        }
    }

    /// Closing a question cancels it. Closing the owner during approved work leaves that work running.
    /// Dismissing the result lets another attempt start.
    public mutating func closed(_ id: UUID) -> [Effect] {
        guard let screen = presentation, screen.id == id else { return [] }
        switch phase {
        case .checking, .asking: return finish(screen.paths, ["Installation cancelled."], step: .cancelled)
        case .installing, .verifying: return []
        case .finished:
            presentation = nil
            return []
        }
    }

    private mutating func refused(_ error: CommandLinkError, at paths: Paths, warning: [String] = []) -> [Effect] {
        let buttons: [Button]
        switch error {
        case .occupied: buttons = [.reveal, .copyInstructions, .done]
        case .unsafeParent, .lookup, .create: buttons = [.done, .copyInstructions]
        case .missingHelper, .notExecutable, .planChanged: buttons = [.done]
        }
        return finish(paths, [error.installationMessage] + warning, buttons: buttons, manualAlternative: true)
    }

    private mutating func finish(_ paths: Paths, _ lines: [String], buttons: [Button] = [.done], details: String? = nil,
                                 manualAlternative: Bool = false, step: Step = .stopped) -> [Effect] {
        let result = Presentation(paths: paths, step: step,
                                  lines: paths.lines + lines, buttons: buttons, details: details, manualAlternative: manualAlternative)
        phase = .finished
        presentation = result
        return [.show(result)]
    }
}

extension CommandLinkError {
    fileprivate var installationMessage: String {
        switch self {
        case .missingHelper(let path): "Tack’s command is missing at \(path)."
        case .notExecutable(let path): "\(path) must be a regular executable file. Links and folders can’t be used."
        case .unsafeParent(let path): "\(path) is a link or isn’t a folder. Tack won’t install through it."
        case .occupied(let path): "Something already exists at \(path). Tack left it alone."
        case .lookup(let path, let number): "Couldn’t inspect \(path). \(InstallCommandFlow.diagnostic(errno: number))"
        case .create(let path, let number): "Couldn’t create \(path). \(InstallCommandFlow.diagnostic(errno: number))"
        case .planChanged: "The installation plan changed. Review it again."
        }
    }

    fileprivate var conflict: Bool {
        if case .occupied = self { return true }
        return false
    }
}

extension InstallCommandFlow {
    public static func diagnostic(errno number: Int32) -> String {
        "\(String(cString: strerror(number))) (errno \(number))"
    }
}

extension LinkInstalled {
    fileprivate var report: String {
        switch self {
        case .created: "Tack created the link."
        case .alreadyInstalled: "The link was already there."
        }
    }
}

extension InstallCommandFlow {
    /// The diagnostic for a board operation, including one that failed while preparing the fixture.
    public static func diagnostic(_ error: TackError) -> String { "\(error.code): \(error.message)" }

    /// The worker reports cleanup with the check so there is only one final presentation.
    public mutating func fixtureFailed(_ error: String, for id: UUID, cleanup: (path: String, error: String)? = nil) -> [Effect] {
        guard case .verifying(let history) = phase, let shown = presentation, shown.id == id else { return [] }
        let lines = [history.report, "Couldn’t prepare the test board. \(error)", "Link state wasn’t checked.", "Installation wasn’t verified."]
        return finish(shown.paths, lines + cleanupWarning(cleanup), buttons: [.done, .copyInstructions])
    }

    /// What ran and what the link points to are independent. Only a fresh listing and a matching
    /// link together verify the installation.
    public mutating func verified(_ result: LinkVerification, for id: UUID, cleanup: (path: String, error: String)? = nil) -> [Effect] {
        guard case .verifying(let history) = phase, let shown = presentation, shown.id == id else { return [] }
        let paths = shown.paths
        var lines = [history.report]
        var details: String?
        var fresh = false
        var conflict = false
        switch result.outcome {
        case .listed(let listing):
            details = listing.text
            fresh = listing.isFresh
            lines.append(fresh ? "Test board listed correctly." :
                "Unexpected test board. Revision \(listing.revision), rounds \(listing.rounds), marks \(listing.marks). Expected 0, 0, 0.")
        case .notAListing(let output):
            lines.append("The command exited successfully but didn’t list this test board.")
            details = output
        case .notRun(let error):
            lines += ["The check didn’t run.", error.installationMessage]
            conflict = error.conflict
        case .failed(let status, let stderr):
            lines.append("The command exited with status \(status).")
            details = stderr
        case .timedOut:
            lines.append("The check timed out after 30 seconds.")
        case .runFailed(let error):
            lines.append("Couldn’t run the check. \(Self.diagnostic(error))")
        }

        switch result.link {
        case .installed: lines.append("The link points to \(paths.helper).")
        case .absent: lines.append("The link is missing at \(paths.link).")
        case .occupied:
            conflict = true
            lines.append("Something else is at \(paths.link). Leave it alone.")
        case .unknown(let error):
            conflict = conflict || error.conflict
            lines += ["Couldn’t check the link.", error.installationMessage]
        }
        if fresh && result.link == .installed {
            switch history {
            case .created: lines.append("Link created. In Terminal, run command -v tack.")
            case .alreadyInstalled: lines.append("Already installed. In Terminal, run command -v tack.")
            }
        } else {
            lines.append("Installation wasn’t verified.")
        }
        var buttons: [Button] = [.done, .copyInstructions]
        if conflict { buttons.append(.reveal) }
        return finish(paths, lines + cleanupWarning(cleanup), buttons: buttons, details: details,
                      step: fresh && result.link == .installed ? .verified : .stopped)
    }

    private func cleanupWarning(_ failure: (path: String, error: String)?) -> [String] {
        guard let failure else { return [] }
        return ["Couldn’t remove the test files at \(failure.path). \(failure.error)"]
    }
}
