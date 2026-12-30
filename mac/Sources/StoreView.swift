import AltSourceKit
import SwiftUI

/// Apps from all sources, like the store in the iPhone app.
struct StoreView: View {
    let catalog: Catalog
    @AppStorage("storeSort") private var sort = Sort.source
    @State private var open: Offer?
    @State private var only: Source.ID?
    @State private var search = ""
    @State private var editing = false
    @State private var deleting: DeleteDownloadButton.Downloaded?
    @Environment(Store.self) private var store
    @State private var list = OfferList()
    /// What is on the screen, and what was asked for.
    @State private var found: (query: Query, offers: [Offer])?
    @Environment(\.scenePhase) private var scenePhase

    nonisolated struct Query: Hashable {
        var text: String
        var only: Source.ID?
        var sort: Sort
        var revision: Int
    }

    nonisolated enum Sort: String, CaseIterable {
        case source, name, date
        var title: String {
            switch self {
            case .source: "Source"
            case .name: "Name"
            case .date: "Newest First"
            }
        }
    }

    var body: some View {
        PageStack(item: $open) { content } page: { OfferPage(catalog: catalog, offer: $0, isOpen: open != nil, delete: { deleting = $0 }) { open = nil } }
            .background {
                // Next to the list instead of around it, so that the list keeps its place while the search is gone.
                if open == nil { Color.clear.searchable(text: $search, prompt: "Search the Store").toolbar { toolbar } }
            }
        .sheet(isPresented: $editing) { SourcesView(catalog: catalog) }
        .confirmationDialog("Move “\(deleting?.name ?? "")” to the Trash?", isPresented: .init(presence: $deleting), presenting: deleting) { app in
            Button("Move to Trash", role: .destructive) { store.deleteDownload(app.file) }
        } message: { _ in Text("Apps you already signed stay in the library.") }
        .task(id: query) { await find() }
        .onAppear {
            catalog.load()
            catalog.findDownloads()
        }
        .onChange(of: scenePhase) {
            guard scenePhase == .active else { return }
            catalog.load()
            catalog.findDownloads()
        }
        .onChange(of: catalog.sources) {
            if !catalog.sources.contains(where: { $0.id == only }) { only = nil }
        }
    }

    @ViewBuilder private var content: some View {
        if let offers = found?.offers, !offers.isEmpty {
            ScrollView {
                let news = search.isEmpty ? catalog.news(of: only) : []
                if !news.isEmpty { News(items: news) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290, maximum: 460), spacing: 14)], spacing: 14) {
                    ForEach(offers) { offer in
                        Button { open = offer } label: { OfferRow(catalog: catalog, offer: offer) }.buttonStyle(.plain)
                            .contextMenu { DeleteDownloadButton(catalog: catalog, app: offer.app) { deleting = $0 } }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 24)
                .padding(.top, 8)
            }
            .modifier(PullToRefresh { await catalog.refresh() })
        } else if !catalog.sources.isEmpty, !catalog.isReady || (found?.query.revision != catalog.revision && !catalog.offers.isEmpty) {
            Color.clear  // for a moment, too short for a spinner
        } else if !search.isEmpty, !catalog.offers.isEmpty {
            ContentUnavailableView.search(text: search)
        } else if catalog.sources.isEmpty {
            EmptyState(title: "No Sources", symbol: "bag", text: "Add an AltStore source to browse and download its apps.",
                       button: ("Add Source…", { editing = true }))
        } else if catalog.isWaiting {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            EmptyState(title: "Could Not Load the Apps", symbol: "wifi.exclamationmark",
                       text: "Check your internet connection and the addresses of your sources.",
                       button: ("Try Again", { reload() }))
        }
    }

    private var query: Query { Query(text: search.trimmed, only: only, sort: sort, revision: catalog.revision) }

    private func find() async {
        let query = query
        guard let offers = await list.find(query, in: catalog.offers), !Task.isCancelled else { return }
        // Only news from the sources move the rows. Another search or order is another list.
        var before = found?.query
        before?.revision = query.revision
        let isUpdate = before == query && abs(offers.count - (found?.offers.count ?? 0)) <= 100
        withAnimation(isUpdate ? .smooth : nil) { found = (query, offers) }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button("Sources") { editing = true }.help("Add or remove sources")
        }
        ToolbarSpacer(.flexible)
        ToolbarItemGroup(placement: .primaryAction) {
            Menu {
                Picker("Show", selection: $only) {
                    Text("All Sources").tag(Source.ID?.none)
                    ForEach(catalog.sources) { Text($0.title).tag(Source.ID?.some($0.id)) }
                }
                .pickerStyle(.inline)
                Picker("Sort By", selection: $sort) { ForEach(Sort.allCases, id: \.self) { Text($0.title) } }
                    .pickerStyle(.inline)
                Divider()
                Button("Refresh", systemImage: "arrow.clockwise", action: reload).keyboardShortcut("r", modifiers: [.command, .shift]).disabled(catalog.isLoading)
            } label: {
                Label("Filter", systemImage: only == nil ? "line.3.horizontal.decrease" : "line.3.horizontal.decrease.circle.fill")
            }
            .help("Filter and sort")
        }
    }

    private func reload() { Task { await catalog.refresh() } }
}

