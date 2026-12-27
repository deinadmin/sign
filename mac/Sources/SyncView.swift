import SignCloud
import SignSync
import SwiftUI

/// The sheet for paired iPhones: signing in with Cloudflare, the code, and what is paired.
struct SyncView: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let sync: SyncCenter

    var body: some View {
        VStack(spacing: 18) {
            if let guest = sync.guest {
                let name = name(of: guest)
                Question(title: "Pair with “\(name)”?", symbol: "iphone.badge.checkmark",
                         text: "Your certificates, their passwords and your sources will be shared with it. Check that it shows this number:") {
                    Text(guest.code).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().textSelection(.enabled)
                    HStack {
                        Button("Decline", role: .cancel) { sync.decline() }.buttonStyle(.glass)
                        Button("Pair") { sync.accept(as: name) }.prominent()
                    }
                    .pill()
                }
            } else if let phone = sync.newPhone {
                Question(title: "Paired with “\(phone.name)”", symbol: "checkmark.circle",
                         text: "Certificates and sources now stay in sync, also away from home and while this Mac is off.") {
                    Button("Done") { dismiss() }.prominent().pill().keyboardShortcut(.defaultAction)
                }
            } else if sync.connection != .ready {
                Connect(sync: sync)
            } else if sync.phones.isEmpty || store.isAddingPhone {
                code
            } else {
                Overview(sync: sync) { store.pair(another: true) }
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(28)
        .frame(width: 400)
        .animation(.smooth, value: sync.connection)
        .onChange(of: sync.connection) { if sync.connection == .ready, sync.phones.isEmpty || store.isAddingPhone { store.newPairingLink() } }
        .modifier(ErrorAlert(isActive: store.isPairing))
        .onDisappear { sync.cancelConnecting() }
    }

    /// The iPhone only knows its model. The list of devices may have its real name.
    private func name(of guest: PairingGuest) -> String {
        SyncCenter.Phone(id: "", name: guest.name, model: guest.model, paired: .now).device(in: store.devices)?.name ?? guest.name
    }

    @ViewBuilder private var code: some View {
        VStack(spacing: 6) {
            Text("Pair Your iPhone").font(.title2.weight(.semibold))
            Text("Scan this with Sign on your iPhone (Settings › Sync), or with the camera. Then the page also installs Sign if it is missing.")
                .foregroundStyle(.secondary)
        }
        LinkCode(link: store.pairing, label: "QR code to pair your iPhone") { store.newPairingLink() }
            .frame(width: 236)
        if let note = store.pairing?.note {
            Label(note, systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary)
        }
        Button("Cancel", role: .cancel) { dismiss() }
            .buttonStyle(.glass).pill()
            .keyboardShortcut(.cancelAction)
    }
}

/// A symbol, a title, a text, and what to do.
private struct Question<Actions: View>: View {
    @Environment(\.accent) private var accent
    let title: String
    let symbol: String
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        Image(systemName: symbol).font(.system(size: 44, weight: .light)).foregroundStyle(accent).accessibilityHidden(true)
        VStack(spacing: 6) {
            Text(title).font(.title2.weight(.semibold))
            Text(text).foregroundStyle(.secondary)
        }
        actions
    }
}

private struct Connect: View {
    @Environment(\.dismiss) private var dismiss
    let sync: SyncCenter

