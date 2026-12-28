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
    app.addItem(withTitle: "Settings…", action: #selector(AppDelegate.showSettings(_:)), keyEquivalent: ",")
    app.addItem(.separator())
    app.addItem(withTitle: "Hide Tack", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
    app.addItem(.separator())
    // Cmd-Q closes one window, in the File menu below.
    let quit = app.addItem(withTitle: "Quit Tack", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
    quit.keyEquivalentModifierMask = [.option, .command]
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
    let closeOrQuit = command("Close", "xmark", #selector(AppDelegate.closeWindowOrQuit(_:)), "q")
    closeOrQuit.isHidden = true
    closeOrQuit.allowsKeyEquivalentWhenHidden = true
    file.addItem(closeOrQuit)
    file.addItem(command("Save…", "square.and.arrow.down", #selector(AppDelegate.saveBoard(_:)), "s"))
    // The capital letter adds Shift.
    file.addItem(command("Save As…", "plus.square.on.square", #selector(AppDelegate.saveBoardAs(_:)), "S"))
    file.addItem(.separator())
    file.addItem(command("Export…", "photo", #selector(AppDelegate.exportBoard(_:)), "e"))
    file.addItem(command("Export Selection…", "photo.on.rectangle", #selector(AppDelegate.exportSelection(_:))))
    file.addItem(.separator())
    file.addItem(command("Copy Board Path", "link", #selector(AppDelegate.copyBoardPath(_:)), "c", [.option, .command]))
    file.addItem(command("Reveal in Finder", "magnifyingglass", #selector(AppDelegate.revealBoard(_:)), "r", [.option, .command]))
    file.addItem(.separator())
    file.addItem(command("Recover Temporary Boards…", "clock.arrow.circlepath", #selector(AppDelegate.recoverBoards(_:))))
    main.addItem(submenuItem(file, title: "File"))

    // Sent to the first responder, and off when it takes none: of these a board's canvas takes Undo, Redo, Paste, Delete and
    // Select All, and the blank board Paste.
    let edit = NSMenu(title: "Edit")
    edit.addItem(command("Undo", "arrow.uturn.backward", #selector(CanvasView.undo(_:)), "z"))
    // The capital letter adds Shift.
    edit.addItem(command("Redo", "arrow.uturn.forward", #selector(CanvasView.redo(_:)), "Z"))
    edit.addItem(.separator())
    edit.addItem(command("Cut", "scissors", #selector(NSText.cut(_:)), "x"))
    edit.addItem(command("Copy", "doc.on.doc", #selector(NSText.copy(_:)), "c"))
    edit.addItem(command("Paste", "doc.on.clipboard", #selector(NSText.paste(_:)), "v"))
    // No key here: a menu takes its keys before the text being edited.
    edit.addItem(command("Delete", "trash", #selector(NSText.delete(_:))))
    edit.addItem(.separator())
    edit.addItem(command("Select All", "character.textbox", #selector(NSText.selectAll(_:)), "a"))
    main.addItem(submenuItem(edit, title: "Edit"))

    let picture = NSMenu(title: "Picture")
    // Return does it too: a menu would take that key before the text being edited.
    picture.addItem(command("Rename Label", "character.cursor.ibeam", #selector(AppDelegate.renameLabel(_:))))
    picture.addItem(command("Select Round", "square.grid.3x1.below.line.grid.1x2", #selector(AppDelegate.selectRound(_:))))
    picture.addItem(command("Repack Round", "rectangle.grid.2x2", #selector(AppDelegate.repackRound(_:))))
    picture.addItem(command("New Round from Selection", "rectangle.stack.badge.plus", #selector(AppDelegate.makeRound(_:))))
    picture.addItem(command("Comment on Picture", "bubble.left", #selector(AppDelegate.commentOnPicture(_:))))
    picture.addItem(command("Place Pin", "mappin.and.ellipse", #selector(AppDelegate.placePin(_:))))
    picture.addItem(command("Edit Mark", "pencil.line", #selector(AppDelegate.editMark(_:))))
    picture.addItem(.separator())
    picture.addItem(command(
        "Move Before…", "arrow.left.to.line", #selector(AppDelegate.moveBefore(_:)), offering: appDelegate.coordinator.moveBefore))
    picture.addItem(command(
        "Move to Sheet…", "arrow.up.right.square", #selector(AppDelegate.moveToSheet(_:)), offering: appDelegate.coordinator.moveToSheet))
    picture.addItem(.separator())
    picture.addItem(command("Move", "arrow.up.and.down.and.arrow.left.and.right", #selector(AppDelegate.movePicture(_:))))
    picture.addItem(command("Return to Grid", "square.grid.3x3", #selector(AppDelegate.returnToGrid(_:))))
    picture.addItem(.separator())
    func change(_ name: String, _ symbol: String, _ key: BoardKey) -> NSMenuItem {
        let item = command(name, symbol, #selector(AppDelegate.changePictures(_:)))
        item.representedObject = key
        return item
    }
    for arrangement in PictureArrangement.inMenu {
        picture.addItem(change(arrangement.name, arrangement.symbol, .arrange(arrangement)))
    }
    picture.addItem(.separator())
    picture.addItem(change("Crop", "crop", .cropPicture))
    for adjustment in PictureAdjustment.inMenu {
        // Scale is of one picture, and opens the group of what changes the size.
        if adjustment == .match(.width) {
            picture.addItem(.separator())
            picture.addItem(change("Scale", "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", .scalePicture))
        }
        picture.addItem(change(adjustment.name, adjustment.symbol, .adjust(adjustment)))
    }
    main.addItem(submenuItem(picture, title: "Picture"))

    let tool = NSMenu(title: "Tool")
    let target = NSMenu(title: "Target")
    for choice in DrawingChoice.tools { tool.addItem(choice.item(#selector(AppDelegate.chooseDrawing(_:)))) }
    for choice in DrawingChoice.targets { target.addItem(choice.item(#selector(AppDelegate.chooseDrawing(_:)))) }
    tool.addItem(.separator())
    tool.addItem(submenuItem(target, title: "Target"))
    main.addItem(submenuItem(tool, title: "Tool"))

    // Sent to the first responder, the board window's canvas, but for the sheets and the last one.
    let view = NSMenu(title: "View")
    // No arrow keys here: a menu takes its keys before the canvas and before the text being edited.
    view.addItem(command("Previous Panel", "chevron.left", #selector(CanvasView.previousPanel(_:))))
    view.addItem(command("Next Panel", "chevron.right", #selector(CanvasView.nextPanel(_:))))
    // The brace is the bracket with Shift.
    view.addItem(command("Previous Sheet", "arrow.left.square", #selector(AppDelegate.previousSheet(_:)), "{"))
    view.addItem(command("Next Sheet", "arrow.right.square", #selector(AppDelegate.nextSheet(_:)), "}"))
    // The tabs say these keys while Cmd is held.
    for number in SheetKeys.numbers {
        let item = command("Sheet \(number)", "\(number).square", #selector(AppDelegate.goToSheet(_:)), "\(number)")
        item.tag = number
        item.isHidden = true
        item.allowsKeyEquivalentWhenHidden = true
        view.addItem(item)
    }
    view.addItem(command("All Sheets", "square.grid.2x2", #selector(AppDelegate.toggleAllSheets(_:)), "|"))
    view.addItem(command("Comments", "bubble.left", #selector(AppDelegate.toggleComments(_:))))
    view.addItem(command("Show Objects", "square.3.layers.3d", #selector(AppDelegate.showObjects(_:))))
    view.addItem(command("Hide Pins", "mappin.slash", #selector(AppDelegate.togglePins(_:))))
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
    main.addItem(submenuItem(view, title: "View"))

    let window = NSMenu(title: "Window")
    window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    main.addItem(submenuItem(window, title: "Window"))
    NSApplication.shared.windowsMenu = window
    window.delegate = appDelegate.coordinator.openBoards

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

/// The item of a command whose menu `choices` fills, off while `action` is.
@MainActor
private func command(_ title: String, _ symbol: String, _ action: Selector, offering choices: MoveMenu) -> NSMenuItem {
    let item = command(title, symbol, action)
    let menu = NSMenu(title: title)
    menu.delegate = choices
    item.submenu = menu
    // Having a menu gives an item an action that is never off.
    item.action = action
    return item
}

@MainActor
private func submenuItem(_ menu: NSMenu, title: String) -> NSMenuItem {
    let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
    item.submenu = menu
    return item
}