/// Pulling the list down loads it again. `refreshable` does not know the gesture on the Mac.
private struct PullToRefresh: ViewModifier {
    let action: () async -> Void
    @State private var pull: CGFloat = 0
    @State private var isPulling = false
    @State private var isRefreshing = false
    /// The list only gives way by about a fourteenth of what the fingers move.
    private static let distance: CGFloat = 24

    private var isFar: Bool { isPulling && pull >= Self.distance }

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { max(0, -$0.contentOffset.y - $0.contentInsets.top) } action: { pull = $1 }
            .onScrollPhaseChange { isPulling = $1 == .interacting }
            // Not when the fingers are lifted: the phase only ends after the list has moved back.
            .onChange(of: isFar) { if isFar { refresh() } }
            .safeAreaInset(edge: .top, spacing: 0) {
                if isRefreshing { ProgressView().controlSize(.small).frame(maxWidth: .infinity).frame(height: 40).transition(.opacity) }
            }
            .overlay(alignment: .top) {
                if !isRefreshing, isPulling, pull > 0 {
                    Image(systemName: "arrow.down")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .opacity(min(1, pull / Self.distance))
                        .frame(height: min(pull, Self.distance))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .sensoryFeedback(.alignment, trigger: isFar) { _, isFar in isFar }
    }

    private func refresh() {
        guard !isRefreshing else { return }
        withAnimation(.smooth) { isRefreshing = true }
        Task {
            await action()
            withAnimation(.smooth) { isRefreshing = false }
        }
    }
}

/// The icon of an app or source from the web.
struct RemoteIcon: View {
    let url: URL?
    var size: CGFloat = 52
    var loaded: (NSImage) -> Void = { _ in }
    @State private var image: NSImage?

    var body: some View {
        AppIcon(image: image ?? url.flatMap { Pictures.cached($0, Int(size * 2)) }, size: size)
            .task(id: url) {
                guard let url, let icon = await Pictures.load(url, Int(size * 2)) else { return }
                withAnimation(.smooth(duration: 0.2)) { image = icon }
                loaded(icon)
            }
    }
}

private struct OfferRow: View {
    let catalog: Catalog
    let offer: Offer

    var body: some View {
        HStack(spacing: 14) {
            RemoteIcon(url: offer.app.iconURL)
            VStack(alignment: .leading, spacing: 2) {
                Text(offer.app.currentName).fontWeight(.medium).lineLimit(1)
                Text(offer.detail).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 4)
            GetButton(catalog: catalog, app: offer.app)
        }
        .card()
    }
}

// MARK: - App page

private struct OfferPage: View {
    let catalog: Catalog
    let offer: Offer
    /// False while the page slides out.
    let isOpen: Bool
    let delete: (DeleteDownloadButton.Downloaded) -> Void
    let back: () -> Void
    @State private var allVersions = false
    /// The icon and the name are above the visible part, so the toolbar shows them.
    @State private var isHeroHidden = false
    @State private var width: CGFloat = 0
    /// The same app in the App Store. It fills in what the source does not say.
    @State private var store: AppStoreEntry?
    private nonisolated static let space = "page"

