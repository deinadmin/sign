import SwiftUI

struct SignView: View {
    /// Passed in, not read from the store: a screen that is animating out keeps its
    /// last phase instead of switching to the start screen on the way.
    let phase: Phase

    var body: some View {
        ZStack {
            switch phase {
            case .empty: Welcome().transition(.blurReplace)
            case .opening: ProgressView().transition(.opacity)
            case .editing: Editor().transition(.blurReplace)
            case .signing(let step): Signing(step: step).transition(.blurReplace)
            case .installing(let app): InstallView(app: app).transition(.blurReplace)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Start

private struct Welcome: View {
    @Environment(Store.self) private var store
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Button { store.chooseIPA() } label: {
                Image(systemName: "arrow.down.app")
                    .font(.system(size: 68, weight: .ultraLight))
                    .foregroundStyle(.tint)
                    .symbolEffect(.bounce.down, value: hovering)
                    .frame(width: 148, height: 148)
                    .contentShape(.rect(cornerRadius: 34))
                    .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 34))
            }
            .buttonStyle(.plain)
            .scaleEffect(hovering ? 1.03 : 1)
            .animation(.bouncy, value: hovering)
            .onHover { hovering = $0 }
            .accessibilityLabel("Choose an IPA file")
            Text("Drop an app to sign")
                .font(.title.weight(.semibold))
                .padding(.top, 28)
            Text("Drag an IPA file here, or click to choose one.")
                .foregroundStyle(.secondary)
                .padding(.top, 4)
            Spacer()
            if !store.recents.isEmpty {
                VStack(spacing: 14) {
                    Text("Recent").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(store.recents) { app in RecentApp(app: app) }
                    }
                }
                .padding(.bottom, 36)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

private struct RecentApp: View {
    @Environment(Store.self) private var store
    let app: AppInfo
    @State private var hovering = false

    var body: some View {
        Button { store.openIPA(URL(filePath: app.path)) } label: {
            VStack(spacing: 8) {
                AppIcon(image: app.image, size: 56)
                Text(app.name).font(.callout).lineLimit(1)
            }
            .frame(width: 92)
            .padding(.vertical, 10)
            .background(.primary.opacity(hovering ? 0.06 : 0), in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.snappy(duration: 0.15), value: hovering)
        .onHover { hovering = $0 }
        .help("\(app.name) \(app.version) · \(app.path)")
        .contextMenu { Button("Show in Finder") { store.reveal(app.path) } }
    }
}

// MARK: - Options

private struct Editor: View {
    @Environment(\.accent) private var accent
    @Environment(Store.self) private var store
    @AppStorage("showMore") private var showMore = false
    @State private var showsOptions = false
    @State private var showsContents = false

    var body: some View {
        if let draft = store.draft {
            let binding = Binding(get: { store.draft ?? draft }, set: { store.draft = $0 })
            form(binding)
                .sheet(isPresented: $showsOptions) { OptionsSheet(draft: binding) }
                .sheet(isPresented: $showsContents) {
                    if let contents = store.contents { ContentsSheet(draft: binding, contents: contents) }
                }
                .onChange(of: store.identity?.id) { store.suggestBundleID() }
                .onChange(of: draft.options.signature) { store.suggestBundleID() }
        }
    }

    private func form(_ draft: Binding<Draft>) -> some View {
        Form {
            Section {
                TextField("Name", text: draft.name)
                TextField("Bundle ID", text: draft.bundleID)
                if draft.wrappedValue.options.needsCertificate, let id = store.identity?.bundleID, id != draft.wrappedValue.bundleID {
                    Button("Use the Certificate's App ID") { draft.wrappedValue.bundleID = id }
                        .buttonStyle(.borderless)
                        .help("With \(id), the app can use features like push notifications.")
                }
                TextField("Version", text: draft.version)
                if showMore {
                    TextField("Build", text: draft.build)
                    TextField("Minimum iOS", text: draft.minOS)
                }
            } header: { Hero(draft: draft) } footer: {
                HStack {
                    if let problem = draft.wrappedValue.problem {
                        Label(problem, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
                    }
                    Spacer()
                    Button(showMore ? "Show Less" : "Show More") { withAnimation(.smooth) { showMore.toggle() } }
                        .buttonStyle(.borderless)
                }
            }
            Section("Tweaks") {
                ForEach(store.tweaks) { tweak in
                    Toggle(isOn: Binding(
                        get: { draft.wrappedValue.tweaks.contains(tweak.path) },
                        set: { on in
                            if on { draft.wrappedValue.tweaks.insert(tweak.path) }
                            else { draft.wrappedValue.tweaks.remove(tweak.path) }
                        })) { Label(tweak.name, systemImage: tweak.symbol) }
                }
                Button("Add Tweak…", systemImage: "plus") { store.chooseTweak() }
                    .buttonStyle(.borderless)
            }
            Section("Options") {
                Toggle("Install on any device model", isOn: draft.options.anyDevice)
                if draft.wrappedValue.app.extensions > 0 {
                    Toggle("Remove app extensions (\(draft.wrappedValue.app.extensions))", isOn: draft.noExtensions)
                }
                if draft.wrappedValue.app.hasWatch { Toggle("Remove watch app", isOn: draft.options.noWatch) }
                Toggle("Show documents in the Files app", isOn: draft.options.fileSharing)
                Toggle("Allow 120 Hz", isOn: draft.options.promotion)
                LabeledContent("More options") { Button("All Options…") { showsOptions = true } }
                LabeledContent("Dylibs, frameworks and extensions") {
                    HStack {
                        if draft.wrappedValue.removals > 0 { Text("\(draft.wrappedValue.removals) removed") }
                        Button("Contents…") { showsContents = true }.disabled(store.contents == nil)
                    }
                }
            }
        }
        .column(640)
        .toggleStyle(Switch(color: accent))
        .safeAreaBar(edge: .bottom, spacing: 0) { SignBar() }
        .toolbar {
            ToolbarSpacer(.flexible)
            ToolbarItem(placement: .primaryAction) {
                Button("Reset", systemImage: "arrow.counterclockwise") { store.resetDraft() }
                    .help("Undo all changes")
            }
            ToolbarItem(placement: .primaryAction) {
                Button("Close", systemImage: "xmark") { store.done() }
                    .help("Close this app")
            }
        }
    }
}

private struct Hero: View {
    @Environment(Store.self) private var store
    @Binding var draft: Draft
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Group {
                if let icons = store.contents?.icons, !icons.isEmpty {
                    Menu {
                        Button("Choose Image…", systemImage: "photo") { store.chooseIcon() }
                        if draft.icon != nil { Button("Use Original Icon", systemImage: "arrow.uturn.backward") { draft.icon = nil } }
                        Section("Icons in the App") {
                            ForEach(icons) { icon in
                                Button { draft.icon = .inApp(icon) } label: {
                                    Label { Text(verbatim: icon.name) } icon: { if let image = icon.menuImage { Image(nsImage: image) } }
                                }
                            }
                        }
                    } label: { icon }
                        .menuStyle(.button)
                        .menuIndicator(.hidden)
                } else {
                    Button { store.chooseIcon() } label: { icon }
                }
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .animation(.snappy(duration: 0.15), value: hovering)
            .help("Change the icon")
            .accessibilityLabel("Change the icon")
            .contextMenu { if draft.icon != nil { Button("Use Original Icon") { draft.icon = nil } } }
            .padding(.bottom, 10)
            Text(draft.name.isEmpty ? " " : draft.name)
                .font(.title.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .contentTransition(.opacity)
            Text("\(draft.app.sizeText) · iOS \(draft.app.minOS) or later")
                .font(.callout).foregroundStyle(.secondary)
            if draft.app.encrypted {
                Label("Still encrypted by the App Store. It can be signed, but will not start.",
                      systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(.orange).padding(.top, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 8)
        .padding(.bottom, 18)
    }

    private var icon: some View {
        AppIcon(image: draft.image, size: 96)
            .overlay {
                if hovering {
                    RoundedRectangle(cornerRadius: 96 * 0.2237, style: .continuous).fill(.black.opacity(0.4))
                    Image(systemName: "photo").font(.title2).foregroundStyle(.white)
                }
            }
    }
}

private extension Contents.Icon {
    /// Menus show images in their own size.
    var menuImage: NSImage? {
        let image = image
        image?.size = NSSize(width: 24, height: 24)
        return image
    }
}

/// The one important decision, always in reach: which certificate, then sign.
private struct SignBar: View {
    @Environment(\.accent) private var accent
    @Environment(Store.self) private var store
    @State private var confirming = false

    private var signature: SigningOptions.Signature { store.draft?.options.signature ?? .certificate }

    var body: some View {
        HStack(spacing: 14) {
            if signature != .certificate {
                Label("Without a certificate", systemImage: "seal").foregroundStyle(.secondary)
            } else if let identity = store.identity {
                Menu {
                    Picker("Certificate", selection: Binding(get: { identity.id }, set: { store.identityID = $0 })) {
                        ForEach(store.identities.filter { $0.problem == nil }) { item in
                            Text("\(item.owner) – \(store.deviceNames(item))").tag(item.id)
                        }
                    }
                    .pickerStyle(.inline)
                    Divider()
                    Button("Manage Certificates…") { store.pane = .certificates }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "checkmark.seal.fill").font(.title2)
                            .foregroundStyle(store.trust[identity.id] == .revoked ? .red : accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(identity.owner).fontWeight(.medium)
                            Text("For \(store.deviceNames(identity))").font(.callout).foregroundStyle(.secondary)
                        }
                        .lineLimit(1)
                        Image(systemName: "chevron.up.chevron.down").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel("Certificate: \(identity.owner)")
            } else if !store.certificatesLoaded {
                ProgressView().controlSize(.small)
                Text("Loading certificates").foregroundStyle(.secondary)
            } else {
                Button("Add Certificate…", systemImage: "checkmark.seal") { store.chooseCertificate() }
                    .buttonStyle(.plain)
            }
            Spacer(minLength: 12)
            Button {
                if signature == .certificate, let identity = store.identity, store.trust[identity.id] == .revoked { confirming = true } else { store.sign() }
            } label: { Text(signature == .none ? "Save" : "Sign").fontWeight(.semibold).frame(minWidth: 72) }
                .prominent()
                .controlSize(.extraLarge)
                .keyboardShortcut(.return)
                .disabled(signature == .certificate && store.identity == nil || store.draft?.problem != nil)
                .confirmationDialog("Apple has revoked this certificate", isPresented: $confirming) {
                    Button("Sign Anyway") { store.sign() }
                } message: { Text("Apps signed with it will not install or open.") }
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .padding(.vertical, 12)
        .glassEffect(.regular.tint(Color(nsColor: .windowBackgroundColor).opacity(0.8)), in: .capsule)
        .frame(maxWidth: 600)
        .padding(.horizontal, 20)
        .padding(.bottom, 20)
        .padding(.top, 8)
    }
}

// MARK: - Progress

private struct Signing: View {
    @Environment(\.accent) private var accent
    @Environment(Store.self) private var store
    let step: String

    var body: some View {
        VStack(spacing: 28) {
            AppIcon(image: store.draft?.image, size: 112)
                .overlay { Ring(color: accent).padding(-10) }
            VStack(spacing: 4) {
                Text("\(store.draft?.options.signature == SigningOptions.Signature.none ? "Saving" : "Signing") \(store.draft?.name ?? "")").font(.title2.weight(.semibold))
                Text(step).foregroundStyle(.secondary).contentTransition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Turns with the clock. As an endless SwiftUI animation the gradient went blank for single frames.
private struct Ring: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let color: Color
    @State private var start = Date.now

    var body: some View {
        TimelineView(.animation) { timeline in
            let turns = timeline.date.timeIntervalSince(start) / (reduceMotion ? 6 : 1.4)
            RoundedRectangle(cornerRadius: 34, style: .continuous)
                .strokeBorder(AngularGradient(stops: [.init(color: color.opacity(0), location: 0),
                                                      .init(color: color, location: 0.94),
                                                      .init(color: color.opacity(0), location: 1)],
                                              center: .center,
                                              angle: .degrees(turns.truncatingRemainder(dividingBy: 1) * 360)),
                              lineWidth: 3)
        }
        .transaction { $0.animation = nil }  // step changes must not animate the angle
        .accessibilityHidden(true)
    }
}
