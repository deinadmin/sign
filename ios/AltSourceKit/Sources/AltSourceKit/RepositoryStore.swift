//
//  RepositoryStore.swift
//  Sign
//

import CryptoKit
import Foundation

/// The sources of the store, in memory and on the disk. The apps of the last time are there right away, and only
/// what the server really changed is read again. Whatever goes wrong with the network, loaded apps stay.
@MainActor
public final class RepositoryStore {
	/// A source is asked again after this time.
	public nonisolated static let interval: TimeInterval = 30 * 60

	public private(set) var repositories: [URL: ASRepository] = [:]
	/// Why the last attempt failed.
	public private(set) var problems: [URL: String] = [:]
	/// Called after any of this changed.
	public var onChange: () -> Void = {}

	private let files: RepositoryFiles
	private let session: URLSession
	/// When the server last answered.
	private var checked: [URL: Date] = [:]
	/// Sources that were looked up on the disk.
	private var restored: Set<URL> = []
	private var restoring: [URL: Task<Void, Never>] = [:]
	/// They do not belong to the view that asked for them, so they go on when it disappears.
	private var running: [URL: Task<Void, Never>] = [:]
	private var updates: Task<Void, Never>?

	public init(folder: URL, session: URLSession? = nil) {
		files = RepositoryFiles(folder: folder)
		self.session = session ?? {
			let configuration = URLSessionConfiguration.default
			configuration.urlCache = nil  // the files here replace it
			return URLSession(configuration: configuration)
		}()
	}

	public var isLoading: Bool { !running.isEmpty }
	public func isLoading(_ url: URL) -> Bool { running[url] != nil }
	/// False for the short time until it is known whether there are apps on the disk.
	public func isRestored(_ url: URL) -> Bool { restored.contains(url) }

	// MARK: Loading

	/// Shows what is on the disk, then asks the servers that were not asked for a while.
	public func load(_ urls: [URL]) async {
		await restore(urls)
		await refresh(urls.filter { isStale($0) })
	}

	/// Asks the servers now. Returns when all of them answered.
	public func refresh(_ urls: [URL]) async {
		await restore(urls)
		var started = false
		let tasks = Set(urls).map { url -> Task<Void, Never> in
			if let task = running[url] { return task }
			let task = Task { await self.update(url) }
			running[url] = task
			started = true
			return task
		}
		if started { onChange() }
		for task in tasks { await task.value }
	}

	/// Keeps the sources up to date for as long as the app runs.
	public func keepUpdated(_ urls: @escaping @MainActor () -> [URL]) {
		guard updates == nil else { return }
		updates = Task { [weak self] in
			while !Task.isCancelled {
				await self?.load(urls())
				// Shorter than the interval, because the clock stands still while the device sleeps.
				try? await Task.sleep(nanoseconds: 5 * 60 * 1_000_000_000)
			}
		}
	}

	/// Loads a source that is new. Throws if there is none at this address.
	@discardableResult
	public func add(_ url: URL) async throws -> ASRepository {
		if let repository = repositories[url] { return repository }
		guard let (repository, date) = try await files.fetch(url, isKnown: false, with: session) else {
			throw RepositoryError.unreadable
		}
		keep(repository, date, for: url)
		onChange()
		return repository
	}

	private func isStale(_ url: URL) -> Bool {
		guard repositories[url] != nil, let date = checked[url] else { return true }
		return abs(date.timeIntervalSinceNow) >= Self.interval
	}

	private func restore(_ urls: [URL]) async {
		let new = Set(urls).filter { !restored.contains($0) && restoring[$0] == nil }
		if !new.isEmpty {
			let files = files
			// All at once, so that the list appears complete.
			let task = Task {
				let found = await withTaskGroup(of: (URL, ASRepository, Date)?.self) { group in
					for url in new {
						group.addTask { files.read(url).map { (url, $0.repository, $0.checked) } }
					}
					var found: [(URL, ASRepository, Date)] = []
					for await one in group { if let one { found.append(one) } }
					return found
				}
				for (url, repository, date) in found where restoring[url] != nil && repositories[url] == nil {
					keep(repository, date, for: url)
				}
				for url in new where restoring.removeValue(forKey: url) != nil { restored.insert(url) }
				onChange()
			}
			for url in new { restoring[url] = task }
		}
		for task in Set(urls.compactMap { restoring[$0] }) { await task.value }
	}

	private func update(_ url: URL) async {
		let result: Result<(repository: ASRepository, checked: Date)?, Error>
		do {
			result = .success(try await files.fetch(url, isKnown: repositories[url] != nil, with: session))
		} catch {
			result = .failure(error)
		}
		guard !Task.isCancelled else { return }  // removed in the meantime
		running[url] = nil
		switch result {
		case .success(let new?):
			keep(new.repository, new.checked, for: url)
		case .success(nil):
			checked[url] = Date()
			problems[url] = nil
		case .failure(let error):
			problems[url] = error.localizedDescription
		}
		onChange()
	}

