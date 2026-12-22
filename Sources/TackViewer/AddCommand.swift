/// The command that adds images to the board at `path`, as a shell takes it: the path stands in single quotes when it
/// holds more than ASCII letters, digits and signs a shell gives no meaning to.
public func addCommand(forBoardAt path: String) -> String {
    let plain = path.unicodeScalars.allSatisfy {
        switch $0 {
        case "a"..."z", "A"..."Z", "0"..."9", "/", ".", "_", "-", "+", ",", ":", "@", "%": true
        default: false
        }
    }
    // By scalars: an accent after a quote joins it into one character, which is still a quote to the shell.
    let escaped = path.unicodeScalars.map { $0 == "'" ? "'\\''" : String($0) }.joined()
    return "tack add \(plain ? path : "'\(escaped)'") a.png b.png"
}