    var body: some View {
        switch sync.connection {
        case .none, .ready:
            Question(title: "Sync with Your iPhone", symbol: "arrow.triangle.2.circlepath.icloud",
                     text: "Certificates and sources sync through your own Cloudflare account. The free plan is enough.") {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Everything is encrypted on your devices. Cloudflare cannot read it.", systemImage: "lock")
                    Label("Sign adds one small Worker to your account and then gives up its access.", systemImage: "key.slash")
                }
                .multilineTextAlignment(.leading)
                .font(.callout)
                HStack {
                    Button("Not Now", role: .cancel) { dismiss() }.buttonStyle(.glass).keyboardShortcut(.cancelAction)
                    Button("Sign In with Cloudflare") { sync.connect() }.prominent().keyboardShortcut(.defaultAction)
                }
                .pill()
            }
        case .signingIn:
            Question(title: "Continue in Your Browser", symbol: "safari", text: "Sign in to Cloudflare and allow access. This window goes on by itself.") {
                ProgressView().controlSize(.small)
                cancel
            }
        case .choosing(let accounts):
            Question(title: "Choose an Account", symbol: "person.2", text: "Where should the encrypted data be stored?") {
                VStack(spacing: 8) {
                    ForEach(accounts) { account in
                        Button { sync.choose(account) } label: { Text(account.name).lineLimit(1).frame(maxWidth: .infinity) }
                    }
                }
                .buttonStyle(.glass).pill()
                cancel
            }
        case .settingUp:
            Question(title: "Setting Up Your Storage", symbol: "externaldrive.badge.icloud", text: "The first time this can take a few minutes.") {
                ProgressView().controlSize(.small)
                cancel
            }
        }
    }

    private var cancel: some View {
        Button("Cancel", role: .cancel) { sync.cancelConnecting() }.buttonStyle(.glass).pill().keyboardShortcut(.cancelAction)
    }
}

private struct Overview: View {
    @Environment(\.dismiss) private var dismiss
    let sync: SyncCenter
    let add: () -> Void
    @State private var unpairing: SyncCenter.Phone?
    @State private var isTurningOff = false

    var body: some View {
        VStack(spacing: 6) {
            Text("Sync").font(.title2.weight(.semibold))
            SyncStatus(sync: sync).foregroundStyle(.secondary)
        }
        if let count = sync.question {
            VStack(spacing: 10) {
                Text("An iPhone deleted \(count) items that are still on this Mac. Delete them here too? Certificates go to the Trash.")
                HStack {
                    Button("Keep and Restore") { sync.sync(.keep) }
                    Button("Delete Here Too", role: .destructive) { sync.sync(.follow) }
                }
                .buttonStyle(.glass)
            }
            .padding(14).frame(maxWidth: .infinity).surface()
        }
        VStack(spacing: 0) {
            ForEach(sync.phones) { phone in
                HStack(spacing: 12) {
                    Image(systemName: "iphone").font(.title2).foregroundStyle(.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(phone.name).lineLimit(1)
                        Group {
                            if let seen = phone.seen { Text("Active \(seen, format: .relative(presentation: .named))") } else { Text("Not active yet") }
                        }
                        .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Unpair") { unpairing = phone }.buttonStyle(.glass)
                }
                .padding(12)
                if phone != sync.phones.last { Divider().padding(.leading, 44) }
            }
        }
        .multilineTextAlignment(.leading)
        .surface()
        Toggle("Open Sign in the menu bar when I log in", isOn: Bindable(sync).opensAtLogin)
        if let account = sync.account {
            Text("Encrypted in the Cloudflare account “\(account.name)”").font(.callout).foregroundStyle(.secondary)
        }
        HStack {
            Button("Turn Off…", role: .destructive) { isTurningOff = true }.buttonStyle(.glass)
            Button("Add iPhone…", action: add).buttonStyle(.glass)
            Button("Done") { dismiss() }.prominent().keyboardShortcut(.defaultAction)
        }
        .pill()
        .confirmationDialog("Unpair “\(unpairing?.name ?? "")”?", isPresented: .init(presence: $unpairing), presenting: unpairing) { phone in
            Button("Unpair", role: .destructive) { sync.unpair(phone) }
        } message: { _ in Text("It keeps the certificates and sources it has, but gets no changes anymore.") }
        .confirmationDialog("Turn off sync?", isPresented: $isTurningOff) {
            Button("Turn Off", role: .destructive) { sync.turnOff(completely: false) }
            if sync.account != nil { Button("Turn Off and Delete the Worker…", role: .destructive) { sync.turnOff(completely: true) } }
        } message: {
            Text("All devices are unpaired and the encrypted data is deleted from Cloudflare. Certificates and sources stay on your devices. Deleting the empty Worker “\(sync.worker)” needs another sign-in.")
        }
    }
}

struct SyncStatus: View {
    let sync: SyncCenter

    var body: some View {
        if sync.question != nil {
            Text("Sync needs an answer")
        } else if let problem = sync.problem {
            Text(problem)
        } else if let date = sync.lastSync {
            Text("Synced \(date, format: .relative(presentation: .named))")
        } else { Text("Not synced yet") }
    }
}
