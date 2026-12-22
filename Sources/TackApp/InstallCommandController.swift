import AppKit
import Darwin
import QuartzCore
import TackCore
import TackViewer

private typealias Flow = InstallCommandFlow

/// Where the running app and the home folder are, and the command that installs between them: one for the whole
/// attempt while both stay where they are, so the link checked is the one the plan shown was for.
private struct Location: Sendable {
    let paths: Flow.Paths
    let command: CommandLink

    /// The location now, or `previous` when nothing moved.
    static func current(keeping previous: Location? = nil) -> Location {
        let bundle = Bundle.main.bundleURL
        let home = FileManager.default.homeDirectoryForCurrentUser
        let appPath = resolved(bundle)
        let homePath = resolved(home)
        if let previous, previous.paths.bundle.utf8.elementsEqual(appPath.utf8),
           previous.paths.home.utf8.elementsEqual(homePath.utf8) { return previous }

        let app = appPath.isEmpty ? bundle : URL(filePath: appPath, directoryHint: .isDirectory)
        let command = CommandLink(
            home: homePath.isEmpty ? home : URL(filePath: homePath, directoryHint: .isDirectory),
            helper: app.appending(path: "Contents/Helpers/tack", directoryHint: .notDirectory))
        let paths = Flow.Paths(bundle: appPath, home: homePath, helper: command.helper.filePath, link: command.link.filePath)
        return Location(paths: paths, command: command)
    }

    /// The absolute path `url` leads to through links, or nothing, which the flow refuses, when it leads nowhere.
    private static func resolved(_ url: URL) -> String {
        guard let path = realpath(url.filePath, nil) else { return "" }
        defer { free(path) }
        return String(cString: path)
    }
}

private enum BoardCheck: Sendable {
    case checked(LinkVerification)
    /// The test board was not made, with the reason.
    case failed(String)
}

/// Lists an empty board of its own through the link, then removes it, giving the path left behind and the reason
/// when it could not. Waits up to 30 seconds for the command.
private func verify(_ command: CommandLink) -> (BoardCheck, (path: String, error: String)?) {
    let files = FileManager.default
    var pattern = files.temporaryDirectory.appending(path: "Tack-XXXXXX").filePath.utf8CString
    guard let folder = pattern.withUnsafeMutableBufferPointer({ buffer -> URL? in
        guard let base = buffer.baseAddress, let name = mkdtemp(base) else { return nil }
        return URL(filePath: String(cString: name), directoryHint: .isDirectory)
    }) else {
        return (.failed(Flow.diagnostic(errno: errno)), nil)
    }

    let board = folder.appending(path: "empty.tack", directoryHint: .isDirectory)
    let result: BoardCheck
    do throws(TackError) {
        _ = try BoardFolder.create(at: board)
        result = .checked(command.verify(listing: board, limit: .seconds(30)))
    } catch {
        result = .failed(Flow.diagnostic(error))
    }
    do {
        try files.removeItem(at: folder)
        return (result, nil)
    } catch {
        let failure = error as NSError
        let cause = failure.userInfo[NSUnderlyingErrorKey] as? NSError ?? failure
        let reason = cause.domain == NSPOSIXErrorDomain ? Flow.diagnostic(errno: Int32(cause.code)) : failure.localizedDescription
        return (result, (folder.filePath, reason))
    }
}

/// Installs the tack command from Tack > Install tack command, one attempt at a time: does what InstallCommandFlow
/// gives on a queue of its own, and shows each step in one panel, a sheet on the window it was asked from. When
/// that window needs its place or closes, a question not answered yet is cancelled, and an install agreed to goes
/// on in the panel on its own. It lives as long as the process.
@MainActor
final class InstallCommandController: NSObject, NSMenuItemValidation, NSWindowDelegate {
    private let worker = DispatchQueue(label: "tack.install")
    private var flow = Flow()
    private var location: Location?
    private weak var owner: NSWindow?
    private var panel: InstallPanel?
    /// Whether an answer waits for the location to be read again: a second press does nothing.
    private var refreshing = false
    /// Whether the owner closed, which can happen before there is a panel to move.
    private var lostOwner = false
    /// Whether an attempt is under way, from the press that starts it until its result is dismissed.
    private var busy = false

    private var enabled: Bool { !busy && BenchSession.shared == nil }

    func validateMenuItem(_ item: NSMenuItem) -> Bool { enabled }

    @objc func installCommand(_ sender: NSMenuItem) {
        // A panel, sheets included, can go at any time without closing, and would take a sheet of its own along.
        let key = NSApp.keyWindow
        start(on: key is NSPanel ? nil : key)
    }

