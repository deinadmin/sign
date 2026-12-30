import SignSync
import SwiftUI

/// The page of a device: pairing first, then the apps on it.
struct DeviceView: View {
    let entry: DeviceEntry

    var body: some View {
        ZStack {
            if entry.phone == nil { PairingPage(entry: entry).transition(.opacity) } else { AppsPage(entry: entry).transition(.opacity) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth, value: entry.phone == nil)
    }
}

/// The device on glass.
private struct DeviceTile: View {
    let symbol: String
    let size: CGFloat

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.46, weight: .ultraLight))
            .foregroundStyle(.tint)
            .frame(width: size, height: size)
            .glassEffect(.regular, in: .rect(cornerRadius: size * 0.23))
            .accessibilityHidden(true)
    }
}

// MARK: - Not paired

private struct PairingPage: View {
    @Environment(Store.self) private var store
    let entry: DeviceEntry

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            DeviceTile(symbol: entry.symbol, size: 148)
            Text("Pair “\(entry.name)”")
                .font(.title.weight(.semibold))
                .padding(.top, 28)
            Text("Sign on this Mac and on your \(entry.kind), working together.")
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            VStack(alignment: .leading, spacing: 16) {
                benefit("arrow.down.app", "Updates for your apps", "See what is installed and update it with a click.")
                benefit("arrow.triangle.2.circlepath", "Always in sync", "Certificates and sources are the same on both, also away from home.")
                benefit("lock", "Only for you", "Everything is encrypted on your devices before it gets into your Cloudflare account.")
            }
            .padding(20)
            .frame(maxWidth: 440, alignment: .leading)
            .surface()
            .padding(.top, 28)
            HStack(spacing: 10) {
                Button("Pair…", systemImage: "qrcode") { store.pair(another: true) }.prominent()
                InstallSignButton(entry: entry)
            }
            .pill()
            .padding(.top, 24)
            InstallSignNote(entry: entry)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .padding(.top, 14)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private func benefit(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol).font(.title2.weight(.light)).foregroundStyle(.tint).frame(width: 30).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Installs the iPhone app that comes with this Mac app.
private struct InstallSignButton: View {
    @Environment(Store.self) private var store
    let entry: DeviceEntry

    private var job: InstallState? { entry.device.flatMap { store.companions[$0.id] } }

    var body: some View {
        if job?.state == "running" {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Installing Sign")
            }
            .padding(.horizontal, 10)
        } else if job?.state == "done" {
            Label("Sign is installed", systemImage: "checkmark.circle.fill").foregroundStyle(.green).padding(.horizontal, 10)
        } else {
            Button(job == nil ? "Install Sign" : "Try Again", systemImage: "arrow.down.app") {
                if let device = entry.device { store.installCompanion(on: device) }
            }
            .buttonStyle(.glass)
            .disabled(!entry.isOnline || entry.device.flatMap { store.identity(for: $0) } == nil)
        }
    }
}

/// What is needed to install Sign, or what went wrong.
private struct InstallSignNote: View {
    @Environment(Store.self) private var store
    let entry: DeviceEntry

