import SwiftUI

/// The two kinds of apps in the library.
enum Shelf: String, CaseIterable {
    case imported, signed

    var title: String {
        switch self {
        case .imported: "Imported"
        case .signed: "Signed"
        }
    }
}

/// The start page: apps that wait to be signed, and apps that are ready to install. The same as in the iPhone app.
struct LibraryView: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var search = ""
    @State private var isSelecting = false
    @State private var selected: Set<AppInfo.ID> = []
    @State private var deleting: [AppInfo]?
    @State private var signing: [AppInfo]?
    @State private var info: AppInfo?

    /// As long as the glass of the picker takes to get to the other side.
    private static let slide = Animation.snappy(duration: 0.3)

    /// Before the first app there is nothing to switch, only the ways to add one.
    private var isEmpty: Bool { store.importedApps.isEmpty && store.signedApps.isEmpty && store.catalog.transfers.isEmpty }
    private var shelf: Shelf { isEmpty ? .imported : store.shelf }
    private var apps: [AppInfo] { apps(on: shelf) }

    private func apps(on shelf: Shelf) -> [AppInfo] { shelf == .imported ? store.importedApps : store.signedApps }
    private func found(in apps: [AppInfo]) -> [AppInfo] {
        let text = search.trimmed
        return text.isEmpty ? apps : apps.filter { $0.name.localizedStandardContains(text) || $0.bundleID.localizedStandardContains(text) }
    }
    private var chosen: [AppInfo] { apps.filter { selected.contains($0.id) } }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .modifier(Search(text: $search, isOn: !isEmpty))
            .toolbar { toolbar }
            .onChange(of: store.shelf) { stopSelecting() }
            .onChange(of: apps.map(\.id)) {
                selected.formIntersection(apps.map(\.id))
                if apps.isEmpty { stopSelecting() }
            }
            .sheet(item: $info) { AppInfoSheet(app: $0, isSigned: store.signedApps.contains($0)) }
            .confirmationDialog(deleteTitle, isPresented: .init(presence: $deleting), presenting: deleting) { apps in
                Button("Move to Trash", role: .destructive) {
                    store.deleteApps(apps)
                    stopSelecting()
                }
            } message: { _ in
                Text(shelf == .imported ? "Apps you already signed stay in the library." : "Apps you already installed stay on your devices.")
            }
            .confirmationDialog("Sign \(signing?.count ?? 0) \(signing?.count == 1 ? "app" : "apps")?", isPresented: .init(presence: $signing), presenting: signing) { apps in
                Button("Sign") {
                    stopSelecting()
                    store.sign(apps)
                }
            } message: { _ in Text(signingNote) }
    }

    @ViewBuilder private var content: some View {
        if !store.appsLoaded, !store.serviceStopped {
            ProgressView()
        } else {
            // The lists lie next to each other, so the space at their sides is twice as wide between them.
            ZStack {
                switch shelf {
                case .imported: page(.imported).transition(.move(edge: .leading))
                case .signed: page(.signed).transition(.move(edge: .trailing))
                }
            }
            .animation(reduceMotion ? nil : Self.slide, value: shelf)
            .clipShape(ColumnShape())
        }
    }

    private func page(_ shelf: Shelf) -> some View {
        list(shelf).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func list(_ shelf: Shelf) -> some View {
        let apps = apps(on: shelf), found = found(in: apps)
        let transfers = shelf == .imported ? store.catalog.transfers : []
        if shelf == .imported, apps.isEmpty, transfers.isEmpty {
            Welcome()
        } else if shelf == .signed, apps.isEmpty {
            EmptyState(title: "No Signed Apps", symbol: "checkmark.seal", text: "Apps you sign are kept here, ready to install again.",
                       button: ("Sign an App", { store.shelf = .imported }))
        } else if found.isEmpty, !search.trimmed.isEmpty {
            ContentUnavailableView.search(text: search)
        } else {
            ScrollView {
                LazyVStack(spacing: 14) {
                    if shelf == .imported, store.certificatesLoaded, !store.canSignWithDefaults { certificatePrompt }
                    if search.trimmed.isEmpty { ForEach(transfers) { TransferRow(catalog: store.catalog, transfer: $0) } }
                    ForEach(found) { row($0, on: shelf) }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .padding(.top, 8)
                .frame(maxWidth: 728)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var certificatePrompt: some View {
        HStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 22)).foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(Color.gray.gradient, in: .rect(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text("No Certificate").fontWeight(.medium)
                Text("You need one to sign apps.").font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Add…") { store.chooseCertificate() }.buttonStyle(.glass).pill()
        }
        .card(isButton: false)
    }

    // MARK: Apps

    private func row(_ app: AppInfo, on shelf: Shelf) -> some View {
        Button { tapped(app, on: shelf) } label: {
            HStack(spacing: 14) {
                if isSelecting {
                    Image(systemName: selected.contains(app.id) ? "checkmark.circle.fill" : "circle")
                        .font(.title2)
                        .foregroundStyle(selected.contains(app.id) ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                        .accessibilityHidden(true)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                AppIcon(image: app.image, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.name).fontWeight(.medium).lineLimit(1)
                    detail(app).font(.callout).lineLimit(1)
                }
                Spacer(minLength: 4)
                if !isSelecting { button(app, on: shelf) }
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected.contains(app.id) ? .isSelected : [])
        .contextMenu { if !isSelecting { actions(app, on: shelf) } }
    }

    private func tapped(_ app: AppInfo, on shelf: Shelf) {
        if isSelecting {
            selected.formSymmetricDifference([app.id])
        } else if shelf == .imported { open(app) } else { info = app }
    }

    private func open(_ app: AppInfo) { store.openIPA(URL(filePath: app.path)) }

    @ViewBuilder private func button(_ app: AppInfo, on shelf: Shelf) -> some View {
        if shelf == .imported {
            Button("Sign") { open(app) }
                .prominent().pill()
                .accessibilityLabel("Sign \(app.name)")
        } else if app.installable == false {
            Text("No certificate").font(.callout).foregroundStyle(.tertiary)
                .help("Saved without a certificate, so iOS does not install it.")
        } else {
            Button("Install") { store.install(app) }
                .prominent().pill()
                .accessibilityLabel("Install \(app.name)")
        }
    }

    @ViewBuilder private func actions(_ app: AppInfo, on shelf: Shelf) -> some View {
        if shelf == .signed { Button("Sign Again…", systemImage: "signature") { open(app) } }
        Button("Get Info", systemImage: "info.circle") { info = app }
        Button("Show in Finder", systemImage: "folder") { store.reveal(app.path) }
        Divider()
        Button("Move to Trash…", systemImage: "trash", role: .destructive) { deleting = [app] }
    }

    /// Problems with the certificate are more important than the date.
    private func detail(_ app: AppInfo) -> some View {
        if let problem = store.certificateProblem(of: app) {
            Text(problem.text).foregroundStyle(problem.isBad ? .red : .orange)
        } else {
            Text(["Version \(app.version)", app.sizeText, app.dateText].filter { !$0.isEmpty }.joined(separator: " · ")).foregroundStyle(.secondary)
        }
    }

    // MARK: Toolbar

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if !isEmpty {
            ToolbarItem(placement: .principal) {
                Picker("Library", selection: Bindable(store).shelf) {
                    ForEach(Shelf.allCases, id: \.self) { shelf in
                        let count = shelf == .imported ? store.importedApps.count : store.signedApps.count
                        Text(count > 0 ? "\(shelf.title) (\(count))" : shelf.title).tag(shelf)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(isSelecting)
            }
        }
        if isEmpty { ToolbarSpacer(.flexible) }  // otherwise it would push the picker out of the middle
        if isSelecting {
            ToolbarItemGroup(placement: .primaryAction) {
                Button("Move to Trash", systemImage: "trash") { deleting = chosen }
                    .help("Move the selected apps to the Trash")
                    .disabled(selected.isEmpty)
                if shelf == .imported {
                    Button("Sign", systemImage: "signature") { signing = chosen }
                        .help("Sign the selected apps")
                        .disabled(selected.isEmpty || !store.canSignWithDefaults)
                }
            }
            ToolbarSpacer(.fixed, placement: .primaryAction)
            ToolbarItem(placement: .primaryAction) {
                Button("Done", action: stopSelecting).keyboardShortcut(.cancelAction)
            }
        } else {
            ToolbarItemGroup(placement: .primaryAction) {
                if !apps.isEmpty {
                    Button("Select", systemImage: "checkmark.circle") { withAnimation(.smooth) { isSelecting = true } }
                        .help("Select several apps")
                }
                Menu {
                    Button("Choose Files…", systemImage: "folder") { store.chooseIPA() }
                    Button("Download from Link…", systemImage: "link") { store.isEnteringLink = true }
                    Button("Browse the Store", systemImage: "bag") { store.pane = .store }
                } label: { Label("Add App", systemImage: "plus") }
                    .menuIndicator(.hidden)
                    .help("Add an app")
            }
        }
    }

    private func stopSelecting() {
        withAnimation(.smooth) { (isSelecting, selected) = (false, []) }
    }

    private var deleteTitle: String {
        guard let deleting else { return "" }
        return deleting.count == 1 ? "Move “\(deleting[0].name)” to the Trash?" : "Move \(deleting.count) apps to the Trash?"
    }

    private var signingNote: String {
        guard store.defaults.options.needsCertificate, let identity = store.identity else { return "With the options from the settings." }
        let note = "With the certificate of \(identity.owner) and the options from the settings."
        return store.trust[identity.id] == .revoked ? note + " Apple has revoked this certificate. The apps will not install or open." : note
    }
}

private struct Search: ViewModifier {
    @Binding var text: String
    let isOn: Bool

    func body(content: Content) -> some View {
        // Next to the page instead of around it, so that the page keeps its place.
        content.background { if isOn { Color.clear.searchable(text: $text, prompt: "Search the Library") } }
            .onChange(of: isOn) { if !isOn { text = "" } }
    }
}

/// An app that is still on its way, from the store or from a link.
private struct TransferRow: View {
    let catalog: Catalog
    let transfer: Transfer

    private var progress: Double? {
        if case .running(let progress) = catalog.downloads[transfer.url] { progress } else { nil }
    }

    var body: some View {
        HStack(spacing: 14) {
            AppIcon(image: nil, size: 52)
            VStack(alignment: .leading, spacing: 6) {
                Text(transfer.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                ProgressView(value: progress).progressViewStyle(.linear).accessibilityLabel("Downloading \(transfer.name)")
            }
            Button("Stop", systemImage: "xmark.circle.fill") { catalog.cancel(transfer.url) }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
                .help("Stop the download")
                .accessibilityLabel("Stop downloading \(transfer.name)")
        }
        .card(isButton: false)
    }
}

// MARK: - Without apps

private struct Welcome: View {
    @Environment(Store.self) private var store
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 0) {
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
            HStack(spacing: 10) {
                Button("Browse the Store", systemImage: "bag") { store.pane = .store }
                Button("Download from Link…", systemImage: "link") { store.isEnteringLink = true }
            }
            .buttonStyle(.glass)
            .pill()
            .padding(.top, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Asks for the address of an IPA file.
struct LinkPrompt: ViewModifier {
    @Environment(Store.self) private var store
    @State private var link = ""

    func body(content: Content) -> some View {
        content.alert("Download an App", isPresented: Bindable(store).isEnteringLink) {
            TextField("https://example.com/app.ipa", text: $link)
            Button("Download") {
                store.download(link)
                link = ""
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { link = "" }
        } message: { Text("Enter the link to an IPA file.") }
    }
}

// MARK: - Info

private struct AppInfoSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    let app: AppInfo
    let isSigned: Bool
    @State private var contents: Contents?

    var body: some View {
        FormSheet(title: "Info") {
            Section {
                row("Version", app.version == app.build ? app.version : "\(app.version) (\(app.build))")
                row("Bundle ID", app.bundleID)
                if !app.minOS.isEmpty { row("Minimum iOS", app.minOS) }
                row("Size", app.sizeText)
                if let date = app.date {
                    row(isSigned ? "Signed" : "Imported", Date(timeIntervalSince1970: date).formatted(date: .long, time: .shortened))
                }
            } header: { header }
            if isSigned, let expires = app.expires {
                Section("Certificate") {
                    if let identity = store.identity(of: app) {
                        LabeledContent(identity.owner) { TrustLabel(identity: identity, trust: store.trust[identity.id]) }
                    }
                    row("Expires", Date(timeIntervalSince1970: expires).formatted(date: .long, time: .omitted))
                }
            }
            if let contents {
                list("Dylibs Loaded at Launch", contents.dylibs)
                list("Frameworks", contents.frameworks)
                list("Extensions", contents.plugins)
            }
        }
        .task { contents = await store.contents(of: app) }
    }

    private var header: some View {
        VStack(spacing: 4) {
            AppIcon(image: app.image, size: 80).padding(.bottom, 8)
            Text(app.name).font(.title2.weight(.semibold)).foregroundStyle(.primary)
            if app.encrypted {
                Label("Still encrypted by the App Store", systemImage: "lock.fill").font(.callout).foregroundStyle(.orange)
            }
            if !isSigned || app.installable != false {
                Button {
                    dismiss()
                    if isSigned { store.install(app) } else { store.openIPA(URL(filePath: app.path)) }
                } label: { Text(isSigned ? "Install" : "Sign").frame(minWidth: 90) }
                    .prominent().pill()
                    .padding(.top, 10)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 14)
    }

    private func row(_ title: String, _ value: String) -> some View {
        LabeledContent(title) { Text(value).textSelection(.enabled) }
    }

    @ViewBuilder private func list(_ title: String, _ items: [String]) -> some View {
        if !items.isEmpty {
            Section(title) {
                ForEach(items, id: \.self) { Text(verbatim: $0).lineLimit(1).truncationMode(.middle).textSelection(.enabled).help($0) }
            }
        }
    }
}
