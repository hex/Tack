import AppKit

/// Offers one picture to the services that can share it, and tells `onEnd` how that ended.
@MainActor
final class SharePicker: NSObject, @preconcurrency NSSharingServicePickerDelegate, NSSharingServiceDelegate {
    enum End {
        case shared
        case cancelled
        /// The service failed, for this reason.
        case failed(String)
    }

    private let picker: NSSharingServicePicker
    private let onEnd: (End) -> Void

    init(_ picture: URL, onEnd: @escaping (End) -> Void) {
        picker = NSSharingServicePicker(items: [picture])
        self.onEnd = onEnd
        super.init()
        picker.delegate = self
    }

    /// Shows the services above `rect` of `view`.
    func show(above rect: NSRect, of view: NSView) {
        picker.show(relativeTo: rect, of: view, preferredEdge: .maxY)
    }

    /// Tells `onEnd` once AppKit's call is over: `onEnd` lets go of the picker that made it.
    private func end(_ end: End) {
        DispatchQueue.main.async {
            MainActor.assumeIsolated { self.onEnd(end) }
        }
    }

    func sharingServicePicker(_ picker: NSSharingServicePicker, didChoose service: NSSharingService?) {
        if service == nil { end(.cancelled) }
    }

    func sharingServicePicker(
        _ picker: NSSharingServicePicker, delegateFor service: NSSharingService
    ) -> (any NSSharingServiceDelegate)? {
        self
    }

    func sharingService(_ service: NSSharingService, didShareItems items: [Any]) {
        end(.shared)
    }

    func sharingService(_ service: NSSharingService, didFailToShareItems items: [Any], error: any Error) {
        end((error as? CocoaError)?.code == .userCancelled ? .cancelled : .failed(error.localizedDescription))
    }
}
