import Darwin
import Foundation
@testable import TackCore
import TackViewer
import Testing

private typealias Flow = InstallCommandFlow
private let helperPath = "/Applications/Tack.app/Contents/Helpers/tack"
private let linkPath = "/Users/test/.local/bin/tack"
private let locations = Flow.Paths(bundle: "/Applications/Tack.app", home: "/Users/test", helper: helperPath, link: linkPath)
private let headings = ["Command: /Applications/Tack.app/Contents/Helpers/tack", "Link: /Users/test/.local/bin/tack"]
private let linkOnly = LinkPlan(link: linkPath, helper: helperPath, work: .create(folders: []))
private let fresh = BoardListing(text: "fixture", revision: 0, rounds: 0, marks: 0)

private enum MissingEffect: Error {
    case presentation, install
}

private func screen(_ effects: [Flow.Effect]) throws -> Flow.Presentation {
    guard case .show(let shown) = effects.first else { throw MissingEffect.presentation }
    return shown
}

private func checking(_ effects: [Flow.Effect], at paths: Flow.Paths = locations) throws -> UUID {
    let shown = try screen(effects)
    #expect(shown.title == "Install tack command")
    #expect(shown.lines == ["Checking installation…"])
    #expect(shown.buttons == [])
    #expect(effects == [.show(shown), .preflight(shown.id, paths)])
    return shown.id
}

private func begin(_ flow: inout Flow, _ plan: LinkPlan = linkOnly) throws -> Flow.Presentation {
    let id = try checking(flow.start(bench: false, paths: locations))
    let effects = flow.preflight(.success(plan), for: id, current: locations)
    let shown = try screen(effects)
    #expect(effects == [.show(shown)])
    return shown
}

private func approve(_ flow: inout Flow, _ shown: Flow.Presentation, _ plan: LinkPlan = linkOnly,
                     pressing button: Flow.Button = .install) throws -> Flow.Approval {
    let effects = flow.answer(button, for: shown.id, current: locations)
    let progress = try screen(effects)
    guard case .install(let approval) = effects.last else { throw MissingEffect.install }
    #expect(progress.lines == [button == .install ? "Installing…" : "Checking link…"])
    #expect(effects == [.show(progress), .install(approval)])
    #expect(approval.plan == plan)
    let twice = flow.answer(button, for: shown.id, current: locations)
    #expect(twice == [])
    return approval
}

private func verifying(_ flow: inout Flow, _ approval: Flow.Approval, _ result: LinkInstalled) throws -> UUID {
    let effects = flow.installed(.success(result), for: approval)
    let progress = try screen(effects)
    #expect(progress.lines == [result == .created ? "Tack created the link." : "The link was already there.", "Verifying command…"])
    #expect(effects == [.show(progress), .verify(progress.id)])
    let replay = flow.installed(.success(result), for: approval)
    #expect(replay == [])
    return progress.id
}

@Test("Installation requires a resolved Applications descendant and runs one attempt at a time")
func installStartPolicy() throws {
    var flow = Flow()
    let blocked = flow.start(bench: true, paths: locations)
    #expect(blocked == [])
    for path in ["/Volumes/Test/Tack.app", "build/Tack.app", "/private/var/AppTranslocation/X/Tack.app",
                 "/Applications-old/Tack.app", "/Applications/../tmp/Tack.app", "/Applications",
                 "/Users/other/Applications/Tack.app", "/Users/test/Applications2/Tack.app"] {
        let paths = Flow.Paths(bundle: path, home: "/Users/test", helper: path + "/Contents/Helpers/tack", link: linkPath)
        let effects = flow.start(bench: false, paths: paths)
        let refused = try screen(effects)
        #expect(effects == [.show(refused)])
        #expect(refused.lines.last == "Move Tack to Applications or ~/Applications and open it there.")
        #expect(refused.buttons == [.done])
        _ = flow.closed(refused.id)
    }
    for path in ["/Applications/Tack.app", "/Applications/Tools/Tack.app", "/Users/test/Applications/Tools/Tack.app"] {
        let paths = Flow.Paths(bundle: path, home: "/Users/test", helper: path + "/Contents/Helpers/tack", link: linkPath)
        let id = try checking(flow.start(bench: false, paths: paths), at: paths)
        let busy = flow.start(bench: false, paths: paths)
        #expect(busy == [])
        let cancelled = try screen(flow.closed(id))
        #expect(cancelled.lines.last == "Installation cancelled.")
        let late = flow.preflight(.success(linkOnly), for: id, current: paths)
        #expect(late == [])
        _ = flow.closed(cancelled.id)
    }
}

