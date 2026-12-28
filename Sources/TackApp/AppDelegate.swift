import AppKit
import Sparkle
import TackCore
import TackViewer

/// Hands the coordinator what AppKit tells the app and the menu commands sent to it, and says which of those
/// commands act on the key window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let coordinator = AppCoordinator()
    let installer = InstallCommandController()
    /// Looks for updates of Tack; nil where makeUpdater says this copy gets none.
    let updater: SPUStandardUpdaterController? = makeUpdater()
    private lazy var settings = SettingsWindowController(updater: updater?.updater)
    /// Where the command asks this copy of the app for a board. nil in bench mode, and when the address could not
    /// be had: the command then finds no answer and goes through Launch Services.
    private var directOpens: CFMessagePort?

    func applicationWillFinishLaunching(_ notification: Notification) {
        guard coordinator.takesRequests, let address = DirectOpen.address(ofAppAt: Bundle.main.bundleURL.filePath) else { return }
        var context = CFMessagePortContext()
        var freesInfo: DarwinBoolean = false
        directOpens = CFMessagePortCreateLocal(nil, address as CFString, takeDirectOpen, &context, &freesInfo)
        if let directOpens { CFMessagePortSetDispatchQueue(directOpens, DispatchQueue(label: address)) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        updater?.startUpdater()
        guard coordinator.takesRequests else { return }
        // The count that the Mac keeps of this is up to a second behind.
        let input: NSEvent.EventTypeMask = [
            .keyDown, .keyUp, .flagsChanged, .mouseMoved, .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp,
            .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .scrollWheel, .magnify, .smartMagnify, .rotate, .swipe,
        ]
        _ = NSEvent.addLocalMonitorForEvents(matching: input) { [coordinator] event in
            coordinator.gotInput()
            coordinator.followCommand(event)
            return event
        }
        // A click or a scroll in a window that is key already tells the coordinator of no other change.
        _ = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]) { [coordinator] event in
            coordinator.touched(event.window)
            return event
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        coordinator.becameActive()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        coordinator.takesRequests ? coordinator.openBoards.dockMenu() : nil
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        coordinator.open(urls)
    }

    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationOpenUntitledFile(_ sender: NSApplication) -> Bool {
        coordinator.untitled()
        return true
    }

    /// A Dock click: routing decides, and AppKit then does nothing of its own, since its own handling
    /// would open an untitled file.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        coordinator.reopen()
        installer.comeForward()
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        coordinator.quit()
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let directOpens { CFMessagePortInvalidate(directOpens) }
        coordinator.willQuit()
    }

    func applicationSupportsSecureRestorableState(_ application: NSApplication) -> Bool {
        true
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let choice = item.representedObject as? DrawingChoice {
            item.state = coordinator.shows(choice) ? .on : .off
            return coordinator.takes(choice)
        }
        if let key = item.representedObject as? BoardKey { return coordinator.takes(key) }
        if item.action == #selector(toggleAllSheets(_:)) { item.state = coordinator.showsAllSheets ? .on : .off }
        if item.action == #selector(toggleComments(_:)) { item.state = coordinator.showsComments ? .on : .off }
        if item.action == #selector(togglePins(_:)) { item.state = coordinator.hidesPins ? .on : .off }
        return switch item.action {
        case #selector(saveBoard(_:)): coordinator.menu.save
        case #selector(saveBoardAs(_:)): coordinator.menu.saveAs
        case #selector(copyBoardPath(_:)), #selector(revealBoard(_:)): coordinator.showsBoard
        case #selector(previousSheet(_:)): coordinator.hasSheet(by: -1)
        case #selector(nextSheet(_:)): coordinator.hasSheet(by: 1)
        case #selector(goToSheet(_:)): coordinator.hasSheet(numbered: item.tag)
        case #selector(toggleAllSheets(_:)): coordinator.hasAllSheets
        case #selector(toggleComments(_:)): coordinator.hasComments
        case #selector(showObjects(_:)): coordinator.hasObjects
        case #selector(togglePins(_:)): coordinator.hasPins
        case #selector(renameLabel(_:)): coordinator.takes(.renameLabel)
        case #selector(selectRound(_:)): coordinator.takes(.selectRound)
        case #selector(repackRound(_:)): coordinator.takes(.repackRound)
        case #selector(makeRound(_:)): coordinator.takes(.roundFromSelection)
        case #selector(commentOnPicture(_:)): coordinator.takes(.commentOnPicture)
        case #selector(placePin(_:)): coordinator.takes(.placePin)
        case #selector(editMark(_:)): coordinator.takes(.editMark)
        case #selector(moveBefore(_:)): coordinator.takes(.moveBefore)
        case #selector(moveToSheet(_:)): coordinator.takes(.moveToSheet)
        case #selector(movePicture(_:)): coordinator.takes(.movePicture)
        case #selector(returnToGrid(_:)): coordinator.takes(.returnToGrid)
        case #selector(shareBoard(_:)): coordinator.sharesBoard
        case #selector(exportBoard(_:)): coordinator.exportsBoard
        case #selector(exportSelection(_:)): coordinator.exportsSelection
        case #selector(newBoard(_:)), #selector(openBoard(_:)), #selector(recoverBoards(_:)), #selector(showSettings(_:)):
            coordinator.takesRequests
        default: true
        }
    }

    /// Tack > Settings….
    @objc func showSettings(_ sender: Any?) {
        settings.show()
    }

    /// File > New Board.
    @objc func newBoard(_ sender: Any?) {
        coordinator.newBoard()
    }

    /// File > Open Board…, from the key window.
    @objc func openBoard(_ sender: Any?) {
        coordinator.openBoard()
    }

    /// Cmd-Q: closes the window in front alone, since the windows open can hold boards of several people and agents at
    /// work, and quits when no other window is open or in the Dock. A board an agent opens lies in front without being
    /// the key window, so the one in front is asked for, not the key one. Does nothing while a sheet, a panel that waits
    /// for an answer or no window at all is in front.
    @objc func closeWindowOrQuit(_ sender: Any?) {
        guard NSApp.modalWindow == nil else { return NSSound.beep() }
        let front = NSApp.orderedWindows.first { $0.isVisible && $0.isOnActiveSpace && ($0.canBecomeMain || $0.isSheet) }
        // A window in the Dock cannot become the main one while it is there.
        let hasOthers = NSApp.windows.contains { $0 !== front && ($0.canBecomeMain || $0.isMiniaturized) }
        guard hasOthers else { return NSApp.terminate(sender) }
        guard let front, !front.isSheet else { return NSSound.beep() }
        front.performClose(sender)
    }

    /// File > Save….
    @objc func saveBoard(_ sender: Any?) {
        coordinator.save()
    }

    /// File > Save As….
    @objc func saveBoardAs(_ sender: Any?) {
        coordinator.saveAs()
    }

    /// File > Copy Board Path.
    @objc func copyBoardPath(_ sender: Any?) {
        coordinator.copyBoardPath()
    }

    /// File > Reveal in Finder.
    @objc func revealBoard(_ sender: Any?) {
        coordinator.revealBoard()
    }

    /// Picture > Rename Label.
    @objc func renameLabel(_ sender: Any?) {
        coordinator.take(.renameLabel)
    }

    /// Picture > Select Round.
    @objc func selectRound(_ sender: Any?) {
        coordinator.take(.selectRound)
    }

    /// Picture > Repack Round.
    @objc func repackRound(_ sender: Any?) {
        coordinator.take(.repackRound)
    }

    /// Picture > New Round from Selection.
    @objc func makeRound(_ sender: Any?) {
        coordinator.take(.roundFromSelection)
    }

    /// Picture > Comment on Picture.
    @objc func commentOnPicture(_ sender: Any?) {
        coordinator.take(.commentOnPicture)
    }

    /// Picture > Place Pin.
    @objc func placePin(_ sender: Any?) {
        coordinator.take(.placePin)
    }

    /// Picture > Edit Mark.
    @objc func editMark(_ sender: Any?) {
        coordinator.take(.editMark)
    }

    /// Picture > Move Before…, asked for by itself: its menu opens on the board.
    @objc func moveBefore(_ sender: Any?) {
        coordinator.take(.moveBefore)
    }

    /// Picture > Move to Sheet…, as `moveBefore`.
    @objc func moveToSheet(_ sender: Any?) {
        coordinator.take(.moveToSheet)
    }

    /// Picture > Move.
    @objc func movePicture(_ sender: Any?) {
        coordinator.take(.movePicture)
    }

    /// Picture > Return to Grid.
    @objc func returnToGrid(_ sender: Any?) {
        coordinator.take(.returnToGrid)
    }

    /// An item of Picture that lines pictures up, spaces them or has them show another way.
    @objc func changePictures(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? BoardKey else { preconditionFailure("\(sender.title) changes nothing") }
        coordinator.take(key)
    }

    /// An item of Tool, or of Target there.
    @objc func chooseDrawing(_ sender: NSMenuItem) {
        guard let choice = sender.representedObject as? DrawingChoice else { preconditionFailure("\(sender.title) chooses nothing") }
        coordinator.choose(choice)
    }

    /// View > Previous Sheet.
    @objc func previousSheet(_ sender: Any?) {
        coordinator.stepSheet(by: -1)
    }

    /// View > Next Sheet.
    @objc func nextSheet(_ sender: Any?) {
        coordinator.stepSheet(by: 1)
    }

    /// Cmd-1 to Cmd-8, whose number is the tag of `sender`.
    @objc func goToSheet(_ sender: NSMenuItem) {
        coordinator.goToSheet(numbered: sender.tag)
    }

    /// View > All Sheets.
    @objc func toggleAllSheets(_ sender: Any?) {
        coordinator.toggleAllSheets()
    }

    /// View > Comments.
    @objc func toggleComments(_ sender: Any?) {
        coordinator.toggleComments()
    }

    /// View > Show Objects.
    @objc func showObjects(_ sender: Any?) {
        coordinator.showObjects()
    }

    /// View > Hide Pins.
    @objc func togglePins(_ sender: Any?) {
        coordinator.togglePins()
    }

    /// View > Share….
    @objc func shareBoard(_ sender: Any?) {
        coordinator.shareBoard()
    }

    /// File > Export….
    @objc func exportBoard(_ sender: Any?) {
        coordinator.exportBoard()
    }

    /// File > Export Selection….
    @objc func exportSelection(_ sender: Any?) {
        coordinator.exportSelection()
    }

    /// File > Recover Temporary Boards….
    @objc func recoverBoards(_ sender: Any?) {
        coordinator.recoverBoards()
    }
}

