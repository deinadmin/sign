import SwiftUI

struct InstallView: View {
    @Environment(Store.self) private var store
    let app: Installable
    @State private var confirming = false

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                HStack(spacing: 16) {
                    AppIcon(image: app.image, size: 64)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(app.name).font(.title.weight(.semibold)).lineLimit(1)
                        Label("Signed · Version \(app.version)", systemImage: "checkmark.seal.fill")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                if !app.warnings.isEmpty { Warnings(items: app.warnings) }
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 24) {
                        DeviceList(app: app).frame(minWidth: 300)
                        LinkCard().frame(width: 264)
                    }
                    VStack(spacing: 24) {
                        DeviceList(app: app)
                        LinkCard().frame(width: 264)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Show in Finder", systemImage: "folder") { store.reveal(app.path) }
                    .help("Show the signed IPA in Finder")
                if store.draft != nil {
                    Button("Edit Options", systemImage: "slider.horizontal.3") { store.editAgain() }
                        .help("Change options and sign again")
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button("Done") { if store.isTransferring { confirming = true } else { store.done() } }
                    .prominent()
                    .keyboardShortcut(.cancelAction)
                    .confirmationDialog("An installation is still running", isPresented: $confirming) {
                        Button("Stop Installation", role: .destructive) { store.done() }
                    } message: { Text("Closing this screen also closes the link.") }
            }
        }
    }
}

private struct Warnings: View {
    let items: [String]

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("The app may crash at launch").fontWeight(.medium)
                ForEach(items, id: \.self) { Text($0).font(.callout).foregroundStyle(.secondary) }
            }
            Spacer()
        }
        .padding(14)
        .background(.orange.opacity(0.1), in: .rect(cornerRadius: 16))
    }
}

/// Rounded surface shared by the device list and the QR code.
private struct Card<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline).padding(.leading, 4)
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity)
                .surface()
        }
    }
}

private struct DeviceList: View {
    @Environment(Store.self) private var store
    let app: Installable

    var body: some View {
        Card(title: "Your devices") {
            if store.devices.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "ipad.and.iphone").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                    Text(!store.canInstallDirectly ? "Needs Xcode. Scan the code instead."
                         : store.devicesLoaded ? "Connect a device by USB or Wi‑Fi" : "Looking for devices")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 48)
            }
            ForEach(store.devices) { device in
                DeviceRow(app: app, device: device)
                if device != store.devices.last { Divider().padding(.leading, 62) }
            }
        }
    }
}

private struct DeviceRow: View {
    @Environment(Store.self) private var store
    let app: Installable
    let device: Device

    private var job: InstallState? { store.installs[device.id] }
    private var ready: Bool { device.online && app.allows(device) }

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: device.symbol).font(.system(size: 24, weight: .light))
                .foregroundStyle(ready ? AnyShapeStyle(.primary) : AnyShapeStyle(.tertiary))
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.name).fontWeight(.medium).foregroundStyle(ready ? .primary : .secondary)
                Text(device.detail).font(.callout).foregroundStyle(.secondary)
                if job?.state == "failed", let detail = job?.detail {
                    Text(detail.prefix(1).uppercased() + detail.dropFirst()).font(.callout).foregroundStyle(.red)
                        .textSelection(.enabled)
                }
            }
            Spacer(minLength: 8)
            action
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    @ViewBuilder private var action: some View {
        if job?.state == "running" {
            ProgressView().controlSize(.small).accessibilityLabel("Installing")
        } else if job?.state == "done" {
            Label("Installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        } else if !app.allows(device) {
            Text("Not in profile").font(.callout).foregroundStyle(.tertiary)
                .help("The certificate does not include this device.")
        } else if !device.online {
            Text("Offline").font(.callout).foregroundStyle(.tertiary)
        } else {
            Button(job == nil ? "Install" : "Try Again") { store.install(on: device) }
                .prominent()
                .pill()
                .accessibilityLabel("Install on \(device.name)")
        }
    }
}

private struct LinkCard: View {
    @Environment(\.accent) private var accent
    @Environment(Store.self) private var store
    @State private var copied = false

    var body: some View {
        Card(title: "Scan to install") {
            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white)
                    if let code = store.link?.code {
                        QRCode(rows: code).padding(18).transition(.blurReplace)
                    } else if store.link?.status == "failed" {
                        VStack(spacing: 10) {
                            Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                            Text(store.link?.error ?? "No connection").font(.callout).multilineTextAlignment(.center)
                        }
                        .foregroundStyle(.black.opacity(0.6)).padding(20)
                    } else {
                        VStack(spacing: 10) {
                            ProgressView().controlSize(.small).environment(\.colorScheme, .light)
                            Text("Creating a secure link").font(.callout).foregroundStyle(.black.opacity(0.5))
                        }
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                status.font(.callout).frame(height: 18)
                HStack(spacing: 8) {
                    if let text = store.link?.url, let url = URL(string: text) {
                        Button(copied ? "Copied" : "Copy Link", systemImage: copied ? "checkmark" : "link") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(text, forType: .string)
                            withAnimation(.snappy) { copied = true }
                            Task {
                                try? await Task.sleep(for: .seconds(1.6))
                                withAnimation(.snappy) { copied = false }
                            }
                        }
                        .contentTransition(.symbolEffect(.replace))
                        ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up").frame(width: 16, height: 16) }
                            .labelStyle(.iconOnly).buttonBorderShape(.circle).help("Share the link")
                    }
                    if store.link?.status != "starting", store.link != nil {
                        Button { store.newLink() } label: { Label("New Link", systemImage: "arrow.clockwise").frame(width: 16, height: 16) }
                            .labelStyle(.iconOnly).buttonBorderShape(.circle).help("Replace the link with a new one")
                    }
                }
                .buttonStyle(.glass)
                .pill()
                .frame(height: 32)
            }
            .padding(14)
        }
    }

    @ViewBuilder private var status: some View {
        switch store.link?.activity {
        case "opened": Label("Link opened", systemImage: "eye").foregroundStyle(.secondary)
        case "downloading": ProgressView(value: store.link?.progress ?? 0).tint(accent)
        case "downloaded": Label("Downloaded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        default:
            Text(store.link?.url == nil ? " " : "Works anywhere while this is open").foregroundStyle(.secondary)
        }
    }
}
