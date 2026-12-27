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
                        Label("\(app.installable ? "Signed" : "Saved") · Version \(app.version)",
                              systemImage: app.installable ? "checkmark.seal.fill" : "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                if !app.warnings.isEmpty { Warnings(items: app.warnings) }
                if let note = app.note {
                    Label(note, systemImage: "info.circle").foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                if app.installable {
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
                } else {
                    ContentUnavailableView {
                        Label("The IPA was saved", systemImage: "checkmark.circle")
                    } description: {
                        Text("It is not signed with a certificate, so iOS does not install it.")
                    } actions: {
                        Button("Show in Finder") { store.reveal(app.path) }.buttonStyle(.glass).pill()
                    }
                    .padding(.vertical, 24)
                    .surface()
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
                    .help("Show the IPA in Finder")
                if store.draft != nil, !app.originalRemoved {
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
            if let mac = store.mac {
                DeviceRow(app: app, device: mac)
                Divider().padding(.leading, 62)
            }
            if store.devices.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "ipad.and.iphone").font(.system(size: 30, weight: .light)).foregroundStyle(.secondary)
                    Text(!store.canInstallDirectly ? "Needs Xcode. Scan the code instead."
                         : store.devicesLoaded ? "Connect a device by USB or Wi‑Fi" : "Looking for devices")
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, store.mac == nil ? 48 : 32)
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
                .help(device.isMac ? "The certificate does not include this Mac." : "The certificate does not include this device.")
        } else if !device.online {
            Text("Offline").font(.callout).foregroundStyle(.tertiary)
        } else {
            Button(job == nil ? "Install" : "Try Again") { store.install(on: device) }
                .prominent()
                .pill()
                .accessibilityLabel("Install on \(device.isMac ? "this Mac" : device.name)")
        }
    }
}

private struct LinkCard: View {
    @Environment(Store.self) private var store

    var body: some View {
        Card(title: "Scan to install") {
            LinkCode(link: store.link, label: "QR code to install the app") { store.newLink() }.padding(14)
        }
    }
}
