import SwiftUI

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @State private var dropping = false
    @State private var accent = Color.brand

    var body: some View {
        ZStack {
            if let setup = store.setup {
                OnboardingView(setup: setup).transition(.opacity)
            } else {
                library.transition(.opacity)
            }
        }
        .alert("Something went wrong", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
            if store.serviceStopped { Button("Restart Service") { store.restart() } }
            Button("OK", role: .cancel) {}
        } message: { Text(store.error ?? "") }
    }

    private var library: some View {
        NavigationSplitView {
            List(selection: Binding(get: { store.pane }, set: { store.pane = $0 ?? store.pane })) {
                Section {
                    ForEach(Pane.allCases) { pane in
                        Label { Text(pane.title) } icon: { Image(systemName: pane.symbol).foregroundStyle(accent) }.tag(pane)
                    }
                }
                Section("Devices") {
                    ForEach(store.devices) { SidebarDevice(device: $0) }
                    if !store.canInstallDirectly {
                        Text("Needs Xcode").font(.callout).foregroundStyle(.tertiary)
                            .help("Apps can still be installed with the QR code.")
                    } else if store.devicesLoaded, store.devices.isEmpty {
                        Text("Connect by USB or Wi‑Fi").font(.callout).foregroundStyle(.tertiary)
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 216, max: 280)
        } detail: {
            ZStack { detail }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Ambience(image: glow) }
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        }
        .dropDestination(for: URL.self) { urls, _ in
            store.open(urls)
            return true
        } isTargeted: { dropping = $0 }
        .overlay { if dropping { DropHighlight() } }
        .environment(\.accent, accent)
        .onChange(of: glowSource, initial: true) {
            withAnimation(.smooth) { accent = glow.flatMap(Color.init(icon:)) ?? .brand }
        }
        .animation(.snappy, value: dropping)
        .onChange(of: scenePhase) { if scenePhase == .active, !store.serviceStopped { store.reload() } }
    }

    @ViewBuilder private var detail: some View {
        switch store.pane {
        case .sign: SignView(phase: store.phase).transition(.blurReplace)
        case .apps: SignedAppsView().transition(.blurReplace)
        case .certificates: CertificatesView().transition(.blurReplace)
        case .tweaks: TweaksView().transition(.blurReplace)
        }
    }

    /// Changes when `glow` shows another icon.
    private var glowSource: String? {
        guard store.pane == .sign else { return nil }
        return switch store.phase {
        case .empty, .opening: nil
        case .editing, .signing: store.draft.map { $0.icon?.path ?? $0.app.path }
        case .installing(let app): app.path
        }
    }

    private var glow: NSImage? {
        guard store.pane == .sign else { return nil }
        return switch store.phase {
        case .empty, .opening: nil
        case .editing, .signing: store.draft?.image
        case .installing(let app): app.image
        }
    }
}

private struct SidebarDevice: View {
    let device: Device

    var body: some View {
        Label {
            HStack {
                Text(device.name).lineLimit(1)
                Spacer(minLength: 4)
                Circle()
                    .fill(device.online ? AnyShapeStyle(.green) : AnyShapeStyle(.quaternary))
                    .frame(width: 7, height: 7)
            }
        } icon: { Image(systemName: device.symbol) }
            .foregroundStyle(device.online ? .primary : .secondary)
            .listItemTint(.monochrome)
            .selectionDisabled()
            .help(device.detail + (device.online ? "" : " · Offline"))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(device.name), \(device.online ? "online" : "offline")")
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
