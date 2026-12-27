import AppKit
import Sparkle
import SwiftUI

/// The app's settings, in one window: a sidebar with its panes, and the one chosen beside it. Each setting acts at once,
/// in every window open. The window opens on the sheets the first time, and then on the pane it showed last.
@MainActor
final class SettingsWindowController {
    private static let size = NSSize(width: 680, height: 566)
    private static let sidebarWidth = 200.0

    private let window = NSWindow(
        contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView], backing: .buffered,
        defer: false)

    /// `updater` looks for updates of Tack; nil when this copy gets none. The other settings are kept in `defaults`.
    init(updater: SPUUpdater?, defaults: UserDefaults = .standard) {
        let sheets = SettingsPane("Sheets", symbol: "rectangle.on.rectangle", color: .orange) { SheetsPane(defaults: defaults) }
        let shown = ShownPane(sheets, of: [
            SettingsPane("General", symbol: "gearshape", color: .gray) { GeneralPane(updater: updater) },
            sheets,
            SettingsPane("About", symbol: "info", color: .gray) { AboutPane() },
        ])

        window.title = "Settings"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        // Makes the title bar as high as a board's, with the window buttons in the middle of it.
        window.toolbar = SpaceToolbar()
        window.toolbarStyle = .unified
        window.appearance = NSAppearance(named: .darkAqua)
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.tabbingMode = .disallowed
        // Over a board in full screen too, where it was asked for.
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]

        // SwiftUI's own split view gives its sidebar another width than asked for, and lets it be closed for good.
        let sidebar = NSSplitViewItem(sidebarWithViewController: Self.host(SettingsSidebar(shown: shown)))
        sidebar.minimumThickness = Self.sidebarWidth
        sidebar.maximumThickness = Self.sidebarWidth
        sidebar.canCollapse = false
        let split = NSSplitViewController()
        split.splitViewItems = [sidebar, NSSplitViewItem(viewController: Self.host(ShownPaneView(shown: shown)))]
        window.contentViewController = split
        window.setContentSize(Self.size)
        window.center()
    }

    /// Holds `view` as large as the window has it, and leaves the title and the toolbar to the window.
    private static func host(_ view: some View) -> NSViewController {
        let host = NSHostingController(rootView: view)
        host.sizingOptions = []
        host.sceneBridgingOptions = []
        return host
    }

    func show() {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
    }
}

/// One pane of the settings.
private struct SettingsPane: Identifiable {
    let name: String
    let symbol: String
    let color: Color
    /// Makes its groups of settings each time it shows.
    let groups: () -> AnyView

    var id: String { name }

    init(_ name: String, symbol: String, color: Color, @ViewBuilder groups: @escaping () -> some View) {
        self.name = name
        self.symbol = symbol
        self.color = color
        self.groups = { AnyView(groups()) }
    }
}

/// The panes there are, and the one the window shows.
@MainActor
@Observable
private final class ShownPane {
    /// In the order of the sidebar, with the last one at its bottom.
    let panes: [SettingsPane]
    var id: SettingsPane.ID

    init(_ shown: SettingsPane, of panes: [SettingsPane]) {
        self.panes = panes
        id = shown.id
    }

    var pane: SettingsPane { panes.first { $0.id == id }! }
}

private struct SettingsSidebar: View {
    @Bindable var shown: ShownPane
    private static let rowHeight = 36.0
    private static let bottomGap = 10.0

    var body: some View {
        GeometryReader { room in
            List(selection: $shown.id) {
                ForEach(shown.panes.dropLast(), content: row)
                // The room between the last one, at the bottom, and the others. The arrow keys go past it.
                Color.clear
                    .frame(height: max(0, room.size.height - Double(shown.panes.count) * Self.rowHeight - Self.bottomGap))
                    .listRowInsets(.vertical, 0)
                    .selectionDisabled()
                    .accessibilityHidden(true)
                row(shown.panes.last!)
            }
            .listStyle(.sidebar)
        }
    }

    private func row(_ pane: SettingsPane) -> some View {
        Label {
            Text(pane.name)
        } icon: {
            Image(systemName: pane.symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 24, height: 24)
                .background(pane.color.gradient, in: .rect(cornerRadius: 6))
        }
        .frame(height: Self.rowHeight)
        .listRowInsets(.vertical, 0)
        .tag(pane.id)
    }
}

/// The pane chosen: its name in the row of the window buttons, and its groups below.
private struct ShownPaneView: View {
    let shown: ShownPane

    var body: some View {
        Form { shown.pane.groups() }
            .formStyle(.grouped)
            .overlay(alignment: .topLeading) {
                GeometryReader { room in
                    Text(shown.pane.name)
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                        .frame(height: room.safeAreaInsets.top)
                        .padding(.leading, 20)
                        .offset(y: -room.safeAreaInsets.top)
                }
            }
    }
}

// MARK: - The panes

private struct GeneralPane: View {
    let updater: SPUUpdater?
    @State private var checksByItself: Bool
    @State private var canCheck: Bool

    init(updater: SPUUpdater?) {
        self.updater = updater
        checksByItself = updater?.automaticallyChecksForUpdates ?? false
        canCheck = updater?.canCheckForUpdates ?? false
    }

    var body: some View {
        Section("Updates") {
            // Sparkle keeps this setting itself, and sets it too when it asks the person whether to check.
            Toggle("Check for updates automatically", isOn: Binding {
                checksByItself
            } set: {
                updater?.automaticallyChecksForUpdates = $0
            })
                .disabled(updater == nil)
                .onReceive(updater.publisher.flatMap { $0.publisher(for: \.automaticallyChecksForUpdates) }) { checksByItself = $0 }
            LabeledContent {
                Button("Check Now") { updater?.checkForUpdates() }
                    .disabled(!canCheck)
                    .onReceive(updater.publisher.flatMap { $0.publisher(for: \.canCheckForUpdates) }) { canCheck = $0 }
            } label: {
                Text("Tack \(infoString("CFBundleShortVersionString"))")
                if updater == nil { Text("This copy of Tack gets no updates.") }
            }
        }
    }
}

private struct SheetsPane: View {
    let defaults: UserDefaults
    private static let title = "Show sheets in"

    var body: some View {
        Section(Self.title) {
            SheetStyles(name: Self.title, defaults: defaults)
                .fixedSize()
                .frame(maxWidth: .infinity)
        }
        Section {
            LabeledContent {
                Text("View > All Sheets")
                    .foregroundStyle(.secondary)
            } label: {
                Text("All Sheets")
                Text("Every sheet of the board at once")
            }
        }
    }
}

/// The tiles are AppKit's: SwiftUI makes no radio button that looks other than the system's.
private struct SheetStyles: NSViewRepresentable {
    let name: String
    let defaults: UserDefaults

    func makeNSView(context: Context) -> SheetStyleTiles {
        SheetStyleTiles(named: name, in: defaults)
    }

    func updateNSView(_ tiles: SheetStyleTiles, context: Context) {}
}

private struct AboutPane: View {
    var body: some View {
        Section {
            HStack(spacing: 16) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Tack")
                        .font(.title2.weight(.semibold))
                    Text("Version \(infoString("CFBundleShortVersionString")) (\(infoString("CFBundleVersion")))")
                        .foregroundStyle(.secondary)
                    Text(infoString("NSHumanReadableCopyright"))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }
}

/// What the app's Info.plist has for `key`.
private func infoString(_ key: String) -> String {
    guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String else {
        fatalError("Info.plist has no \(key) string")
    }
    return value
}