@Test("Only the current plan and the same paths authorize installation, once")
func installConsent() throws {
    var flow = Flow()
    let plan = LinkPlan(link: linkPath, helper: helperPath, work: .create(folders: ["/Users/test/.local", "/Users/test/.local/bin"]))
    let first = try begin(&flow, plan)
    let consent = ["Create the link?", "Keep Tack in this location. Updates here keep the link working."]
    #expect(first.lines == headings + ["Create these folders:", "/Users/test/.local", "/Users/test/.local/bin"] + consent)
    #expect(first.buttons == [.install, .cancel])
    let wrong = flow.answer(.verify, for: first.id, current: locations)
    #expect(wrong == [])
    let cancelled = flow.answer(.cancel, for: first.id, current: locations)
    let end = try screen(cancelled)
    #expect(cancelled == [.show(end)])
    #expect(end.lines == headings + ["Installation cancelled."])
    #expect(end.step == .cancelled)
    #expect(end.buttons == [.done])
    let blocked = flow.start(bench: false, paths: locations)
    #expect(blocked == [])
    _ = flow.closed(end.id)
    let second = try begin(&flow)
    let late = flow.answer(.install, for: first.id, current: locations)
    #expect(late == [])
    #expect(second.lines == headings + ["No folders needed."] + consent)
    let approval = try approve(&flow, second)
    let closed = flow.closed(approval.id)
    #expect(closed == [])
    _ = try verifying(&flow, approval, .created)

    for changed in [
        Flow.Paths(bundle: locations.bundle, home: "/Users/other", helper: helperPath, link: "/Users/other/.local/bin/tack"),
        Flow.Paths(bundle: locations.bundle, home: locations.home, helper: "/Applications/New.app/Contents/Helpers/tack", link: linkPath),
        Flow.Paths(bundle: "/Applications/Tools/Tack.app", home: locations.home, helper: helperPath, link: linkPath),
    ] {
        var other = Flow()
        let shown = try begin(&other)
        let next = other.answer(.install, for: shown.id, current: changed)
        let id = try checking(next, at: changed)
        #expect(id != shown.id)
    }

    var moved = Flow()
    let shown = try begin(&moved)
    let accepted = try approve(&moved, shown)
    let newHome = Flow.Paths(bundle: locations.bundle, home: "/Users/new", helper: helperPath, link: "/Users/new/.local/bin/tack")
    let next = moved.changed(to: newHome, before: accepted)
    _ = try checking(next, at: newHome)
    let obsolete = moved.installed(.success(.created), for: accepted)
    #expect(obsolete == [])

    var bytes = Flow()
    let composed = Flow.Paths(bundle: locations.bundle, home: locations.home, helper: "/Applications/Café/tack", link: linkPath)
    let initial = try checking(bytes.start(bench: false, paths: composed), at: composed)
    let different = LinkPlan(link: linkPath, helper: "/Applications/Cafe\u{301}/tack", work: .alreadyInstalled)
    let again = bytes.preflight(.success(different), for: initial, current: composed)
    let repeated = try checking(again, at: composed)
    #expect(repeated != initial)
}