    private var app: ASRepository.App { offer.app }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                VStack(spacing: 4) {
                    RemoteIcon(url: app.iconURL ?? store?.iconURL, size: 104) { catalog.glow = (offer.id, $0) }.padding(.bottom, 10)
                    Text(app.currentName).font(.title.weight(.semibold))
                        .onGeometryChange(for: Bool.self) { $0.frame(in: .named(Self.space)).maxY < 0 } action: { isHeroHidden = $0 }
                    if let text = store?.subtitle(for: app.name) ?? app.subtitle ?? app.developer ?? store?.developer { Text(text).foregroundStyle(.secondary) }
                    GetActions(catalog: catalog, app: app, delete: delete).padding(.top, 14)
                }
                .multilineTextAlignment(.center)
                if let store { StoreFacts(entry: store).transition(.opacity) }
                if !screenshots.isEmpty { Screenshots(urls: screenshots) }
                if let text = description ?? store?.description { card("Description") { LongText(text: text) } }
                if let text = whatsNew { card("What’s New") { LongText(text: text) } }
                card("Information") {
                    ForEach(facts, id: \.0) { fact in
                        LabeledContent(fact.0) { Text(fact.1).textSelection(.enabled) }
                        if fact.0 != facts.last?.0 { Divider() }
                    }
                }
                if let versions = app.versions, versions.count > 1 { older(Array(versions.dropFirst())) }
                if let store { appStore(store) }
                permissions
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(maxWidth: 728)
            .frame(maxWidth: .infinity)
        }
        .coordinateSpace(name: Self.space)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background { Ambience(image: catalog.glow?.image) }  // the window's own glow is behind this page
        .task(id: offer.id) {
            let found = await AppStore.shared.entry(for: app)
            guard !Task.isCancelled, found != store else { return }
            withAnimation(.smooth) { store = found }
        }
        .toolbar {
            if isOpen {
                ToolbarItem(placement: .navigation) {
                    Button("Back", systemImage: "chevron.left", action: back).keyboardShortcut("[").help("Back to the store")
                }
                // Always there, because the toolbar does not animate items that come and go.
                ToolbarItem(placement: .navigation) { bar.modifier(Appearing(isVisible: isHeroHidden)) }.sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible)
                ToolbarItem(placement: .primaryAction) {
                    GetButton(catalog: catalog, app: app, place: .bar).modifier(Appearing(isVisible: isHeroHidden))
                }
                .sharedBackgroundVisibility(.hidden)
            }
        }
        .onDisappear {
            if catalog.glow?.id == offer.id { withAnimation(.smooth) { catalog.glow = nil } }
        }
    }

    /// Those of the source show what was changed in the app.
    private var screenshots: [URL] {
        let own = app.currentScreenshots(pad: false)
        return own.isEmpty ? store?.screenshots(pad: false) ?? [] : own
    }

    private var description: String? { app.localizedDescription.flatMap { $0.trimmed.isEmpty ? nil : $0 } }

    /// The notes from the App Store only fit if it is the same version.
    private var whatsNew: String? {
        if let own = app.currentAppVersion?.localizedDescription ?? app.versionDescription, !own.trimmed.isEmpty { return own }
        return store?.version == app.currentVersion ? store?.releaseNotes : nil
    }

    private var size: String? {
        (app.currentAppVersion?.size.map(Int64.init) ?? app.size)?.formatted(.byteCount(style: .file))
    }

    /// What is at the top of the page, for the toolbar.
    private var bar: some View {
        HStack(spacing: 10) {
            AppIcon(image: catalog.glow?.image, size: 30)
            AtMost(width: min(320, max(60, width - 360))) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(app.currentName).font(.headline)
                    Text([app.currentVersion, size].compactMap { $0 }.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
                }
                .lineLimit(1)
            }
        }
    }

    private var facts: [(String, String)] {
        [("Source", offer.source.title), ("Developer", app.developer ?? store?.developer), ("Version", app.currentVersion),
                ("Size", size),
                ("Minimum iOS", app.currentAppVersion?.minOSVersion?.description), ("Category", app.category?.capitalized ?? store?.category),
                ("Updated", app.currentDate?.date.formatted(date: .long, time: .omitted)), ("Bundle ID", app.id)]
            .compactMap { fact in fact.1.flatMap { $0.isEmpty ? nil : (fact.0, $0) } }
    }

    /// What Apple says about the original app. The one from the source can be older or changed.
    private func appStore(_ entry: AppStoreEntry) -> some View {
        card("In the App Store") {
            // Otherwise it is already in the card for the description.
            if description != nil, let text = entry.description, !text.trimmed.isEmpty {
                LongText(text: text)
                Divider()
            }
            let facts = [("Name", entry.name), ("Developer", entry.developer), ("Version", entry.version),
                         ("Updated", entry.updatedDate?.formatted(date: .long, time: .omitted)), ("Price", entry.price),
                         ("Minimum iOS", entry.minimumOS)]
                .compactMap { fact in fact.1.map { (fact.0, $0) } }
            ForEach(facts, id: \.0) { fact in
                LabeledContent(fact.0) { Text(fact.1).textSelection(.enabled) }
                Divider()
            }
            if let url = entry.pageURL { Link("View in App Store", destination: url) }
        }
        .transition(.opacity)
    }

    private func older(_ versions: [ASRepository.App.Version]) -> some View {
        card("Older Versions") {
            let shown = allVersions ? versions : Array(versions.prefix(3))
            ForEach(Array(shown.enumerated()), id: \.offset) { _, version in
                HStack {
                    Text(version.version)
                    if let date = version.date?.date {
                        Text(date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.secondary)
                    }
                    Spacer()
                    GetButton(catalog: catalog, app: app, version: version, isProminent: false)
                }
            }
            if versions.count > 3 {
                Button(allVersions ? "Show Less" : "Show All \(versions.count)") { withAnimation(.smooth) { allVersions.toggle() } }
                    .buttonStyle(.borderless)
            }
        }
    }

    @ViewBuilder private var permissions: some View {
        let privacy = app.appPermissions?.privacy ?? [], entitlements = app.appPermissions?.entitlements ?? []
        if !privacy.isEmpty || !entitlements.isEmpty {
            card("Permissions") {
                ForEach(Array(privacy.enumerated()), id: \.offset) { _, item in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.name)
                        Text(item.usageDescription).font(.callout).foregroundStyle(.secondary)
                    }
                }
                if !entitlements.isEmpty { LongText(text: entitlements.map(\.name).joined(separator: "\n")) }
            }
        }
    }

    private func card(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 11, content: content)
                .frame(maxWidth: .infinity, alignment: .leading).padding(16).surface()
        }
    }
}

