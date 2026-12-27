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

/// An app in the store.
struct Offer: Identifiable, Hashable {
    let source: Source
    let app: ASRepository.App

    var id: UUID { app.uuid }
    var detail: String {
        [app.currentVersion, app.currentDescription ?? app.developer]
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.joined(separator: " · ")
    }
    static func == (a: Offer, b: Offer) -> Bool { a.id == b.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

enum Download {
    case running(Double?)
    case done(URL)
}

/// A file in the downloads folder, as it came from the store. If the size changed, it is another file by now.
nonisolated private struct Saved: Codable {
    let origin: URL
    let size: Int
}

/// The store: sources, their apps, and downloads. Loads only while someone looks at it.
@Observable
final class Catalog {
    private(set) var sources: [Source] = []
    private(set) var repositories: [Source.ID: ASRepository] = [:]
    private(set) var problems: [Source.ID: String] = [:]
    private(set) var offers: [Offer] = []
    private(set) var isLoading = false
    private(set) var downloads: [URL: Download] = [:]  // the running ones, by address
    /// The downloaded files, by `ASRepository.App.origin`.
    private(set) var files: [URL: URL] = [:]
    /// The icon of the app whose page is open. It colors the window.
    var glow: (id: String, image: NSImage)?

    @ObservationIgnored var onError: (String) -> Void = { _ in }
    @ObservationIgnored var onDownload: (URL) -> Void = { _ in }
    /// The user added or removed a source.
    @ObservationIgnored var onEdit: () -> Void = {}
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
        repositories = repositories.filter { id, _ in sources.contains { $0.id == id } }
        problems = [:]
        update()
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

    /// Loads sources that are not loaded yet, or all of them again.
    func load(refresh: Bool = false) async {
        guard !isLoading else { return }
        let wanted = sources.filter { refresh || repositories[$0.id] == nil }
        guard !wanted.isEmpty else { return }
        isLoading = true
        defer { isLoading = false }
        await withTaskGroup(of: (Source.ID, Result<ASRepository, Error>).self) { group in
            for source in wanted {
                group.addTask {
                    do { return (source.id, .success(try await Self.fetch(source.url))) } catch { return (source.id, .failure(error)) }
                }
            }
            for await (id, result) in group {
                switch result {
                case .success(let repository): keep(repository, for: id)
                case .failure(let error): problems[id] = error.localizedDescription
                }
            }
        }
        update()
    }

    private func keep(_ repository: ASRepository, for id: Source.ID) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }  // removed in the meantime
        repositories[id] = repository
        problems[id] = nil
        var source = sources[index]
        (source.name, source.identifier, source.icon) = (repository.name ?? source.name, repository.id, repository.currentIconURL)
        if source != sources[index] {
            sources[index] = source
            save()
        }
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
                let repository = try await Self.fetch(url)
                if let id = repository.id, sources.contains(where: { $0.identifier == id }) { known += 1; continue }
                sources.append(Source(url))
                keep(repository, for: url)
                save()
                onEdit()
            } catch { problem = "\(url.host() ?? ""): \(error.localizedDescription)" }
        }
        update()
        return problem ?? (known == urls.count ? "Already added." : nil)
    }

    func remove(_ source: Source) {
        sources.removeAll { $0.id == source.id }
        repositories[source.id] = nil
        problems[source.id] = nil
        save()
        update()
        onEdit()
    }

    /// Adds a source that came from an iPhone. Its apps load when someone looks at the store.
    func put(_ item: Item.Source) {
        guard canSave, !sources.contains(where: { $0.url == item.url }) else { return }
        var source = Source(item.url)
        (source.name, source.identifier, source.icon) = (item.name, item.identifier, item.icon)
        sources.append(source)
        save()
        update()
    }

    func remove(address: String) {
        if let source = sources.first(where: { $0.url.absoluteString == address }) { remove(source) }
    }

    private func update() {
        offers = sources.flatMap { source in (repositories[source.id]?.apps ?? []).map { Offer(source: source, app: $0) } }
    }

    @concurrent private nonisolated static func fetch(_ url: URL) async throws -> ASRepository {
        let request = URLRequest(url: url, cachePolicy: .reloadRevalidatingCacheData, timeoutInterval: 30)
        let (data, response) = try await URLSession.shared.data(for: request)
        if let status = (response as? HTTPURLResponse)?.statusCode, status != 200 {
            throw BridgeError(message: "The server answered with error \(status).")
        }
        do { return try JSONDecoder().decode(ASRepository.self, from: data) } catch is DecodingError {
            throw BridgeError(message: "This is not an AltStore source.")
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

    private func remember(_ target: URL, _ origin: URL?) {
        var saved = savedDownloads()
        saved[target.lastPathComponent] = origin.flatMap { origin in Self.size(target).map { Saved(origin: origin, size: $0) } }
        do { try JSONEncoder().encode(saved).write(to: list, options: .atomic) } catch { onError(error.localizedDescription) }
        findDownloads()
    }

    private static func size(_ file: URL) -> Int? {
        (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int
    }

    /// Downloads into the library. `onDownload` gets the file.
    func download(_ app: ASRepository.App, version: ASRepository.App.Version? = nil) {
        guard let url = app.downloadURL(of: version), downloads[url] == nil else { return }
        let origin = app.origin(of: version)
        let name = "\(app.currentName) \(version?.version ?? app.currentVersion ?? "")".trimmed
            .replacing(/[\/:\x00-\x1f]/, with: "-").drop { $0 == "." }.prefix(100)
        let folder = folder
        let target = folder.appending(path: "\(name).ipa")
        let size = version?.size.map(Int64.init) ?? app.currentAppVersion?.size.map(Int64.init) ?? app.size ?? 0

        downloads[url] = .running(nil)
        Task {
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let progress = Task {
                    while !Task.isCancelled {
                        try await Task.sleep(for: .milliseconds(250))
                        guard let task = tasks[url] else { continue }
                        let total = max(task.countOfBytesExpectedToReceive, size)
                        downloads[url] = .running(total > 0 ? min(1, Double(task.countOfBytesReceived) / Double(total)) : nil)
                    }
                }
                defer { progress.cancel(); tasks[url] = nil }
                try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                    let task = URLSession.shared.downloadTask(with: url) { file, response, error in
                        done.resume(with: Result { try Self.finish(file, response, error, target) })
                    }
                    tasks[url] = task
                    task.resume()
                }
                downloads[url] = nil
                remember(target, origin)
                onDownload(target)
            } catch {
                downloads[url] = nil
                if (error as? URLError)?.code != .cancelled { onError("\(app.currentName): \(error.localizedDescription)") }
            }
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

/// Loads pictures of the store in the size they are shown. Sources often link icons with 1024 pixels.
enum Pictures {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 400
        return cache
    }()

    static func cached(_ url: URL, _ pixels: Int) -> NSImage? { cache.object(forKey: "\(pixels) \(url)" as NSString) }

    static func load(_ url: URL, _ pixels: Int) async -> NSImage? {
        if let image = cached(url, pixels) { return image }
        guard let small = await fetch(url, pixels) else { return nil }
        let image = NSImage(cgImage: small, size: .zero)
        cache.setObject(image, forKey: "\(pixels) \(url)" as NSString)
        return image
    }

    @concurrent private nonisolated static func fetch(_ url: URL, _ pixels: Int) async -> CGImage? {
        let request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 30)
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
        ] as CFDictionary)
    }
}