/// Answers one request of the command. The listener calls this on its own queue, so it is outside the main actor:
/// only the board's path goes on to the main queue, and `taken` says no more than that it is queued.
private func takeDirectOpen(
    _ listener: CFMessagePort?, _ version: Int32, _ message: CFData?, _ info: UnsafeMutableRawPointer?
) -> Unmanaged<CFData>? {
    guard let board = DirectOpen.board(in: message as Data?, version: version) else { return nil }
    DispatchQueue.main.async { appDelegate.coordinator.open([URL(filePath: board)]) }
    return Unmanaged.passRetained(DirectOpen.taken as CFData)
}

/// The updater, not yet started; nil in bench mode, and in a build whose Info.plist has neither the address
/// of the update feed nor the key that checks its updates, such as one scripts/build-app makes. A build that
/// has either needs both as strings, or Tack stops: Sparkle takes any other type as missing, and with no key
/// it would accept an update on Apple's code signature alone. fatalError names the one at fault in a release
/// build too, where a precondition failure prints no message.
@MainActor
private func makeUpdater() -> SPUStandardUpdaterController? {
    guard BenchSession.shared == nil else { return nil }
    let feed = Bundle.main.object(forInfoDictionaryKey: "SUFeedURL")
    let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey")
    if feed == nil, key == nil { return nil }
    guard feed is String else { fatalError("Info.plist has no SUFeedURL string; a build that gets updates needs one") }
    guard key is String else { fatalError("Info.plist has no SUPublicEDKey string; a build that gets updates needs one") }
    return SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
}
