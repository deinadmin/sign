import SwiftUI

@main
struct SignApp: App {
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
                .task { store.start() }
        }
        .defaultSize(width: 980, height: 700)
        .windowToolbarStyle(.unified(showsTitle: false))
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Setup Assistant…", systemImage: "wand.and.stars") { store.showSetup() }
                    .disabled(!store.canShowSetup)
            }
            CommandGroup(replacing: .newItem) {
                Button("Open IPA…", systemImage: "arrow.down.app") { store.chooseIPA() }
                    .keyboardShortcut("o")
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
    }
}
