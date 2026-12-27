import AppKit
import TackViewer

/// The items of `pasteboard`, a drag's or the clipboard's, in the order it holds them.
@MainActor
func offeredItems(on pasteboard: NSPasteboard) -> [OfferedItem] {
    (pasteboard.pasteboardItems ?? []).map { item in
        guard let text = item.string(forType: .fileURL) ?? item.string(forType: .URL), let url = URL(string: text)
        else { return .notAFile }
        // The Finder can name a file by its number on the disk: its path takes the place of that.
        return .url((url as NSURL).filePathURL ?? url)
    }
}

extension ClipboardReader {
    /// The Mac's clipboard. Of what it holds, not only the types, something is read for a paste alone.
    @MainActor static var general: ClipboardReader {
        let clipboard = NSPasteboard.general
        return ClipboardReader(
            changeCount: { clipboard.changeCount }, types: { (clipboard.types ?? []).map(\.rawValue) },
            files: { offeredItems(on: clipboard) }, bytes: { clipboard.data(forType: NSPasteboard.PasteboardType($0)) })
    }
}
