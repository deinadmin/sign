import SwiftUI

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var dropping = false
    @State private var accent = Color.brand
    /// The page the accent was last set for.
    @State private var accentPage = ""

    var body: some View {
        ZStack {
            if let setup = store.setup {
                OnboardingView(setup: setup).transition(.opacity)
            } else {
                window.transition(.opacity)
            }
        }
        .modifier(ErrorAlert(isActive: !store.isPairing))
    }

    private var window: some View {
        NavigationSplitView {
            List(selection: selection) {
                Section {
                    ForEach(Pane.allCases) { pane in
                        Label { Text(pane.title) } icon: { Image(systemName: pane.symbol).foregroundStyle(accent) }
                            .background { GraySelection() }
                            .tag(Place.pane(pane))
                    }
                }
                Section("Devices") {
                    ForEach(store.deviceEntries) { entry in
                        SidebarDevice(entry: entry, updates: store.inventory.updates(on: entry))
                            .background { GraySelection() }
                            .tag(Place.device(entry.id))
                    }
                    if !store.canInstallDirectly {
                        Text("Needs Xcode").font(.callout).foregroundStyle(.tertiary)
                            .help("Apps can still be installed with the QR code.")
                    } else if store.devicesLoaded, store.devices.isEmpty, store.sync.phones.isEmpty {
                        Text("Connect by USB or Wi‑Fi").font(.callout).foregroundStyle(.tertiary)
                    }
                    if store.sync.phones.isEmpty {
                        Button { store.pair() } label: {
                            Label { Text("Pair iPhone…") } icon: { Image(systemName: "qrcode").foregroundStyle(accent) }
                        }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Show a code that connects Sign on your iPhone with this Mac")
                    } else {
                        Button { store.pair() } label: { SyncRow(sync: store.sync) }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Paired devices and sync")
                    }
                }
            }
            .animation(.smooth, value: accent)  // the pages fade as a whole instead
            .navigationSplitViewColumnWidth(min: 200, ideal: 216, max: 280)
        } detail: {
            // An overlay does not pass on the size of its content. The window would measure
            // the whole pages for it again, for every frame of a transition.
            Color.clear
                .overlay { ZStack { detail } }
                .background { Ambience(image: glow) }
                .titleBar()
                .transaction(value: page) { if $0.animation != nil { $0.animation = PageBlur.animation } }  // the sidebar switches at once
                .background { PageBlur(page: page) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            store.open(urls)
            return true
        } isTargeted: { dropping = $0 }
        .overlay { if dropping { DropHighlight() } }
        .sheet(isPresented: Bindable(store).isPairing) { SyncView(sync: store.sync).environment(\.accent, .brand) }
        .modifier(LinkPrompt())
        .environment(\.accent, accent)
        .environment(\.page, page)
        .onChange(of: glowSource, initial: true) {
            // Another page fades in with its color. On the same page, the color itself has to change smoothly.
            withAnimation(accentPage == page ? .smooth : nil) { accent = glow.flatMap(Color.init(icon:)) ?? .brand }
            accentPage = page
        }
        .animation(.snappy, value: dropping)
        .onChange(of: scenePhase) { if scenePhase == .active, !store.serviceStopped { store.reload() } }
    }

    /// What can be selected in the sidebar.
    private enum Place: Hashable {
        case pane(Pane), device(DeviceEntry.ID)
    }

    private var selection: Binding<Place?> {
        Binding {
            store.openDevice.map { .device($0.id) } ?? .pane(store.pane)
        } set: { place in
            switch place {
            case .pane(let pane): store.pane = pane
            case .device(let id): store.device = id
            case nil: break
            }
        }
    }

    @ViewBuilder private var detail: some View {
        if let entry = store.openDevice {
            DeviceView(entry: entry).id(entry.id).page()
        } else {
            switch store.pane {
            case .library: SignView(phase: store.phase).transition(.opacity)
            case .store: StoreView(catalog: store.catalog).page()
            case .certificates: CertificatesView().page()
            case .tweaks: TweaksView().page()
            }
        }
    }

    /// Changes when the detail column shows another screen.
    private var page: String {
        if let entry = store.openDevice { return "device \(entry.id)" }
        return store.pane == .library ? "library \(store.phase.key)" : store.pane.rawValue
    }

    /// Changes when `glow` shows another icon.
    private var glowSource: String? {
        if store.openDevice != nil { return nil }
        if store.pane == .store { return store.catalog.glow?.id }
        guard store.pane == .library else { return nil }
        return switch store.phase {
        case .empty, .opening: nil
        case .editing, .signing: store.draft.map { $0.icon?.id ?? $0.app.path }
        case .installing(let app): app.path
        }
    }

    private var glow: NSImage? {
        if store.openDevice != nil { return nil }
        if store.pane == .store { return store.catalog.glow?.image }
        guard store.pane == .library else { return nil }
        return switch store.phase {
        case .empty, .opening: nil
        case .editing, .signing: store.draft?.image
        case .installing(let app): app.image
        }
    }
}

/// A window behind a sheet cannot show an alert, so the sheet has its own.
struct ErrorAlert: ViewModifier {
    @Environment(Store.self) private var store
    let isActive: Bool

    func body(content: Content) -> some View {
        content.alert("Something went wrong", isPresented: Binding(get: { isActive && store.error != nil }, set: { if !$0 { store.error = nil } })) {
            if store.serviceStopped { Button("Restart Service") { store.restart() } }
            Button("OK", role: .cancel) {}
        } message: { Text(store.error ?? "") }
    }
}

/// Keeps the selection of the list around it gray. With the keyboard focus, macOS fills it with the accent color,
/// and the icons in that color disappear. `focusable(false)` does not stop the list from getting the focus.
private struct GraySelection: NSViewRepresentable {
    func makeNSView(context: Context) -> Finder { Finder() }
    func updateNSView(_ view: Finder, context: Context) { view.update() }

    final class Finder: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            update()
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func update() {
            var view = superview
            while let current = view, !(current is NSTableView) { view = current.superview }
            guard let table = view as? NSTableView else { return }
            table.refusesFirstResponder = true
            if let window, window.firstResponder === table { window.makeFirstResponder(nil) }
        }
    }
}

private struct SyncRow: View {
    @Environment(\.accent) private var accent
    let sync: SyncCenter

    var body: some View {
        Label {
            HStack {
                Text("Sync")
                Spacer(minLength: 4)
                if sync.question != nil || sync.problem != nil {
                    Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                } else if sync.isSyncing { ProgressView().controlSize(.mini) }
            }
        } icon: { Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(accent) }
    }
}

private struct DropHighlight: View {
    @Environment(\.accent) private var accent

    var body: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .strokeBorder(accent, lineWidth: 3)
            .background(accent.opacity(0.08), in: .rect(cornerRadius: 22))
            .padding(8)
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .transition(.opacity)
    }
}
