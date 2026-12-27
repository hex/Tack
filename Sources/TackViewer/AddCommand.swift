import TackCore

/// The command that adds images to the sheet `sheet` means of the board at `path`, as a shell takes it: the path stands
/// in single quotes when it holds more than ASCII letters, digits and signs a shell gives no meaning to.
public func addCommand(forBoardAt path: String, sheet: SheetTarget = .only) -> String {
    let plain = path.unicodeScalars.allSatisfy {
        switch $0 {
        case "a"..."z", "A"..."Z", "0"..."9", "/", ".", "_", "-", "+", ",", ":", "@", "%": true
        default: false
        }
    }
    return "tack add \(plain ? path : shellQuoted(path))\(sheetOption(sheet)) a.png b.png"
}
