import AppKit

/// Has assistive technology say `words`. An announcement is the app's, whichever element has the focus.
@MainActor
func announce(_ words: String) {
    NSAccessibility.post(
        element: NSApp as Any, notification: .announcementRequested,
        userInfo: [.announcement: words, .priority: NSAccessibilityPriorityLevel.high.rawValue])
}