@Test("Changed plans require new consent and the install result supplies the history")
func installReconfirmation() throws {
    let notice = ["The installation plan changed. Review it again."]
    var flow = Flow()
    let first = try begin(&flow)
    let accepted = try approve(&flow, first)
    let more = LinkPlan(link: linkPath, helper: helperPath, work: .create(folders: ["/Users/test/.local/bin"]))
    let revision = flow.installed(.failure(.planChanged(more)), for: accepted)
    let revised = try screen(revision)
    #expect(revision == [.show(revised)])
    #expect(revised.lines == notice + headings + ["Create these folders:", "/Users/test/.local/bin",
        "Create the link?", "Keep Tack in this location. Updates here keep the link working."])
    #expect(revised.buttons == [.install, .cancel])
    let stale = flow.answer(.install, for: first.id, current: locations)
    #expect(stale == [])
    let cancel = flow.answer(.cancel, for: revised.id, current: locations)
    let end = try screen(cancel)
    #expect(cancel == [.show(end)])
    #expect(end.lines.last == "Installation cancelled.")
    _ = flow.closed(end.id)

    let existing = LinkPlan(link: linkPath, helper: helperPath, work: .alreadyInstalled)
    let next = try begin(&flow)
    let apply = try approve(&flow, next)
    let changed = flow.installed(.failure(.planChanged(existing)), for: apply)
    let repeatPlan = try screen(changed)
    #expect(changed == [.show(repeatPlan)])
    #expect(repeatPlan.lines == notice + headings + ["This link already points to Tack. Verify it?"])
    #expect(repeatPlan.buttons == [.verify, .cancel])
    let wrong = flow.answer(.install, for: repeatPlan.id, current: locations)
    #expect(wrong == [])
    let verify = try approve(&flow, repeatPlan, existing, pressing: .verify)
    _ = try verifying(&flow, verify, .alreadyInstalled)

    var race = Flow()
    let link = try begin(&race)
    let agreed = try approve(&race, link)
    let id = try verifying(&race, agreed, .alreadyInstalled)
    let result = LinkVerification(outcome: .listed(fresh), link: .installed)
    let effects = race.verified(result, for: id)
    let done = try screen(effects)
    #expect(effects == [.show(done)])
    #expect(done.lines == headings + ["The link was already there.", "Test board listed correctly.",
        "The link points to /Applications/Tack.app/Contents/Helpers/tack.", "Already installed. In Terminal, run command -v tack."])
    #expect(done.step == .verified)
    let duplicate = race.verified(result, for: id)
    #expect(duplicate == [])
}

private func ready(_ flow: inout Flow) throws -> UUID {
    let choice = try begin(&flow)
    let accepted = try approve(&flow, choice)
    return try verifying(&flow, accepted, .created)
}

@Test("A fresh listing and a matching final link are both needed, whatever install did")
func installVerdict() throws {
    let installed = "The link points to /Applications/Tack.app/Contents/Helpers/tack."
    let passed = "Link created. In Terminal, run command -v tack."
    let failed = "Installation wasn’t verified."
    let history = headings + ["Tack created the link."]
    let normal: [Flow.Button] = [.done, .copyInstructions]
    let states: [(LinkState, [String], String, [Flow.Button])] = [
        (.installed, [installed], passed, normal),
        (.absent, ["The link is missing at /Users/test/.local/bin/tack."], failed, normal),
        (.occupied, ["Something else is at /Users/test/.local/bin/tack. Leave it alone."], failed, [.done, .copyInstructions, .reveal]),
        (.unknown(.lookup(path: linkPath, errno: EACCES)), ["Couldn’t check the link.",
            "Couldn’t inspect /Users/test/.local/bin/tack. Permission denied (errno 13)"], failed, normal),
    ]
    for (state, lines, verdict, buttons) in states {
        var flow = Flow()
        let id = try ready(&flow)
        let effects = flow.verified(LinkVerification(outcome: .listed(fresh), link: state), for: id)
        let shown = try screen(effects)
        #expect(effects == [.show(shown)])
        let expected = history + ["Test board listed correctly."] + lines + [verdict]
        #expect(shown.lines == expected)
        #expect(shown.details == "fixture")
        #expect(shown.buttons == buttons)
        #expect(shown.step == (state == .installed ? .verified : .stopped))
    }

    let outcomes: [(VerificationOutcome, [String], String?)] = [
        (.listed(BoardListing(text: "fixture", revision: 1, rounds: 0, marks: 0)),
         ["Unexpected test board. Revision 1, rounds 0, marks 0. Expected 0, 0, 0."], "fixture"),
        (.listed(BoardListing(text: "fixture", revision: 0, rounds: 1, marks: 0)),
         ["Unexpected test board. Revision 0, rounds 1, marks 0. Expected 0, 0, 0."], "fixture"),
        (.listed(BoardListing(text: "fixture", revision: 0, rounds: 0, marks: 1)),
         ["Unexpected test board. Revision 0, rounds 0, marks 1. Expected 0, 0, 0."], "fixture"),
        (.notAListing(""), ["The command exited successfully but didn’t list this test board."], ""),
        (.notRun(.missingHelper(path: helperPath)),
         ["The check didn’t run.", "Tack’s command is missing at /Applications/Tack.app/Contents/Helpers/tack."], nil),
        (.notRun(.planChanged(linkOnly)), ["The check didn’t run.", "The installation plan changed. Review it again."], nil),
        (.failed(status: 7, stderr: "bad"), ["The command exited with status 7."], "bad"),
        (.timedOut, ["The check timed out after 30 seconds."], nil),
        (.runFailed(.boardNotFound(path: linkPath)), ["Couldn’t run the check. board-not-found: no board at /Users/test/.local/bin/tack"], nil),
    ]
    for (outcome, lines, details) in outcomes {
        var flow = Flow()
        let id = try ready(&flow)
        let effects = flow.verified(LinkVerification(outcome: outcome, link: .installed), for: id)
        let shown = try screen(effects)
        #expect(effects == [.show(shown)])
        #expect(shown.lines == history + lines + [installed, failed])
        #expect(shown.buttons == normal)
        #expect(shown.details == details)
        #expect(shown.step == .stopped)
    }

    var setup = Flow()
    let check = try ready(&setup)
    let closed = setup.closed(check)
    #expect(closed == [])
    let problem = setup.fixtureFailed("denied", for: check)
    let stopped = try screen(problem)
    #expect(problem == [.show(stopped)])
    #expect(stopped.lines == history + ["Couldn’t prepare the test board. denied", "Link state wasn’t checked.", failed])
    let result = LinkVerification(outcome: .listed(fresh), link: .installed)
    let late = setup.verified(result, for: check)
    #expect(late == [])

    var cleanup = Flow()
    let last = try ready(&cleanup)
    let done = try screen(cleanup.verified(result, for: last, cleanup: ("/test", "denied")))
    #expect(done.lines == history + ["Test board listed correctly.", installed, passed, "Couldn’t remove the test files at /test. denied"])
    #expect(done.details == "fixture")
}