/// Rating, age, category and languages in a row, like in the App Store.
private struct StoreFacts: View {
    let entry: AppStoreEntry

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(facts.enumerated()), id: \.offset) { index, fact in
                if index > 0 { Divider().frame(height: 34) }
                VStack(spacing: 4) {
                    Text(fact.title).font(.callout).foregroundStyle(.secondary)
                    Text(fact.value).font(.headline)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var facts: [(title: String, value: String)] {
        var facts: [(title: String, value: String)] = []
        if let rating = entry.rating, let count = entry.ratingCount, count > 0 {
            facts.append(("\(count.formatted(.number.notation(.compactName))) Ratings", "\(rating.formatted(.number.precision(.fractionLength(1)))) ★"))
        }
        if let age = entry.age { facts.append(("Age", age)) }
        if let category = entry.category { facts.append(("Category", category)) }
        if let languages = entry.languages, !languages.isEmpty {
            let first = languages.contains("EN") ? "EN" : languages[0]
            facts.append(("Languages", languages.count > 1 ? "\(first) + \(languages.count - 1)" : first))
        }
        return facts
    }
}

/// Fades in and moves up a bit, like the content that scrolls below the toolbar.
private struct Appearing: ViewModifier {
    let isVisible: Bool

    func body(content: Content) -> some View {
        content
            .opacity(isVisible ? 1 : 0)
            .blur(radius: isVisible ? 0 : 5)
            .offset(y: isVisible ? 0 : 10)
            .animation(.smooth(duration: 0.3), value: isVisible)
            .allowsHitTesting(isVisible)
            .accessibilityHidden(!isVisible)
    }
}

/// As wide as the content, up to a limit. The toolbar shrinks everything that can get smaller, and texts would disappear.
private struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let size = subviews[0].sizeThatFits(.unspecified)
        return CGSize(width: min(size.width, width), height: size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

private struct LongText: View {
    let text: String
    @State private var open = false

    var body: some View {
        let short = text.count < 400 && text.count { $0.isNewline } < 6
        VStack(alignment: .leading, spacing: 8) {
            Text(text.trimmingCharacters(in: .whitespacesAndNewlines)).lineLimit(open || short ? nil : 6).textSelection(.enabled)
            if !short { Button(open ? "Show Less" : "Show More") { withAnimation(.smooth) { open.toggle() } }.buttonStyle(.borderless) }
        }
    }
}

private struct Screenshots: View {
    let urls: [URL]
    /// Whether there is more on each side.
    @State private var hidden = Hidden()

    private nonisolated struct Hidden: Equatable {
        var leading = false
        var trailing = false
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(Array(urls.enumerated()), id: \.offset) { _, url in Picture(url: url, pixels: 1000) { $0.resizable().scaledToFit() } }
            }
        }
        .onScrollGeometryChange(for: Hidden.self) { row in
            Hidden(leading: row.visibleRect.minX > 1, trailing: row.visibleRect.maxX < row.contentSize.width - 1)
        } action: { hidden = $1 }
        .frame(height: 360)
        // Ends with the cards below it, instead of being cut off by the sidebar.
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(hidden.leading ? 0 : 1), .black], startPoint: .leading, endPoint: .trailing).frame(width: 28)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(hidden.trailing ? 0 : 1)], startPoint: .leading, endPoint: .trailing).frame(width: 28)
            }
            .animation(.smooth(duration: 0.2), value: hidden)
        }
    }
}