	private func keep(_ repository: ASRepository, _ date: Date, for url: URL) {
		repositories[url] = repository
		checked[url] = date
		problems[url] = nil
		restored.insert(url)
	}

	// MARK: Removing

	/// Forgets all other sources, also on the disk.
	public func keep(only urls: [URL]) {
		let urls = Set(urls)
		let others = Set(repositories.keys).union(problems.keys).union(running.keys).union(restoring.keys).subtracting(urls)
		others.forEach(forget)
		let files = files
		Task.detached(priority: .utility) { files.remove(except: urls) }
		if !others.isEmpty { onChange() }
	}

	/// Stops all requests. The apps stay.
	public func stop() {
		running.values.forEach { $0.cancel() }
		running = [:]
		onChange()
	}

	public func removeAll() {
		Set(repositories.keys).union(problems.keys).union(running.keys).union(restoring.keys).forEach(forget)
		files.remove(except: [])
		onChange()
	}

	/// In bytes.
	public var size: Int { files.size }

	private func forget(_ url: URL) {
		running.removeValue(forKey: url)?.cancel()
		restoring[url] = nil
		restored.remove(url)
		repositories[url] = nil
		problems[url] = nil
		checked[url] = nil
	}
}

enum RepositoryError: LocalizedError {
	case status(Int)
	case unreadable

	var errorDescription: String? {
		switch self {
		case .status(let status): "The server answered with error \(status)."
		case .unreadable: "This is not an AltStore source."
		}
	}
}

/// One file with the answer of the server for every source, and one with what is known about it.
/// The answer is kept as it came, so that newer versions of the app can read more of it.
struct RepositoryFiles: Sendable {
	let folder: URL

	struct Info: Codable {
		var etag: String?
		var modified: String?
		var digest: Data
		var checked: Date
	}

	private func name(_ url: URL) -> String {
		SHA256.hash(data: Data(url.absoluteString.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
	}
	private func content(_ url: URL) -> URL { folder.appendingPathComponent(name(url) + ".json") }
	private func info(_ url: URL) -> URL { folder.appendingPathComponent(name(url) + ".info") }

	private func readInfo(_ url: URL) -> Info? {
		(try? Data(contentsOf: info(url))).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
	}

	func read(_ url: URL) -> (repository: ASRepository, checked: Date)? {
		guard
			let data = try? Data(contentsOf: content(url), options: .mappedIfSafe),
			let repository = try? JSONDecoder().decode(ASRepository.self, from: data)
		else { return nil }
		return (repository, readInfo(url)?.checked ?? .distantPast)
	}

	/// Returns nil if nothing changed. `isKnown` says that the apps of the last answer are loaded.
	func fetch(_ url: URL, isKnown: Bool, with session: URLSession) async throws -> (repository: ASRepository, checked: Date)? {
		var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
		let old = isKnown ? readInfo(url) : nil
		if let etag = old?.etag { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
		if let modified = old?.modified { request.setValue(modified, forHTTPHeaderField: "If-Modified-Since") }

		let (data, response) = try await load(request, with: session)
		let http = response as? HTTPURLResponse
		if http?.statusCode == 304, var old {
			old.checked = Date()
			write(old, for: url)
			return nil
		}
		if let status = http?.statusCode, status != 200 { throw RepositoryError.status(status) }

		let new = Info(
			etag: http?.value(forHTTPHeaderField: "ETag"),
			modified: http?.value(forHTTPHeaderField: "Last-Modified"),
			digest: Data(SHA256.hash(data: data)),
			checked: Date()
		)
		// Not every server knows what it sent before.
		if let old, old.digest == new.digest {
			write(new, for: url)
			return nil
		}
		let repository: ASRepository
		do {
			repository = try JSONDecoder().decode(ASRepository.self, from: data)
		} catch is DecodingError {
			throw RepositoryError.unreadable
		}
		try Task.checkCancellation()
		// The information comes last. If only the content is written, the next request gets all of it again.
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		if (try? data.write(to: content(url), options: .atomic)) != nil { write(new, for: url) }
		return (repository, new.checked)
	}

	/// The system cuts connections while the app is in the background. The next attempt works.
	private func load(_ request: URLRequest, with session: URLSession) async throws -> (Data, URLResponse) {
		do {
			return try await session.data(for: request)
		} catch let error as URLError where error.code == .networkConnectionLost {
			return try await session.data(for: request)
		}
	}

	private func write(_ new: Info, for url: URL) {
		try? JSONEncoder().encode(new).write(to: info(url), options: .atomic)
	}

	private var all: [URL] {
		(try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey])) ?? []
	}

	func remove(except urls: Set<URL>) {
		let names = Set(urls.map(name))
		for file in all where ["json", "info"].contains(file.pathExtension)
			&& !names.contains(file.deletingPathExtension().lastPathComponent) {
			try? FileManager.default.removeItem(at: file)
		}
	}

	var size: Int {
		all.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }
	}
}