    var body: some View {
        Group {
            if let job = entry.device.flatMap({ store.companions[$0.id] }), job.state == "failed" {
                Text(job.detail.prefix(1).uppercased() + job.detail.dropFirst()).foregroundStyle(.red).textSelection(.enabled)
            } else if let text { Text(text).foregroundStyle(.secondary) }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var text: String? {
        guard entry.phone == nil else { return nil }
        guard let device = entry.device, device.online else {
            return store.canInstallDirectly ? "Connect it by USB or Wi‑Fi to install Sign from here. The pairing code can install it as well."
                : "Installing from here needs Xcode. The pairing code can install Sign as well."
        }
        if store.companions[device.id]?.state == "done" { return "Now pair it: open Sign on your \(entry.kind) and scan the code." }
        if store.certificatesLoaded, store.identity(for: device) == nil {
            return "None of your certificates includes this device, so Sign cannot be installed on it."
        }
        return "Sign is not on your \(entry.kind) yet? Install it first, or let the pairing code do it."
    }
}

// MARK: - Paired

private struct AppsPage: View {
    @Environment(Store.self) private var store
    let entry: DeviceEntry
    @State private var isUnpairing = false

    private var inventory: Inventory { store.inventory }
    private var isReading: Bool { entry.udid.map(inventory.reading.contains) ?? false }

    var body: some View {
        let rows = inventory.rows(on: entry)
        let updates = rows.filter(\.hasUpdate), others = rows.filter { !$0.hasUpdate }
        let signIsOld = inventory.signIsOld(on: entry), count = updates.count + (signIsOld ? 1 : 0)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                header.padding(.bottom, 10)
                if !signIsOld, store.companions[entry.udid ?? ""] != nil {
                    HStack { InstallSignButton(entry: entry); InstallSignNote(entry: entry) }.pill()
                }
                AccessNote(entry: entry)
                if rows.isEmpty, !signIsOld { empty } else {
                    if count > 0 {
                        title("Updates", count)
                        if signIsOld { SignRow(entry: entry) }
                        ForEach(updates, id: \.place) { InstalledRow(entry: entry, row: $0) }
                    }
                    if !others.isEmpty {
                        title("Installed", others.count).padding(.top, count == 0 ? 0 : 10)
                        ForEach(others, id: \.place) { InstalledRow(entry: entry, row: $0) }
                    }
                    footer
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .padding(.top, 8)
            .frame(maxWidth: 728)
            .frame(maxWidth: .infinity)
        }
        .toolbar { toolbar }
        .task(id: "\(entry.udid ?? "") \(entry.isOnline)") {
            if let udid = entry.udid, entry.isOnline { await inventory.read(udid, olderThan: 60) }
        }
        .confirmationDialog("Unpair “\(entry.name)”?", isPresented: $isUnpairing) {
            Button("Unpair", role: .destructive) { if let phone = entry.phone { store.sync.unpair(phone) } }
        } message: { Text("It keeps the certificates and sources it has, but gets no changes anymore.") }
    }

    private var header: some View {
        HStack(spacing: 18) {
            DeviceTile(symbol: entry.symbol, size: 84)
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name).font(.title.weight(.semibold)).lineLimit(1)
                if let device = entry.device { Text(device.detail).foregroundStyle(.secondary) }
                HStack(spacing: 7) {
                    Circle().fill(.green).frame(width: 7, height: 7)
                    if let seen = entry.phone?.seen {
                        Text("Paired, active \(seen, format: .relative(presentation: .named))")
                    } else { Text("Paired") }
                }
                .font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func title(_ text: String, _ count: Int) -> some View {
        HStack(spacing: 6) {
            Text(text).font(.title3.weight(.semibold))
            Text(count, format: .number).font(.title3).foregroundStyle(.tertiary).monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private var empty: some View {
        let problem = entry.udid.flatMap { inventory.problems[$0] }
        Group {
            if isReading {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Looking for apps").foregroundStyle(.secondary)
                }
            } else if inventory.date(of: entry.udid) != nil {
                EmptyState(title: "No Apps Yet", symbol: "arrow.down.app", text: "Apps you install with Sign appear here, together with their updates.",
                           button: ("Show Library", { store.pane = .library }))
            } else if !store.canInstallDirectly {
                EmptyState(title: "Xcode Is Missing", symbol: "hammer", text: "This Mac needs Xcode to see the apps on your \(entry.kind). The ones Sign installs there still appear here.")
            } else if entry.isOnline, let problem, let udid = entry.udid {
                EmptyState(title: "The Apps Cannot Be Read", symbol: "exclamationmark.triangle", text: problem,
                           button: ("Try Again", { Task { await inventory.read(udid) } }))
            } else {
                EmptyState(title: "Not in Reach", symbol: "wifi.slash", text: "Connect your \(entry.kind) by USB, or unlock it in the same Wi‑Fi, to see its apps.")
            }
        }
        .frame(maxWidth: .infinity, minHeight: 300)
    }

    private var footer: some View {
        Group {
            if isReading { Text("Looking for apps") } else if let date = inventory.date(of: entry.udid) {
                Text("Apps read \(date, format: .relative(presentation: .named))")
            } else { Text("The list comes from your \(entry.kind)") }
        }
        .font(.callout).foregroundStyle(.tertiary)
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarSpacer(.flexible)
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Check Now", systemImage: "arrow.clockwise") {
                store.sync.sync()
                Task { await store.catalog.refresh() }
                if let udid = entry.udid { Task { await inventory.read(udid) } }
            }
            .help("Look for installed apps and updates")
            .disabled(isReading)
            Menu {
                Button("Install Latest Sign", systemImage: "arrow.down.app") { if let device = entry.device { store.installCompanion(on: device) } }
                    .disabled(!entry.isOnline || entry.device.flatMap { store.identity(for: $0) } == nil)
                Button("Renew Access for Installing", systemImage: "key") { if let phone = entry.phone { store.sync.giveAccess(again: phone.id) } }
                    .disabled(entry.phone?.access == nil)
                Button("Sync Settings…", systemImage: "arrow.triangle.2.circlepath") { store.pair() }
                Divider()
                Button("Unpair…", systemImage: "iphone.slash", role: .destructive) { isUnpairing = true }
            } label: { Label("More", systemImage: "ellipsis") }
                .menuIndicator(.hidden)
                .help("More")
        }
    }
}

/// Sign on the iPhone installs apps without asking once it has a pairing file from this Mac.
private struct AccessNote: View {
    @Environment(Store.self) private var store
    let entry: DeviceEntry

    var body: some View {
        if let phone = entry.phone, phone.access == nil {
            let problem = store.sync.accessProblems[phone.id]
            HStack(spacing: 14) {
                Image(systemName: "cable.connector").font(.title2.weight(.light)).foregroundStyle(.tint).frame(width: 30).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Install without asking").fontWeight(.medium)
                    Text(problem ?? "Connect your \(entry.kind) with a cable once and unlock it. Then Sign can install apps there by itself.")
                        .font(.callout)
                        .foregroundStyle(problem == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.red))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if store.sync.preparing.contains(phone.id) { ProgressView().controlSize(.small) } else if problem != nil {
                    Button("Try Again") { store.sync.giveAccess(again: phone.id) }.buttonStyle(.glass).pill()
                }
            }
            .card(isButton: false)
        }
    }
}

/// Sign itself, when this Mac comes with a newer version than the one on the device.
private struct SignRow: View {
    @Environment(Store.self) private var store
    let entry: DeviceEntry

