import Foundation
import OSLog
import TackCore

/// An image pasted on a window, to make a PNG file of for an add to take. The app makes the file off the main thread, then gives
/// what came of it to `AppRouting.converted`.
public final class PastedImage: Equatable, Sendable {
    /// Where the image goes, whatever the window shows once the file is made.
    enum Destination: Equatable, Sendable {
        /// A temporary board made of it.
        case blankBoard
        /// This sheet of a temporary board.
        case draft(DraftID, SheetID)
        /// This sheet of the saved board of the window, while that is in this folder.
        case savedBoard(SheetID, in: FileID)
    }

    let window: WindowID
    let request: OpenRequest
    let destination: Destination
    private let bytes: Data

    init(_ bytes: Data, on window: WindowID, for request: OpenRequest, to destination: Destination) {
        self.bytes = bytes
        self.window = window
        self.request = request
        self.destination = destination
    }

    public static func == (left: PastedImage, right: PastedImage) -> Bool { left === right }

    /// Checks the image and makes the file, here: it takes as long as the image is large, so runs off the main thread. Refused,
    /// it leaves no file.
    public func perform() -> CompletedPaste {
        CompletedPaste(paste: self, outcome: Result { () throws(PasteRefusal) in
            let png: Data
            do throws(CopiedImageProblem) {
                png = try stillPNG(of: bytes)
            } catch {
                throw .image(error)
            }
            do {
                return try PastedFile(png)
            } catch {
                throw .failed(reason: error.localizedDescription)
            }
        })
    }
}

/// A pasted image and what came of it. Only `PastedImage.perform` makes one.
public struct CompletedPaste: Sendable {
    let paste: PastedImage
    let outcome: Result<PastedFile, PasteRefusal>

    fileprivate init(paste: PastedImage, outcome: Result<PastedFile, PasteRefusal>) {
        self.paste = paste
        self.outcome = outcome
    }
}

/// The PNG file of an image pasted, alone in a folder under the system's temporary folder which only the user can open. It
/// stays while an add of it is made, or can be made again.
public struct PastedFile: Hashable, Sendable {
    let url: URL

    /// Makes the file. Failed, it leaves nothing.
    fileprivate init(_ png: Data) throws {
        let folder = FileManager.default.temporaryDirectory
            .appending(path: "tack-paste-\(UUID().uuidString.lowercased())", directoryHint: .isDirectory)
        url = folder.appending(path: "Screenshot.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            try png.write(to: url, options: .withoutOverwriting)
        } catch {
            remove()
            throw error
        }
    }

    /// Removes the file with its folder. What cannot be removed is left to the system, which clears its temporary folder
    /// itself, and the log says so.
    public func remove() {
        let folder = url.deletingLastPathComponent()
        do {
            try FileManager.default.removeItem(at: folder)
        } catch CocoaError.fileNoSuchFile {
            return
        } catch {
            Logger(subsystem: "com.hexul.tack", category: "paste")
                .error("could not remove \(folder.filePath, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }
}