@Test("Each refusal names the obstacle and offers only the applicable actions")
func installAdvice() throws {
    let refusals: [(CommandLinkError, String, [Flow.Button])] = [
        (.occupied(path: linkPath), "Something already exists at /Users/test/.local/bin/tack. Tack left it alone.",
         [.reveal, .copyInstructions, .done]),
        (.lookup(path: linkPath, errno: EACCES), "Couldn’t inspect /Users/test/.local/bin/tack. Permission denied (errno 13)",
         [.done, .copyInstructions]),
        (.create(path: linkPath, errno: EACCES), "Couldn’t create /Users/test/.local/bin/tack. Permission denied (errno 13)",
         [.done, .copyInstructions]),
        (.unsafeParent(path: "/Users/test/.local"), "/Users/test/.local is a link or isn’t a folder. Tack won’t install through it.",
         [.done, .copyInstructions]),
        (.notExecutable(path: helperPath), "/Applications/Tack.app/Contents/Helpers/tack must be a regular executable file. Links and folders can’t be used.",
         [.done]),
    ]
    for (error, message, buttons) in refusals {
        var flow = Flow()
        let id = try checking(flow.start(bench: false, paths: locations))
        let effects = flow.preflight(.failure(error), for: id, current: locations)
        let shown = try screen(effects)
        #expect(effects == [.show(shown)])
        #expect(shown.lines == headings + [message])
        #expect(shown.buttons == buttons)
        if buttons.contains(.copyInstructions) {
            let text = try #require(shown.instructions)
            #expect(text.contains("Expect /Users/test/.local/bin/tack."))
            #expect(text.contains(#"export PATH="$HOME/.local/bin:$PATH""#))
            #expect(shown.copied(true) == "Instructions copied.")
            #expect(shown.copied(false) == "Couldn’t copy the instructions.")
            if buttons.contains(.reveal) {
                #expect(text.contains("Leave the existing command alone. You can put a link to this helper in another writable folder on your PATH."))
                #expect(shown.revealFailure == "Couldn’t reveal /Users/test/.local/bin/tack.")
            }
        } else {
            #expect(shown.instructions == nil)
        }
    }

    var flow = Flow()
    let folders = LinkPlan(link: linkPath, helper: helperPath, work: .create(folders: ["/Users/test/.local/bin"]))
    let choice = try begin(&flow, folders)
    let accepted = try approve(&flow, choice, folders)
    let failure = flow.installed(.failure(.create(path: linkPath, errno: EACCES)), for: accepted)
    let shown = try screen(failure)
    #expect(failure == [.show(shown)])
    #expect(shown.lines == headings + ["Couldn’t create /Users/test/.local/bin/tack. Permission denied (errno 13)",
        "Some approved folders may remain. Tack didn’t remove them."])
}