    private var job: InstallState? { store.companions[entry.udid ?? ""] }

    var body: some View {
        HStack(spacing: 14) {
            AppIcon(image: store.inventory.companion?.icon.flatMap(IconCache.image), size: 52)
            VStack(alignment: .leading, spacing: 2) {
                Text("Sign").fontWeight(.medium)
                if let job, job.state == "failed" {
                    Text(job.detail.prefix(1).uppercased() + job.detail.dropFirst())
                        .font(.callout).foregroundStyle(.red).lineLimit(3).textSelection(.enabled)
                } else { Text("This Mac has a newer version").font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if job?.state == "running" {
                HStack(spacing: 8) {
                    Text("Installing").font(.callout).foregroundStyle(.secondary)
                    ProgressView().controlSize(.small)
                }
            } else if job?.state == "done" {
                Label("Installed", systemImage: "checkmark.circle.fill").font(.callout).foregroundStyle(.green)  // until the next look
            } else {
                Button(job == nil ? "Update" : "Try Again") { if let device = entry.device { store.installCompanion(on: device) } }
                    .prominent().pill()
                    .disabled(problem != nil)
                    .help(problem ?? "")
                    .accessibilityLabel("Update Sign")
            }
        }
        .card(isButton: false)
    }

    private var problem: String? {
        guard entry.isOnline, let device = entry.device else { return "Connect your \(entry.kind) by USB or Wi‑Fi" }
        return store.identity(for: device) == nil ? "None of your certificates includes this device" : nil
    }
}

private struct InstalledRow: View {
    @Environment(Store.self) private var store
    let entry: DeviceEntry
    let row: Inventory.Row

    private var job: Inventory.Job? { store.inventory.jobs["\(entry.udid ?? "") \(row.id)"] }
    private var version: String { row.app.mark.version ?? row.app.version }

    var body: some View {
        HStack(spacing: 14) {
            if let icon = store.inventory.icon(of: row.app) { AppIcon(image: icon, size: 52) } else { RemoteIcon(url: row.match?.app.iconURL) }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.app.name).fontWeight(.medium).lineLimit(1)
                if case .failed(let problem) = job {
                    Text(problem).font(.callout).foregroundStyle(.red).lineLimit(3).textSelection(.enabled)
                } else { Text(detail).font(.callout).foregroundStyle(.secondary).lineLimit(1) }
            }
            Spacer(minLength: 4)
            if row.hasUpdate { action }
        }
        .card(isButton: false)
        .contextMenu {
            let sources = store.inventory.sources(of: row.app)
            if !sources.isEmpty, let udid = entry.udid {
                Picker("Get Updates From", selection: choice(udid)) {
                    ForEach(sources, id: \.id) { Text($0.name).tag($0.id) }
                    Text("No Updates").tag("")
                }
            }
            Button("Copy Bundle ID", systemImage: "document.on.document") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(row.id, forType: .string)
            }
        }
    }

    private func choice(_ udid: Device.ID) -> Binding<String> {
        Binding { row.app.choice ?? row.match?.source.sourceID ?? "" } set: { store.inventory.choose($0, for: row.app, on: udid) }
    }

    private var detail: String {
        let new = row.hasUpdate ? row.match?.app.currentVersion : nil
        return [new.map { "\(version) → \($0)" } ?? "Version \(version)", row.source ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder private var action: some View {
        switch job {
        case .downloading(let url): working("Downloading", progress(of: url))
        case .signing: working("Signing", nil)
        case .installing, .finishing: working("Installing", nil)
        case .failed, nil:
            Button(job == nil ? "Update" : "Try Again") { store.inventory.update(row, on: entry) }
                .prominent().pill()
                .disabled(!entry.isOnline)
                .help(entry.isOnline ? "" : "Connect your \(entry.kind) by USB or Wi‑Fi")
                .accessibilityLabel("Update \(row.app.name)")
        }
    }

    private func progress(of url: URL?) -> Double? {
        if let url, case .running(let progress) = store.catalog.downloads[url] { progress } else { nil }
    }

    private func working(_ text: String, _ progress: Double?) -> some View {
        HStack(spacing: 8) {
            Text(text).font(.callout).foregroundStyle(.secondary)
            if let progress { ProgressView(value: progress).progressViewStyle(.circular).controlSize(.small) } else { ProgressView().controlSize(.small) }
        }
    }
}
