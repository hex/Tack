import AppKit
import Sparkle
import TackViewer

let application = NSApplication.shared
// NSApplication holds its delegate weakly; this global keeps it for the life of the process.
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.mainMenu = makeMainMenu()
application.run()

@MainActor
private func makeMainMenu() -> NSMenu {
    let main = NSMenu()

    let app = NSMenu()
    // Sparkle switches its item on and off itself. Without an updater the item has no action, so it is off.
    let checkForUpdates = app.addItem(withTitle: "Check for Updates…", action: nil, keyEquivalent: "")
    if let updater = appDelegate.updater {
        checkForUpdates.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
        checkForUpdates.target = updater
    }
    let install = app.addItem(
        withTitle: InstallCommandFlow.title, action: #selector(InstallCommandController.installCommand(_:)), keyEquivalent: "")
    install.target = appDelegate.installer
    app.addItem(.separator())
    app.addItem(withTitle: "Hide Tack", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(.separator())
    app.addItem(withTitle: "Quit Tack", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    main.addItem(submenuItem(app, title: "Tack"))

    let file = NSMenu(title: "File")
    file.addItem(command("New Board", "plus.rectangle.on.rectangle", #selector(AppDelegate.newBoard(_:)), "n"))
    file.addItem(command("Open Board…", "folder", #selector(AppDelegate.openBoard(_:)), "o"))
    // An item with no menu and no action is off.
    let recent = command("Open Recent", "clock", nil)
    if appDelegate.coordinator.takesRequests {
        let openRecent = NSMenu(title: "Open Recent")
        openRecent.delegate = appDelegate.coordinator.openRecent
        recent.submenu = openRecent
    }
    file.addItem(recent)
    file.addItem(.separator())
    file.addItem(command("Close", "xmark", #selector(NSWindow.performClose(_:)), "w"))
    file.addItem(command("Save…", "square.and.arrow.down", #selector(AppDelegate.saveBoard(_:)), "s"))
    // The capital letter adds Shift.
    file.addItem(command("Save As…", "plus.square.on.square", #selector(AppDelegate.saveBoardAs(_:)), "S"))
    file.addItem(.separator())
    file.addItem(command("Copy Board Path", "link", #selector(AppDelegate.copyBoardPath(_:)), "c", [.option, .command]))
    file.addItem(command("Reveal in Finder", "magnifyingglass", #selector(AppDelegate.revealBoard(_:)), "r", [.option, .command]))
    file.addItem(.separator())
    file.addItem(command("Recover Temporary Boards…", "clock.arrow.circlepath", #selector(AppDelegate.recoverBoards(_:))))
    main.addItem(submenuItem(file, title: "File"))

    // Sent to the first responder, the board window's canvas, but for the last two.
    let view = NSMenu(title: "View")
    // No arrow keys here: a menu takes its keys before the canvas and before the text being edited.
    view.addItem(command("Previous Panel", "chevron.left", #selector(CanvasView.previousPanel(_:))))
    view.addItem(command("Next Panel", "chevron.right", #selector(CanvasView.nextPanel(_:))))
    view.addItem(.separator())
    view.addItem(command("Zoom In", "plus", #selector(CanvasView.zoomIn(_:)), "+"))
    // Cmd-=, the key with the plus sign on it, zooms in without Shift.
    let unshifted = command("Zoom In", "plus", #selector(CanvasView.zoomIn(_:)), "=")
    unshifted.isHidden = true
    unshifted.allowsKeyEquivalentWhenHidden = true
    view.addItem(unshifted)
    view.addItem(command("Zoom Out", "minus", #selector(CanvasView.zoomOut(_:)), "-"))
    view.addItem(command("Actual Size", "1.magnifyingglass", #selector(CanvasView.actualSize(_:)), "0"))
    view.addItem(command("Zoom to Fit", "arrow.up.left.and.arrow.down.right", #selector(CanvasView.zoomToFit(_:)), "9"))
    view.addItem(.separator())
    view.addItem(command("Share…", "square.and.arrow.up", #selector(AppDelegate.shareBoard(_:))))
    view.addItem(command("Export as PNG…", "photo", #selector(AppDelegate.exportBoard(_:)), "e"))
    main.addItem(submenuItem(view, title: "View"))

    let window = NSMenu(title: "Window")
    window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    main.addItem(submenuItem(window, title: "Window"))
    NSApplication.shared.windowsMenu = window

    return main
}

/// The item of a File or View command, with its symbol.
@MainActor
private func command(
    _ title: String, _ symbol: String, _ action: Selector?, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command
) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.image = PanelArt.symbol(symbol)
    // AppKit hides the images of menu items unless told otherwise.
    item.preferredImageVisibility = .visible
    return item
}

@MainActor
private func submenuItem(_ menu: NSMenu, title: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.submenu = menu
    return item
}
