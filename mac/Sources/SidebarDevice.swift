import SwiftUI

/// Symbol at the end: reachable for installing. Green dot: paired, syncs through Cloudflare.
struct SidebarDevice: View {
    struct Entry: Identifiable {
        let device: Device?
        let phone: SyncCenter.Phone?

        var id: String { device?.id ?? phone?.id ?? "" }
        var isOnline: Bool { device?.online == true }
        var name: String { device?.name ?? phone?.name ?? "" }
        var symbol: String { device?.symbol ?? (phone?.model?.hasPrefix("iPad") == true ? "ipad" : "iphone") }
        var notes: [String] {
            var notes: [String] = []
            if let device { notes += [device.detail, isOnline ? "Ready to install" : "Not reachable for installing"] }
            if phone != nil { notes.append("Syncs through Cloudflare") }
            return notes
        }
    }

    @Environment(\.accent) private var accent
    let entry: Entry
    @State private var isOpen = false

    var body: some View {
        Button { isOpen.toggle() } label: { row.contentShape(.rect) }
            .buttonStyle(.plain)
            .popover(isPresented: $isOpen, arrowEdge: .trailing) { DevicePanel(entry: entry) { isOpen = false } }
    }

    private var row: some View {
        Label {
            HStack(spacing: 6) {
                Text(entry.name).lineLimit(1)
                Spacer(minLength: 4)
                if entry.isOnline {
                    Image(systemName: entry.device?.link == "USB" ? "cable.connector" : "wifi")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if entry.phone != nil { Circle().fill(.green).frame(width: 7, height: 7) }
            }
        } icon: { Image(systemName: entry.symbol).foregroundStyle(accent) }
            .foregroundStyle(entry.isOnline || entry.phone != nil ? .primary : .secondary)
            .selectionDisabled()
            .help(entry.notes.joined(separator: " · "))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([entry.name] + entry.notes).joined(separator: ", "))
    }
}

/// What a click on a device offers: Sign for the iPhone, and pairing.
private struct DevicePanel: View {
    @Environment(Store.self) private var store
    let entry: SidebarDevice.Entry
    let close: () -> Void

    private var job: InstallState? { entry.device.flatMap { store.companions[$0.id] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: entry.symbol).font(.system(size: 30, weight: .light)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name).font(.headline)
                    if let device = entry.device { Text(device.detail).font(.callout).foregroundStyle(.secondary) }
                }
            }
            HStack(spacing: 8) {
                Circle().fill(entry.phone == nil ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.green)).frame(width: 7, height: 7)
                if let phone = entry.phone {
                    if let seen = phone.seen {
                        Text("Syncs through Cloudflare, active \(seen, format: .relative(presentation: .named))")
                    } else { Text("Syncs through Cloudflare") }
                } else { Text("Not paired") }
            }
            .font(.callout)
            Divider()
            install
            Button(entry.phone == nil ? "Pair…" : "Sync Settings…") {
                close()
                store.pair(another: entry.phone == nil)
            }
            .buttonStyle(.glass).pill()
        }
        .padding(18)
        .frame(width: 290, alignment: .leading)
    }

    @ViewBuilder private var install: some View {
        if job?.state == "running" {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text("Installing Sign")
            }
        } else if job?.state == "done" {
            Label("Sign is installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            if entry.phone == nil { note("Now pair it to sync certificates and sources.") }
        } else if let device = entry.device, device.online {
            if store.identity(for: device) == nil {
                note("None of your certificates includes this device, so Sign cannot be installed on it.")
            } else {
                note(entry.phone == nil ? "Install Sign to use your certificates and sources on this device." : "This Mac has the latest version of Sign for this device.")
                Button(job == nil ? entry.phone == nil ? "Install Sign" : "Install Latest Version" : "Try Again") { store.installCompanion(on: device) }
                    .prominent().pill()
            }
            if let job, job.state == "failed" {
                Text(job.detail.prefix(1).uppercased() + job.detail.dropFirst()).font(.callout).foregroundStyle(.red).textSelection(.enabled)
            }
        } else if store.canInstallDirectly {
            note("Connect it by USB or Wi‑Fi to install Sign from here. The pairing code can install it as well.")
        } else {
            note("Installing from here needs Xcode. The pairing code can install Sign as well.")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}
