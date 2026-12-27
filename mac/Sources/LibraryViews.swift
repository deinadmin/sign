import SwiftUI

// MARK: - Signed apps

struct SignedAppsView: View {
    @Environment(Store.self) private var store
    @State private var deleting: AppInfo?

    var body: some View {
        Group {
            if store.signedApps.isEmpty {
                EmptyState(title: "No Signed Apps", symbol: "square.stack", text: "Apps you sign are kept here, ready to install again.",
                           button: ("Sign an App", { store.pane = .sign }))
            } else {
                Form {
                    Section("Signed Apps") {
                        ForEach(store.signedApps) { app in row(app) }
                    }
                }
                .column(680)
            }
        }
        .confirmationDialog("Move “\(deleting?.name ?? "")” to the Trash?", isPresented: .init(presence: $deleting), presenting: deleting) { app in
            Button("Move to Trash", role: .destructive) { store.deleteApp(app) }
        } message: { _ in Text("The app stays on your devices.") }
    }

    private func row(_ app: AppInfo) -> some View {
        HStack(spacing: 14) {
            AppIcon(image: app.image, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).fontWeight(.medium)
                Text(detail(app)).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if app.installable == false {
                Text("No certificate").font(.callout).foregroundStyle(.tertiary)
                    .help("Saved without a certificate, so iOS does not install it.")
            } else {
                Button("Install") { store.install(app) }
                    .prominent()
                    .pill()
                    .accessibilityLabel("Install \(app.name)")
            }
            MoreMenu {
                Button("Show in Finder", systemImage: "folder") { store.reveal(app.path) }
                Button("Move to Trash…", systemImage: "trash", role: .destructive) { deleting = app }
            }
        }
        .padding(.vertical, 4)
    }

    private func detail(_ app: AppInfo) -> String {
        let date = app.date.map { Date(timeIntervalSince1970: $0).formatted(.relative(presentation: .named)) }
        return ["Version \(app.version)", app.sizeText, date ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

// MARK: - Certificates

struct CertificatesView: View {
    @Environment(Store.self) private var store
    @State private var deleting: Target?

    private struct Target: Identifiable { let id, name: String }

    var body: some View {
        Group {
            if store.identities.isEmpty, store.incomplete.isEmpty {
                if store.certificatesLoaded {
                    EmptyState(title: "No Certificates", symbol: "checkmark.seal",
                               text: "Drop a .p12 file together with its .mobileprovision, a folder or a ZIP.",
                               button: ("Add Certificate…", { store.chooseCertificate() }))
                } else { ProgressView() }
            } else {
                Form {
                    ForEach(store.identities) { identity in section(identity) }
                    ForEach(store.incomplete) { key in
                        IncompleteSection(key: key) { deleting = .init(id: key.id, name: key.name) }
                    }
                }
                .column(680)
            }
        }
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                Button("Add Certificate", systemImage: "plus") { store.chooseCertificate() }.help("Add a certificate")
            }
        }
        .confirmationDialog("Move “\(deleting?.name ?? "")” to the Trash?", isPresented: .init(presence: $deleting), presenting: deleting) { item in
            Button("Move to Trash", role: .destructive) { store.deleteCertificate(item.id) }
        } message: { _ in Text("Apps you already installed keep working.") }
    }

    private func section(_ identity: Identity) -> some View {
        Section {
            HStack(spacing: 14) {
                Seal(good: identity.problem == nil && store.trust[identity.id] != .revoked)
                VStack(alignment: .leading, spacing: 2) {
                    Text(identity.owner).font(.title3.weight(.semibold))
                    Text(identity.kind).foregroundStyle(.secondary)
                }
                Spacer()
                TrustLabel(identity: identity, trust: store.trust[identity.id])
                MoreMenu {
                    Button("Check Status Again", systemImage: "arrow.clockwise") { store.checkTrust(identity) }
                    Button("Show in Finder", systemImage: "folder") { store.reveal(identity.path) }
                    Button("Move to Trash…", systemImage: "trash", role: .destructive) {
                        deleting = .init(id: identity.id, name: identity.owner)
                    }
                }
            }
            .padding(.vertical, 4)
            LabeledContent("Devices", value: store.deviceNames(identity))
            LabeledContent("Expires") {
                Text("\(identity.expiryDate.formatted(date: .long, time: .omitted)) · \(max(0, identity.days)) days left")
            }
            LabeledContent("App ID") { Text(identity.appID).textSelection(.enabled).lineLimit(1).truncationMode(.middle) }
            LabeledContent("Profile", value: identity.profileName)
        }
    }
}

private struct Seal: View {
    let good: Bool