    private func start(on window: NSWindow?) {
        guard enabled else { return }
        busy = true
        lostOwner = false
        owner = window
        if let window {
            NotificationCenter.default.addObserver(
                self, selector: #selector(ownerClosed(_:)), name: NSWindow.willCloseNotification, object: window)
        }
        runOnWorker(on: worker) { Location.current() } then: { [self] here in
            location = here
            let effects = flow.start(bench: false, paths: here.paths)
            if lostOwner || owner?.attachedSheet != nil {
                detach()
            } else {
                perform(effects)
            }
        }
    }

    private func perform(_ effects: [Flow.Effect]) {
        guard let here = location else { return }
        for effect in effects {
            switch effect {
            case .show(let screen):
                refreshing = false
                show(screen)
            case .preflight(let id, _):
                runOnWorker(on: worker) {
                    let result = Result { () throws(CommandLinkError) in try here.command.preflight() }
                    return (result, Location.current(keeping: here))
                } then: { [self] reply in
                    guard flow.presentation?.id == id else { return }
                    location = reply.1
                    perform(flow.preflight(reply.0, for: id, current: reply.1.paths))
                }
            case .install(let approval):
                runOnWorker(on: worker) { () -> (Location, Result<LinkInstalled, CommandLinkError>?) in
                    let current = Location.current(keeping: here)
                    guard current.paths == here.paths else { return (current, nil) }
                    return (here, Result { () throws(CommandLinkError) in try here.command.install(approval.plan) })
                } then: { [self] reply in
                    guard flow.presentation?.id == approval.id else { return }
                    if let result = reply.1 {
                        perform(flow.installed(result, for: approval))
                    } else {
                        location = reply.0
                        perform(flow.changed(to: reply.0.paths, before: approval))
                    }
                }
            case .verify(let id):
                runOnWorker(on: worker) { verify(here.command) } then: { [self] reply in
                    switch reply.0 {
                    case .checked(let result): perform(flow.verified(result, for: id, cleanup: reply.1))
                    case .failed(let reason): perform(flow.fixtureFailed(reason, for: id, cleanup: reply.1))
                    }
                }
            }
        }
    }

    private func choose(_ button: Flow.Button, on screen: Flow.Presentation) {
        guard flow.presentation?.id == screen.id, let here = location else { return }
        switch button {
        case .cancel:
            perform(flow.answer(button, for: screen.id, current: screen.paths))
        case .done:
            dismiss(screen.id)
        case .install, .verify:
            guard !refreshing else { return }
            refreshing = true
            runOnWorker(on: worker) { Location.current(keeping: here) } then: { [self] current in
                guard flow.presentation?.id == screen.id else { return }
                location = current
                perform(flow.answer(button, for: screen.id, current: current.paths))
            }
        case .copyInstructions:
            guard let text = screen.instructions else { return }
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            panel?.feedback(screen.copied(pasteboard.setString(text, forType: .string)))
        case .reveal:
            if !NSWorkspace.shared.selectFile(screen.paths.link, inFileViewerRootedAtPath: "") {
                panel?.feedback(screen.revealFailure)
            }
        }
    }

    private func show(_ screen: Flow.Presentation) {
        let opening = panel == nil
        let window = panel ?? InstallPanel(installTitle: screen.title)
        panel = window
        window.delegate = self
        window.escape = { [weak self] in self?.dismiss(screen.id) }
        window.show(screen) { [weak self] in self?.choose($0, on: screen) }
        if opening {
            if let owner {
                owner.beginSheet(window) { [weak self, weak window] _ in
                    guard let self, let window, self.panel === window else { return }
                    self.detach()
                }
            } else {
                window.center()
                // AppKit lists no panel there by itself, and another window can hide this one.
                NSApp.addWindowsItem(window, title: window.title, filename: false)
                bringForward(window, key: NSApp.isActive)
            }
        }
        window.makeFirstResponder(window.initialFirstResponder)
    }

    /// Brings the panel forward when it is on its own.
    func comeForward() {
        guard let panel, panel.sheetParent == nil else { return }
        bringForward(panel, key: true)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if sender === panel, let screen = flow.presentation { dismiss(screen.id) }
        return false
    }

    private func dismiss(_ id: UUID) {
        guard flow.presentation?.id == id else { return }
        let effects = flow.closed(id)
        if flow.busy {
            perform(effects)
        } else {
            removePanel()
            location = nil
            busy = false
        }
    }

    @objc private func ownerClosed(_ notification: Notification) {
        lostOwner = true
        detach()
    }

    /// Takes the panel off its window, at once: the window may get another sheet, or close, before AppKit says that
    /// this one ended. Consent not given yet is cancelled. What is left to show goes on in a panel on its own.
    func detach() {
        removePanel()
        guard let screen = flow.presentation else { return }
        if !screen.buttons.contains(.done) {
            let effects = flow.closed(screen.id)
            if !effects.isEmpty {
                perform(effects)
                return
            }
        }
        show(screen)
    }

    private func removePanel() {
        NotificationCenter.default.removeObserver(self, name: NSWindow.willCloseNotification, object: owner)
        owner = nil
        guard let window = panel else { return }
        // Invalidate the completion before ending the sheet, even for a synchronous callback.
        panel = nil
        window.delegate = nil
        window.sheetParent?.endSheet(window, returnCode: .cancel)
        NSApp.removeWindowsItem(window)
        window.orderOut(nil)
    }
}

/// Shows one step of an attempt: its words, which scroll, above its buttons, which do not.
@MainActor
private final class InstallPanel: NSPanel {
    var escape: (() -> Void)?
    private let header = NSStackView()
    private let paths = NSStackView()
    private let words = MessageView(alignment: .left, padding: 0)
    private let actions = NSStackView()
    private let scroll = NSScrollView()
    private var presentation: Flow.Presentation?
    /// When the step was shown.
    private var shown: TimeInterval = 0
    /// When the click under way began: a button acts as the mouse button comes up.
    private var clickBegan: TimeInterval?

