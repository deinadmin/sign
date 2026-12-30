import AltSourceKit
import AppKit
import ImageIO
import Observation
import SignSync
import SwiftUI

/// An AltStore source ("repo") the user added.
nonisolated struct Source: Codable, Identifiable, Hashable {
    let url: URL
    var name: String?
    /// The identifier in the file of the source. The iPhone app tells sources apart by it.
    var identifier: String?
    var icon: URL?
    let added: Date

    var id: URL { url }
    var title: String { name ?? url.host() ?? url.absoluteString }

    init(_ url: URL) {
        (self.url, added) = (url, Date(timeIntervalSince1970: Date.now.timeIntervalSince1970.rounded()))
    }

    /// The same three the iPhone app starts with.
    static let builtIn = [
        "https://community-apps.sidestore.io/sidecommunity.json",
        "https://github.com/LiveContainer/LiveContainer/releases/download/1.0/apps.json",
        "https://alt.crystall1ne.dev",
    ].map { Source(URL(string: $0)!) }
}

/// An app in the store. A class, because SwiftUI compares and copies the whole list, which can have thousands of them.
nonisolated final class Offer: Identifiable, Hashable, Sendable {
    /// Stays the same when the sources are loaded again.
    let id: String
    let source: Source
    let app: ASRepository.App

    init(source: Source, app: ASRepository.App) {
        (self.id, self.source, self.app) = ("\(source.url.absoluteString) \(app.key)", source, app)
    }

    var detail: String {
        [app.currentVersion, app.currentDescription ?? app.developer]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    static func == (a: Offer, b: Offer) -> Bool { a === b || (a.id == b.id && a.source == b.source && a.app == b.app) }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

enum Download {
    case running(Double?)
    case done(URL)
}

/// A download that is running.
struct Transfer: Identifiable {
    let url: URL
    let name: String
    var id: URL { url }
}

/// A file in the downloads folder, as it came from the store. If the size changed, it is another file by now.
nonisolated private struct Saved: Codable {
    let origin: URL
    let size: Int
    /// What a signed app says about where it comes from. Missing in lists of older versions.
    var mark: AppMark?
}

/// The store: sources, their apps, and downloads.
@Observable
final class Catalog {
    private(set) var sources: [Source] = []
    private(set) var problems: [Source.ID: String] = [:]
    /// All apps. The ones that did not change are the same objects as before.
    private(set) var offers: [Offer] = []
    /// Counts the changes of `offers`.
    private(set) var revision = 0
    private(set) var isLoading = false
    /// Sources without apps that are still being loaded, so that something can appear.
    private(set) var isWaiting = false
    /// False until it is known what is on the disk.
    private(set) var isReady = false
    private(set) var downloads: [URL: Download] = [:]  // the running ones, by address
    /// What the running downloads are called, in the order they started.
    private(set) var transfers: [Transfer] = []
    /// The downloaded files, by `ASRepository.App.origin`.
    private(set) var files: [URL: URL] = [:]
    /// Downloads that something waits for. They do not open.
    @ObservationIgnored private var expected: Set<URL> = []
    /// The icon of the app whose page is open. It colors the window.
    var glow: (id: String, image: NSImage)?

    @ObservationIgnored var onError: (String) -> Void = { _ in }
    @ObservationIgnored var onDownload: (URL) -> Void = { _ in }
    /// The user added or removed a source.
    @ObservationIgnored var onEdit: () -> Void = {}
    @ObservationIgnored private let store = RepositoryStore(folder: Runtime.support.appending(path: "store", directoryHint: .isDirectory))
    /// What the offers are made of.
    @ObservationIgnored private var shown: [(source: Source, repository: ASRepository)] = []
    @ObservationIgnored private var building: Task<Void, Never>?
    @ObservationIgnored private var library = Runtime.support
    /// False when the file is damaged. Then it is never overwritten.
    @ObservationIgnored private(set) var canSave = false
    @ObservationIgnored private var tasks: [URL: URLSessionDownloadTask] = [:]

    private var file: URL { library.appending(path: "sources.json") }
    private var folder: URL { library.appending(path: "downloads", directoryHint: .isDirectory) }
    private var list: URL { folder.appending(path: ".store.json") }

    // MARK: Sources

    func open(_ library: URL) {
        self.library = library
        do {
            if file.exists {
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .iso8601
                sources = try decoder.decode([Source].self, from: Data(contentsOf: file))
            } else {
                sources = Source.builtIn
            }
            canSave = true
        } catch {
            (sources, canSave) = ([], false)
            onError("The list of sources cannot be read. Fix or remove \(file.short).")
        }
        store.onChange = { [weak self] in self?.update() }
        if canSave { store.keep(only: sources.map(\.url)) }
        update()
        store.keepUpdated { [weak self] in self?.sources.map(\.url) ?? [] }  // also while nobody looks at the store
        load()
        findDownloads()
    }

    private func save() {
        guard canSave else { return }
        do {
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(sources).write(to: file, options: .atomic)
        } catch { onError(error.localizedDescription) }
    }

    /// Asks the servers of all sources that were not asked for a while.
    func load() {
        let urls = sources.map(\.url)
        Task { await store.load(urls) }
    }

    /// Asks all servers now. The apps on the screen stay until there is something new.
    func refresh() async { await store.refresh(sources.map(\.url)) }

    var repositories: [(url: URL, repository: ASRepository)] {
        _ = revision  // `shown` is not observed
        return shown.map { ($0.source.url, $0.repository) }
    }

    func news(of id: Source.ID?) -> [ASRepository.News] {
        _ = revision  // `store` is not observed
        return id.flatMap { store.repositories[$0]?.news } ?? []
    }

    /// Adds one address, several lines, or a list exported by ESign, KravaSign or MapleSign. Returns what went wrong.
    func add(_ text: String) async -> String? {
        guard canSave else { return "Fix or remove \(file.short) first." }
        let urls = ASDeobfuscator.decode(with: text).compactMap { line in
            let url = URL(string: line.contains("://") ? line : "https://" + line)
            return url?.scheme == "https" && url?.host()?.contains(".") == true ? url : nil
        }
        guard !urls.isEmpty else { return "Enter an address that starts with https://" }
        var problem: String?, known = 0
        for url in urls {
            if sources.contains(where: { $0.url == url }) { known += 1; continue }
            do {
                let repository = try await store.add(url)
                if let id = repository.id, sources.contains(where: { $0.identifier == id }) { known += 1; continue }
                sources.append(Source(url))
                save()
                update()
                onEdit()
            } catch { problem = "\(url.host() ?? ""): \(error.localizedDescription)" }
        }
        return problem ?? (known == urls.count ? "Already added." : nil)
    }

    func remove(_ source: Source) {
        sources.removeAll { $0.id == source.id }
        save()
        store.keep(only: sources.map(\.url))
        update()
        onEdit()
    }

    /// Adds a source that came from an iPhone.
    func put(_ item: Item.Source) {
        guard canSave, !sources.contains(where: { $0.url == item.url }) else { return }
        var source = Source(item.url)
        (source.name, source.identifier, source.icon) = (item.name, item.identifier, item.icon)
        sources.append(source)
        save()
        update()
        load()
    }

    func remove(address: String) {
        if let source = sources.first(where: { $0.url.absoluteString == address }) { remove(source) }
    }

    /// Takes over what the store has now.
    private func update() {
        var new = sources
        for index in new.indices {
            guard let repository = store.repositories[new[index].url] else { continue }
            new[index].name = repository.name ?? new[index].name
            (new[index].identifier, new[index].icon) = (repository.id, repository.currentIconURL)
        }
        if new != sources {
            sources = new
            save()
        }
        let known = Set(sources.map(\.url))
        let problems = store.problems.filter { known.contains($0.key) }
        if problems != self.problems { self.problems = problems }
        if isLoading != store.isLoading { isLoading = store.isLoading }

        let isRestored = sources.allSatisfy { store.isRestored($0.url) }
        let isWaiting = sources.contains { store.repositories[$0.url] == nil && (store.isLoading($0.url) || store.problems[$0.url] == nil) }
        let current = sources.compactMap { source in store.repositories[source.url].map { (source: source, repository: $0) } }
        guard !current.elementsEqual(shown, by: { $0 == $1 }) else {
            if building == nil { finish(isRestored, isWaiting) }
            return
        }
        shown = current
        building?.cancel()
        building = Task {
            let offers = await Self.build(current, from: offers)
            guard !Task.isCancelled else { return }
            building = nil
            if offers != self.offers { self.offers = offers }
            revision += 1
            update()  // the state can have changed in the meantime
        }
    }

    private func finish(_ isRestored: Bool, _ isWaiting: Bool) {
        if isRestored != isReady { isReady = isRestored }
        if isWaiting != self.isWaiting { self.isWaiting = isWaiting }
    }

    /// Reuses the offers that are still the same, so that SwiftUI leaves their rows alone.
    @concurrent private nonisolated static func build(_ sources: [(source: Source, repository: ASRepository)], from old: [Offer]) async -> [Offer] {
        let old = Dictionary(old.map { ($0.id, $0) }) { first, _ in first }
        return sources.flatMap { source, repository in
            repository.apps.map { app in
                let new = Offer(source: source, app: app)
                return old[new.id].flatMap { $0 == new ? $0 : nil } ?? new
            }
        }
    }

    // MARK: Downloads

    func download(of app: ASRepository.App, _ version: ASRepository.App.Version?) -> Download? {
        if let url = app.downloadURL(of: version), let running = downloads[url] { return running }
        return app.origin(of: version).flatMap { files[$0] }.map { .done($0) }
    }

    /// Looks which downloads are still there. The user can delete or replace them in the Finder.
    func findDownloads() {
        let saved = savedDownloads()
        let found = Dictionary(saved.map { ($1.origin, folder.appending(path: $0)) }) { first, _ in first }
        if found != files { files = found }
    }

    private func savedDownloads() -> [String: Saved] {
        guard let data = try? Data(contentsOf: list), let saved = try? JSONDecoder().decode([String: Saved].self, from: data) else { return [:] }
        return saved.filter { Self.size(folder.appending(path: $0.key)) == $0.value.size }
    }

    /// Where a file in the downloads folder comes from.
    func mark(of path: String) -> AppMark? {
        let file = URL(filePath: path)
        guard file.deletingLastPathComponent().path == URL(filePath: folder.path).path else { return nil }
        return savedDownloads()[file.lastPathComponent]?.mark
    }

    private func remember(_ target: URL, _ origin: URL?, _ mark: AppMark) {
        var saved = savedDownloads()
        saved[target.lastPathComponent] = origin.flatMap { origin in Self.size(target).map { Saved(origin: origin, size: $0, mark: mark) } }
        do { try JSONEncoder().encode(saved).write(to: list, options: .atomic) } catch { onError(error.localizedDescription) }
        findDownloads()
    }

    private static func size(_ file: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int
    }

    /// The file of an app, downloaded if it is not there yet. Nil if that did not work.
    func fetch(_ app: ASRepository.App) async -> URL? {
        guard let url = app.downloadURL(of: nil), let origin = app.origin(of: nil) else { return nil }
        findDownloads()
        if files[origin] == nil {
            expected.insert(url)
            download(app)
            while downloads[url] != nil { try? await Task.sleep(for: .milliseconds(200)) }
            expected.remove(url)
        }
        return files[origin]
    }

    /// Downloads into the library. `onDownload` gets the file.
    func download(_ app: ASRepository.App, version: ASRepository.App.Version? = nil) {
        guard let url = app.downloadURL(of: version), downloads[url] == nil else { return }
        let origin = app.origin(of: version)
        let source = offers.first { $0.app.key == app.key && $0.app == app }?.source.url
        let mark = AppMark(id: app.id, name: app.currentName, version: version?.version ?? app.currentVersion, source: source?.sourceID)
        let name = "\(app.currentName) \(version?.version ?? app.currentVersion ?? "")".trimmed
            .replacing(/[\/:\x00-\x1f]/, with: "-").drop { $0 == "." }.prefix(100)
        let folder = folder
        // An imported app can have the same name. Only a file from the store gets replaced.
        let known = savedDownloads()
        var target = folder.appending(path: "\(name).ipa"), number = 2
        while target.exists, known[target.lastPathComponent] == nil {
            target = folder.appending(path: "\(name)-\(number).ipa")
            number += 1
        }
        let size = version?.size.map(Int64.init) ?? app.currentAppVersion?.size.map(Int64.init) ?? app.size ?? 0

        load(url, name: app.currentName) { [self] in
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            _ = try await transfer(url, size: size, to: target)
            stopped(url)
            remember(target, origin, mark)
            if !expected.contains(url) { onDownload(target) }
        }
    }

    /// Downloads a file that is not from the store. `use` gets it and has to copy it, then it is removed.
    func download(link url: URL, use: @escaping (URL) async throws -> Void) {
        guard downloads[url] == nil else { return }
        load(url, name: url.lastPathComponent.isEmpty ? url.host() ?? "" : url.lastPathComponent) { [self] in
            let folder = FileManager.default.temporaryDirectory.appending(path: "sign-\(UUID().uuidString)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let file = folder.appending(path: "download")
            let suggested = try await transfer(url, size: 0, to: file) ?? "App"
            var name = suggested.replacing(/[\/:\x00-\x1f]/, with: "-")
            if !["ipa", "tipa"].contains((name as NSString).pathExtension.lowercased()) { name += ".ipa" }
            let target = folder.appending(path: name)
            try FileManager.default.moveItem(at: file, to: target)
            try await use(target)
        }
    }

    private func load(_ url: URL, name: String, _ work: @escaping () async throws -> Void) {
        downloads[url] = .running(nil)
        transfers.append(Transfer(url: url, name: name))
        Task {
            do { try await work() } catch {
                if (error as? URLError)?.code != .cancelled { onError("\(name): \(error.localizedDescription)") }
            }
            stopped(url)
        }
    }

    private func stopped(_ url: URL) {
        downloads[url] = nil
        transfers.removeAll { $0.url == url }
    }

    /// Reports the progress in `downloads`. Returns the name the server gives the file.
    private func transfer(_ url: URL, size: Int64, to target: URL) async throws -> String? {
        let progress = Task {
            while !Task.isCancelled {
                try await Task.sleep(for: .milliseconds(250))
                guard let task = tasks[url] else { continue }
                let total = max(task.countOfBytesExpectedToReceive, size)
                downloads[url] = .running(total > 0 ? min(1, Double(task.countOfBytesReceived) / Double(total)) : nil)
            }
        }
        defer { progress.cancel(); tasks[url] = nil }
        return try await withCheckedThrowingContinuation { (done: CheckedContinuation<String?, Error>) in
            let task = URLSession.shared.downloadTask(with: url) { file, response, error in
                done.resume(with: Result {
                    try Self.finish(file, response, error, target)
                    return response?.suggestedFilename
                })
            }
            tasks[url] = task
            task.resume()
        }
    }

    func cancel(_ url: URL) { tasks[url]?.cancel() }

    /// The temporary file disappears when the callback returns, so it is moved right there.
    private nonisolated static func finish(_ file: URL?, _ response: URLResponse?, _ error: Error?, _ target: URL) throws {
        if let error { throw error }
        guard let file else { throw URLError(.badServerResponse) }
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw BridgeError(message: "The server answered with error \(status).")
        }
        try? FileManager.default.removeItem(at: target)
        try FileManager.default.moveItem(at: file, to: target)
    }
}

/// Sorts and filters the offers away from the main thread.
actor OfferList {
    /// The last sorted list, because searching does not change the order.
    private var sorted: (revision: Int, sort: StoreView.Sort, offers: [Offer])?

    /// Returns nil if it was cancelled.
    func find(_ query: StoreView.Query, in offers: [Offer]) -> [Offer]? {
        guard !Task.isCancelled else { return nil }
        if sorted?.revision != query.revision || sorted?.sort != query.sort {
            sorted = (query.revision, query.sort, Self.sort(offers, by: query.sort))
        }
        var found: [Offer] = []
        for (index, offer) in (sorted?.offers ?? []).enumerated() {
            if index.isMultiple(of: 256), Task.isCancelled { return nil }
            if query.only == nil || offer.source.id == query.only, query.text.isEmpty || Self.matches(offer.app, query.text) { found.append(offer) }
        }
        return found
    }

    private static func matches(_ app: ASRepository.App, _ text: String) -> Bool {
        [app.currentName, app.developer ?? "", app.id ?? ""].contains { $0.localizedStandardContains(text) }
    }

    private static func sort(_ offers: [Offer], by sort: StoreView.Sort) -> [Offer] {
        switch sort {
        case .source: offers
        case .name:
            offers.map { ($0, $0.app.currentName) }.sorted { $0.1.localizedStandardCompare($1.1) == .orderedAscending }.map(\.0)
        case .date:
            offers.map { ($0, $0.app.currentDate?.date ?? .distantPast) }.sorted { $0.1 > $1.1 }.map(\.0)
        }
    }
}

/// Loads pictures of the store in the size they are shown. Sources often link icons with 1024 pixels.
enum Pictures {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.totalCostLimit = 200 << 20
        return cache
    }()

    /// The shared cache of the system has only room for a few hundred icons.
    private nonisolated static let session: URLSession = {
        let configuration = URLSessionConfiguration.default
        let folder = URL.cachesDirectory.appending(path: "local.sign.mac/pictures", directoryHint: .isDirectory)
        configuration.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 500 << 20, directory: folder)
        return URLSession(configuration: configuration)
    }()

    static func cached(_ url: URL, _ pixels: Int) -> NSImage? { cache.object(forKey: "\(pixels) \(url)" as NSString) }

    static func load(_ url: URL, _ pixels: Int) async -> NSImage? {
        if let image = cached(url, pixels) { return image }
        guard let small = await fetch(url, pixels) else { return nil }
        let image = NSImage(cgImage: small, size: .zero)
        cache.setObject(image, forKey: "\(pixels) \(url)" as NSString, cost: small.bytesPerRow * small.height)
        return image
    }

    @concurrent private nonisolated static func fetch(_ url: URL, _ pixels: Int) async -> CGImage? {
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 30)
        guard let (data, _) = try? await session.data(for: request),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }
}