    var body: some View {
        Image(systemName: good ? "checkmark.seal.fill" : "xmark.seal.fill")
            .font(.system(size: 22))
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background((good ? Color.brand : .red).gradient, in: .rect(cornerRadius: 11))
            .accessibilityHidden(true)
    }
}

private struct IncompleteSection: View {
    @Environment(Store.self) private var store
    let key: IncompleteKey
    let delete: () -> Void
    @State private var password = ""
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        Section {
            HStack(spacing: 14) {
                Image(systemName: key.locked ? "lock.fill" : "questionmark").font(.title3).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(Color.gray.gradient, in: .rect(cornerRadius: 11))
                VStack(alignment: .leading, spacing: 2) {
                    Text(key.name).font(.title3.weight(.semibold)).lineLimit(1)
                    Text(key.locked ? "Enter the password to use it" : "The matching .mobileprovision is missing")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                MoreMenu {
                    Button("Show in Finder", systemImage: "folder") { store.reveal(key.path) }
                    Button("Move to Trash…", systemImage: "trash", role: .destructive, action: delete)
                }
            }
            .padding(.vertical, 4)
            if key.locked {
                HStack {
                    SecureField("Password", text: $password).onSubmit(unlock)
                    Button("Unlock", action: unlock).buttonStyle(.glass).pill().disabled(busy)
                }
            }
        } footer: {
            if let problem {
                Text(problem).foregroundStyle(.red)
            } else if key.locked { Text("Saved in your Keychain.") }
        }
    }

    private func unlock() {
        guard !busy else { return }
        busy = true
        Task {
            problem = await store.unlock(key, password: password)
            busy = false
        }
    }
}

// MARK: - Tweaks

struct TweaksView: View {
    @Environment(Store.self) private var store
    @State private var deleting: Tweak?

    var body: some View {
        Group {
            if store.tweaks.isEmpty {
                EmptyState(title: "No Tweaks", symbol: "puzzlepiece.extension",
                           text: "Drop a .dylib, .deb, .framework or .bundle to add it to apps you sign.",
                           button: ("Add Tweak…", { store.chooseTweak() }))
            } else {
                Form {
                    Section("Tweaks") {
                        ForEach(store.tweaks) { tweak in
                            HStack(spacing: 14) {
                                Image(systemName: tweak.symbol).font(.title3).foregroundStyle(.tint).frame(width: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tweak.name).fontWeight(.medium)
                                    Text(Int64(tweak.size), format: .byteCount(style: .file))
                                        .font(.callout).foregroundStyle(.secondary)
                                }
                                Spacer()
                                MoreMenu {
                                    Button("Show in Finder", systemImage: "folder") { store.reveal(tweak.path) }
                                    Button("Move to Trash…", systemImage: "trash", role: .destructive) { deleting = tweak }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                .column(680)
            }
        }
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                Button("Add Tweak", systemImage: "plus") { store.chooseTweak() }.help("Add a tweak")
            }
        }
        .confirmationDialog("Move “\(deleting?.name ?? "")” to the Trash?", isPresented: .init(presence: $deleting), presenting: deleting) { tweak in
            Button("Move to Trash", role: .destructive) { store.deleteTweak(tweak) }
        } message: { _ in Text("Apps you already signed keep the tweak.") }
    }
}

// MARK: - Shared

struct MoreMenu<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Menu { content } label: { Image(systemName: "ellipsis").frame(width: 22, height: 22).contentShape(.rect) }
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More")
    }
}

extension Binding where Value == Bool {
    /// True while there is a value; setting it to false clears the value.
    init<T: Sendable>(presence value: Binding<T?>) {
        self.init(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
    }
}