    init(installTitle: String) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 540, height: 434),
                   styleMask: [.titled, .closable], backing: .buffered, defer: false)
        title = installTitle
        appearance = NSAppearance(named: .darkAqua)
        isReleasedWhenClosed = false
        isRestorable = false
        tabbingMode = .disallowed
        hidesOnDeactivate = false
        // Each step has buttons of its own, which Tab is to reach.
        autorecalculatesKeyViewLoop = true

        let content = NSView()
        contentView = content
        header.orientation = .vertical
        header.alignment = .centerX
        header.spacing = 10
        header.wantsLayer = true
        header.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(header)
        paths.orientation = .vertical
        paths.alignment = .leading
        paths.spacing = 10
        let rows = TopDownStackView(views: [paths, words])
        rows.wantsLayer = true
        rows.spacing = 12
        scroll.drawsBackground = false
        scroll.autohidesScrollers = true
        rows.orientation = .vertical
        rows.alignment = .leading
        rows.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.documentView = rows
        scroll.translatesAutoresizingMaskIntoConstraints = false
        actions.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(scroll)
        content.addSubview(actions)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor, constant: 18),
            header.centerXAnchor.constraint(equalTo: content.centerXAnchor),
            scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 16),
            scroll.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
            scroll.bottomAnchor.constraint(equalTo: actions.topAnchor, constant: -14),
            actions.trailingAnchor.constraint(equalTo: scroll.trailingAnchor),
            actions.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -20),
            actions.heightAnchor.constraint(greaterThanOrEqualToConstant: 26),
            rows.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            rows.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            paths.widthAnchor.constraint(equalTo: rows.widthAnchor),
            words.widthAnchor.constraint(equalTo: rows.widthAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("The installer creates its panel in code")
    }

    override func cancelOperation(_ sender: Any?) {
        if takesAnswer { escape?() }
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .leftMouseDown { clickBegan = event.timestamp }
        super.sendEvent(event)
        if event.type == .leftMouseUp { clickBegan = nil }
    }

    /// Escape dismisses every step that can be, whichever view has the focus: Done has only Return.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.charactersIgnoringModifiers == "\u{1b}" else { return super.performKeyEquivalent(with: event) }
        if takesAnswer { escape?() }
        return true
    }

    func show(_ screen: Flow.Presentation, choose: @escaping (Flow.Button) -> Void) {
        if presentation != nil {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0.15 : 0.2
            header.layer?.add(fade, forKey: "step")
            scroll.documentView?.layer?.add(fade, forKey: "step")
        }
        presentation = screen
        showHeader(screen)
        initialFirstResponder = nil
        for button in actions.arrangedSubviews { button.removeFromSuperview() }
        shown = ProcessInfo.processInfo.systemUptime
        clickBegan = nil
        // From left to right, the default button last, as in an alert.
        for choice in [Flow.Button.reveal, .copyInstructions, .cancel, .done, .verify, .install]
        where screen.buttons.contains(choice) {
            let button = ActionButton(title: choice.rawValue) { [weak self] in
                if self?.takesAnswer == true { choose(choice) }
            }
            switch choice {
            case .install, .verify, .done:
                button.keyEquivalent = "\r"
                initialFirstResponder = button
            case .cancel, .reveal, .copyInstructions: break
            }
            actions.addArrangedSubview(button)
        }
        feedback(nil)
    }

    /// Only a fresh test listing and a matching link earn the checkmark.
    private func showHeader(_ screen: Flow.Presentation) {
        for view in header.arrangedSubviews { view.removeFromSuperview() }
        for view in paths.arrangedSubviews { view.removeFromSuperview() }
        paths.isHidden = true
        switch screen.step {
        case .working, .asking:
            let icon = PanelArt.picture(NSApp.applicationIconImage, side: 58)
            let link = PanelArt.picture(PanelArt.symbol("link"), side: 18)
            link.contentTintColor = .secondaryLabelColor
            let terminal = PanelArt.picture(PanelArt.symbol("terminal"), side: 48)
            let art = NSStackView(views: [icon, link, terminal])
            art.spacing = 14
            header.addArrangedSubview(art)
            let title = NSStackView(views: [PanelArt.heading("Use tack in Terminal")])
            if case .working = screen.step {
                let spinner = NSProgressIndicator()
                spinner.style = .spinning
                spinner.controlSize = .small
                title.addArrangedSubview(spinner)
                spinner.startAnimation(nil)
            }
            header.addArrangedSubview(title)
            if case .asking(let folders, _) = screen.step {
                paths.isHidden = false
                addPath(screen.paths.link, name: "Link", symbol: "link")
                if !folders.isEmpty {
                    let prompt = NSTextField(labelWithString: "Create these folders:")
                    prompt.isSelectable = true
                    paths.addArrangedSubview(prompt)
                }
                for folder in folders { addPath(folder, name: "New folder", symbol: "folder") }
            }
        case .verified:
            let check = PanelArt.picture(PanelArt.symbol("checkmark.circle.fill"), side: 54)
            check.contentTintColor = .systemGreen
            header.addArrangedSubview(check)
            header.addArrangedSubview(PanelArt.heading("tack is ready"))
            paths.isHidden = false
            let examples = NSTextField(wrappingLabelWithString: "tack new review.tack\ntack open review.tack")
            examples.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            examples.isSelectable = true
            paths.addArrangedSubview(examples)
        case .cancelled:
            header.addArrangedSubview(PanelArt.picture(NSApp.applicationIconImage, side: 58))
        case .stopped:
            let warning = PanelArt.picture(PanelArt.symbol("exclamationmark.triangle.fill"), side: 44)
            warning.contentTintColor = .systemOrange
            header.addArrangedSubview(warning)
        }
    }

    private func addPath(_ path: String, name: String, symbol: String) {
        let icon = PanelArt.picture(PanelArt.symbol(symbol), side: 18)
        icon.contentTintColor = .secondaryLabelColor
        let value = NSTextField(wrappingLabelWithString: path)
        value.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        value.lineBreakMode = .byCharWrapping
        value.textColor = .secondaryLabelColor
        value.isSelectable = true
        let labels = NSStackView(views: [NSTextField(labelWithString: name), value])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let row = NSStackView(views: [icon, labels])
        row.alignment = .top
        row.spacing = 10
        paths.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: paths.widthAnchor).isActive = true
        value.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
    }

    /// Whether the press under way is an answer to the step shown. The second press of a quick pair and a key held
    /// down were meant for the step before, whose default button was in the same place.
    private var takesAnswer: Bool {
        var began = clickBegan ?? ProcessInfo.processInfo.systemUptime
        if let event = NSApp.currentEvent, event.type == .keyDown {
            if event.isARepeat { return false }
            // The end of a click that selected words does not reach the panel.
            began = ProcessInfo.processInfo.systemUptime
        }
        return began - shown >= NSEvent.doubleClickInterval
    }

    /// Says `message` below the words shown, or the words alone.
    func feedback(_ message: String?) {
        guard let screen = presentation else { return }
        let extra = message.map { [$0] } ?? []
        let announcement = (screen.lines + extra).joined(separator: "\n")
        if case .asking(_, let remaining) = screen.step {
            // The question has no Details. Announce the full plan once, including its path rows.
            words.clear()
            let question = NSTextField(wrappingLabelWithString: (remaining + extra).joined(separator: "\n"))
            question.isSelectable = true
            question.font = .systemFont(ofSize: 13)
            paths.addArrangedSubview(question)
            question.widthAnchor.constraint(equalTo: paths.widthAnchor).isActive = true
            NSAccessibility.post(
                element: NSApp as Any, notification: .announcementRequested,
                userInfo: [.announcement: announcement, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        } else {
            words.show(announcement, details: screen.details, offers: []) { _ in }
        }
        scroll.documentView?.scroll(.zero)
    }
}