private struct News: View {
    @Environment(\.openURL) private var openURL
    let items: [ASRepository.News]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    Button { if let url = item.url { openURL(url) } } label: {
                        ZStack(alignment: .bottomLeading) {
                            Rectangle().fill((item.tintColor ?? .gray).gradient)
                            if let url = item.imageURL { Picture(url: url, pixels: 520) { $0.resizable().scaledToFill() }.frame(width: 260, height: 150) }
                            LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .bottom, endPoint: .center)
                            Text(item.title).font(.headline).foregroundStyle(.white).lineLimit(2).padding(14)
                        }
                        .frame(width: 260, height: 150)
                        .clipShape(.rect(cornerRadius: 20))
                    }
                    .buttonStyle(.plain)
                    .disabled(item.url == nil)
                    .help(item.caption)
                }
            }
            .padding(.horizontal, 24)
        }
        .frame(height: 150)
        .padding(.top, 8)
    }
}

private struct Picture<Content: View>: View {
    let url: URL
    let pixels: Int
    @ViewBuilder let content: (Image) -> Content
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                content(Image(nsImage: image)).clipShape(.rect(cornerRadius: 16)).transition(.opacity)
            } else { RoundedRectangle(cornerRadius: 16).fill(.quaternary).frame(minWidth: 120) }
        }
        .task(id: url) {
            let loaded = await Pictures.load(url, pixels)
            withAnimation(.smooth(duration: 0.2)) { image = loaded }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Sources

private struct SourcesView: View {
    @Environment(\.dismiss) private var dismiss
    let catalog: Catalog
    @State private var text = ""
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    HStack {
                        TextField("Address", text: $text, prompt: Text(verbatim: "https://example.com/apps.json"), axis: .vertical)
                            .labelsHidden().lineLimit(1...4).onSubmit(add)
                        if busy { ProgressView().controlSize(.small) }
                        Button("Add", action: add).buttonStyle(.glass).pill().disabled(busy || text.trimmed.isEmpty)
                    }
                } header: { Text("Add Source") } footer: {
                    if let problem { Text(problem).foregroundStyle(.red) } else {
                        Text("You can also paste several addresses, or a list from ESign, KravaSign or MapleSign.")
                    }
                }
                Section("Sources") {
                    if catalog.sources.isEmpty { Text("None yet").foregroundStyle(.secondary) }
                    ForEach(catalog.sources) { source in row(source) }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Copy All Addresses") { copy(catalog.sources) }.disabled(catalog.sources.isEmpty)
                Spacer()
                Button("Done") { dismiss() }.prominent().keyboardShortcut(.cancelAction)
            }
            .pill()
            .padding(20)
        }
        .frame(width: 520, height: 480)
    }

    private func row(_ source: Source) -> some View {
        HStack(spacing: 12) {
            RemoteIcon(url: source.icon, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(source.title).fontWeight(.medium)
                if let problem = catalog.problems[source.id] {
                    Text(problem).font(.callout).foregroundStyle(.red)
                } else {
                    Text(source.url.absoluteString).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                }
            }
            Spacer()
            MoreMenu {
                Button("Copy Address", systemImage: "link") { copy([source]) }
                Button("Remove", systemImage: "trash", role: .destructive) { withAnimation(.smooth) { catalog.remove(source) } }
            }
        }
        .padding(.vertical, 2)
    }

    private func copy(_ sources: [Source]) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(sources.map(\.url.absoluteString).joined(separator: "\n"), forType: .string)
    }

    private func add() {
        guard !busy, !text.trimmed.isEmpty else { return }
        busy = true
        Task {
            problem = await catalog.add(text)
            if problem == nil { text = "" }
            busy = false
        }
    }
}
