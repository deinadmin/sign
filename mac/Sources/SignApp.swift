import SwiftUI

@main
struct SignApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var store = Store()

    init() {
        // Sign is always blue like its icon. macOS prefers the accent color from System
        // Settings, so tell it, only for this process, that none was chosen there.
        // Then everything uses AccentColor from the asset catalog, also what `tint` does not
        // reach: selections, dialogs, focus rings.
        let defaults = UserDefaults.standard
        var arguments = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        arguments["AppleAccentColor"] = -2
        defaults.setVolatileDomain(arguments, forName: UserDefaults.argumentDomain)
    }

    var body: some Scene {
        Window("Sign", id: "main") {
            RootView()
                .environment(store)
                .frame(minWidth: 860, minHeight: 600)
                .onOpenURL { store.open([$0]) }
                .onAppear {
                    delegate.windowClosed = { store.windowClosed() }
                    store.windowOpened()
                }
        }
        .defaultSize(width: 980, height: 700)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .newItem) {
                Button(store.sync.phones.isEmpty ? "Pair iPhone…" : "Sync…", systemImage: "iphone.radiowaves.left.and.right") { store.pair() }
                    .disabled(store.setup != nil)
            }
            CommandGroup(after: .appInfo) {
                Button("Setup Assistant…", systemImage: "wand.and.stars") { store.showSetup() }
                    .disabled(!store.canShowSetup)
            }
            CommandGroup(replacing: .newItem) {
                Button("Open IPA…", systemImage: "arrow.down.app") { store.chooseIPA() }
                    .keyboardShortcut("o")
                Button("Download from Link…", systemImage: "link") { store.isEnteringLink = true }
                    .disabled(store.setup != nil)
                Divider()
                Button("Add Certificate…", systemImage: "checkmark.seal") { store.chooseCertificate() }
                Button("Add Tweak…", systemImage: "puzzlepiece.extension") { store.chooseTweak() }
            }
            CommandGroup(before: .sidebar) {
                ForEach(Array(Pane.allCases.enumerated()), id: \.element) { index, pane in
                    Button(pane.title, systemImage: pane.symbol) { store.pane = pane }
                        .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")))
                }
                Button("Reload", systemImage: "arrow.clockwise") { store.reload() }
                    .keyboardShortcut("r")
                Divider()
            }
        }
        Settings { SettingsView().environment(store) }
        MenuBarExtra("Sign", image: "MenuBarIcon") { MenuBarItems(store: store) }
    }
}

/// Sign stays in the menu bar when its window is closed. It is only in the Dock while the window is open.
final class AppDelegate: NSObject, NSApplicationDelegate {
    static let window = "main"
    var windowClosed: () -> Void = {}

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Opened at login: straight into the menu bar.
        let event = NSAppleEventManager.shared().currentAppleEvent?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue
        if event == keyAELaunchedAsLogInItem || UserDefaults.standard.bool(forKey: "loginItem") {
            DispatchQueue.main.async { NSApp.windows.first { $0.identifier?.rawValue == Self.window }?.close() }
        }
        NotificationCenter.default.addObserver(self, selector: #selector(willClose), name: NSWindow.willCloseNotification, object: nil)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func willClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window.identifier?.rawValue == Self.window else { return }
        windowClosed()
        NSApp.setActivationPolicy(.accessory)
    }
}

private struct MenuBarItems: View {
    @Environment(\.openWindow) private var openWindow
    let store: Store

    var body: some View {
        Button("Open Sign", action: open)
        if store.sync.phones.isEmpty {
            Button("Pair iPhone…", action: pair).disabled(store.setup != nil)
        } else {
            Divider()
            SyncStatus(sync: store.sync)
            Button("Sync Now") { store.sync.sync() }.disabled(store.sync.isSyncing)
            Button("Paired Devices…", action: pair)
        }
        Divider()
        Button("Quit Sign") { NSApp.terminate(nil) }
    }

    private func pair() {
        open()
        store.pair()
    }

    private func open() {
        openWindow(id: AppDelegate.window)
        NSApp.activate()
    }
}
