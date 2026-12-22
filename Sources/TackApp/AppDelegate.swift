import AppKit
import Sparkle

/// Hands the coordinator what AppKit tells the app and the menu commands sent to it, and says which of those
/// commands act on the key window.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    let coordinator = AppCoordinator()
    let installer = InstallCommandController()
    /// Looks for updates of Tack; nil where makeUpdater says this copy gets none.
    let updater: SPUStandardUpdaterController? = makeUpdater()

    func applicationDidFinishLaunching(_ notification: Notification) {
        updater?.startUpdater()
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
        coordinator.willQuit()
    }

    func applicationSupportsSecureRestorableState(_ application: NSApplication) -> Bool {
        true
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(saveBoard(_:)): coordinator.menu.save
        case #selector(saveBoardAs(_:)): coordinator.menu.saveAs
        case #selector(copyBoardPath(_:)), #selector(revealBoard(_:)): coordinator.showsBoard
        case #selector(shareBoard(_:)): coordinator.sharesBoard
        case #selector(exportBoard(_:)): coordinator.exportsBoard
        case #selector(newBoard(_:)), #selector(openBoard(_:)), #selector(recoverBoards(_:)): coordinator.takesRequests
        default: true
        }
    }

    /// File > New Board.
    @objc func newBoard(_ sender: Any?) {
        coordinator.newBoard()
    }

    /// File > Open Board…, from the key window.
    @objc func openBoard(_ sender: Any?) {
        coordinator.openBoard()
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

    /// View > Share….
    @objc func shareBoard(_ sender: Any?) {
        coordinator.shareBoard()
    }

    /// View > Export as PNG….
    @objc func exportBoard(_ sender: Any?) {
        coordinator.exportBoard()
    }

    /// File > Recover Temporary Boards….
    @objc func recoverBoards(_ sender: Any?) {
        coordinator.recoverBoards()
    }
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
