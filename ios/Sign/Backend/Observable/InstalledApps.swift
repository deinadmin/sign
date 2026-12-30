//
//  InstalledApps.swift
//  Sign
//

import AltSourceKit
import Combine
import IDeviceSwift
import NimbleExtensions
import SignSync
import UIKit
import UserNotifications

/// The apps that Sign installed on this device, and those the Mac found on it.
///
/// iOS does not tell which apps are installed. Every app Sign signs gets a URL scheme of its own, and iOS says whether
/// something opens that. There are only a few of them (`Slots`). For other apps the Mac tells when they are gone.
/// With `DeviceAccess`, iOS tells everything.
@MainActor
final class InstalledApps: ObservableObject {
	static let shared = InstalledApps()

	struct Row: Identifiable {
		let app: Installation
		/// The app in the store, if one of the sources has it.
		let match: UpdateIndex.Match?
		/// The name of that source.
		let source: String?
		var hasUpdate: Bool { match?.isNewer == true && app.choice != "" }
		var id: String { app.id }
	}

	/// How an app was signed, so that an update looks the same.
	struct Recipe: Codable {
		var options: Options
		/// Only if it is not the one in the app.
		var icon: Data?

		/// The options for a new version.
		var renewed: Options {
			var new = options
			// The folder of Sign can have another path by now.
			new.injectionFiles = options.injectionFiles.compactMap { file in
				TweakLibrary.shared.tweaks.first { $0.lastPathComponent == file.lastPathComponent }
			}
			new.appVersion = nil
			return new
		}
	}

	private struct Entry: Codable {
		var app: Installation
		/// Its URL scheme was found, so it is deleted once the scheme is gone.
		var isVerified = false
	}

	private struct Saved: Codable {
		var entries: [Entry] = []
		/// The last list from the Mac that was read.
		var sighting: Date?
		/// When iOS last told which apps there are.
		var read: Date?
		/// The versions there was a notification for.
		var announced: [String: String] = [:]
	}

	/// The ones with updates first.
	@Published private(set) var rows: [Row] = []
	/// Updates that are loading, with their `origin` in the store.
	@Published private var _loading: [String: URL] = [:]
	/// Updates that are signed together once all of them are loaded.
	private var _batch: [(id: String, origin: URL)] = []
	/// Apps that are being deleted right now.
	@Published private(set) var deleting: Set<String> = []

	private var _saved = Saved()
	private var _index = UpdateIndex()
	private var _rebuilding: Task<Void, Never>?
	private var _reading: Task<Void, Error>?
	private var _watching: [String: Task<Void, Never>] = [:]
	private var _icons: [String: UIImage] = [:]
	/// iOS was asked for the icons of these since the app was started.
	private var _askedForIcon: Set<String> = []
	private var _observers: Set<AnyCancellable> = []

	private static let _folder: URL = {
		let folder = URL.applicationSupportDirectory.appendingPathComponent("Installed", isDirectory: true)
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		return folder
	}()
	private let _file = _folder.appendingPathComponent("installed.json")

	private init() {
		if let data = try? Data(contentsOf: _file), let saved = try? JSONDecoder().decode(Saved.self, from: data) { _saved = saved }
		SourcesViewModel.shared.objectWillChange.sink { [weak self] in self?._rebuildSoon() }.store(in: &_observers)
		StoreLibrary.shared.$apps.receive(on: DispatchQueue.main).sink { [weak self] in self?._loaded($0) }.store(in: &_observers)
		DownloadManager.shared.$downloads.debounce(for: 2, scheduler: DispatchQueue.main)
			.sink { [weak self] downloads in self?._forgetStopped(downloads) }.store(in: &_observers)
		// Several updates wait until nothing else is open. A page that just closes would swallow the next one.
		Publishers.Merge3(
			Router.shared.$signing.map { _ in () },
			Router.shared.$updating.map { _ in () },
			NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification).map { _ in () }
		)
		.debounce(for: 1, scheduler: DispatchQueue.main)
		.sink { [weak self] in self?._signBatch() }.store(in: &_observers)
		_rebuild()
	}

	/// For the Mac.
	var apps: [Installation] { _saved.entries.map(\.app) }
	var updates: Int { rows.reduce(0) { $0 + ($1.hasUpdate ? 1 : 0) } }

	private func _changed() {
		do { try JSONEncoder().encode(_saved).write(to: _file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]) } catch {
			print("Could not save the installed apps: \(error.localizedDescription)")
		}
		_rebuild()
		SyncManager.shared.syncSoon()
	}

	// MARK: Installing

	/// iOS has the app and is installing it. This goes on when the page is closed.
	func watch(_ app: AppInfoPresentable) {
		guard let new = _installation(app), _watching[new.id] == nil else { return }
		let icon = AppIcons.image(for: app)
		_watching[new.id] = Task {
			var hasStarted = false
			for second in 0..<900 {
				try? await Task.sleep(nanoseconds: 1_000_000_000)
				if Task.isCancelled { return }
				let progress = UIApplication.installProgress(for: new.id) ?? 0
				if progress > 0 { hasStarted = true } else if hasStarted || second > 30 { break }
			}
			_watching[new.id] = nil
			// Small apps can be done before the first look. Then only the scheme tells.
			if hasStarted || (_saved.entries.allSatisfy { $0.app.id != new.id } && _isThere(new) == true) { _add(new, icon) }
		}
	}

	/// The app is installed.
	func installed(_ app: AppInfoPresentable) {
		guard let new = _installation(app) else { return }
		_watching.removeValue(forKey: new.id)?.cancel()
		_add(new, AppIcons.image(for: app))
	}

	private func _installation(_ app: AppInfoPresentable) -> Installation? {
		guard let id = app.identifier, id != Bundle.main.bundleIdentifier else { return nil }
		return Installation(id: id, name: app.name ?? id, version: app.version ?? "", date: Date(), mark: AppMark.of(app) ?? .init())
	}

	private func _add(_ app: Installation, _ icon: UIImage?) {
		var app = app
		app.date = Date()
		let old = _saved.entries.firstIndex { $0.app.id == app.id }
		if let old { app.choice = _saved.entries[old].app.choice }
		let entry = Entry(app: app)
		if let old { _saved.entries[old] = entry } else { _saved.entries.append(entry) }
		if let data = icon?.pngData() { try? data.write(to: _iconFile(app.id)) }
		_icons[app.id] = icon
		_changed()
		Task {
			// iOS needs a moment until it knows the scheme.
			for seconds in [1, 5, 20] as [UInt64] {
				try? await Task.sleep(nanoseconds: seconds * 1_000_000_000)
				check()
			}
		}
	}

	// MARK: Deleted apps

	/// Nil if nobody knows.
	private func _isThere(_ app: Installation) -> Bool? {
		guard let slot = app.mark.slot, Slots.all.contains(slot), let url = URL(string: Slots.scheme(slot) + "://") else { return nil }
		return UIApplication.shared.canOpenURL(url)
	}

	/// Looks for apps that were deleted.
	func check() {
		var entries = _saved.entries
		let shared = Dictionary(entries.compactMap { $0.app.mark.slot }.map { ($0, 1) }, uniquingKeysWith: +)
		for index in entries.indices {
			// Two apps can have the same scheme if both devices signed one at the same time.
			if _isThere(entries[index].app) == true, shared[entries[index].app.mark.slot ?? -1] == 1 { entries[index].isVerified = true }
		}
		entries.removeAll { $0.isVerified && _isThere($0.app) == false }
		guard entries.map(\.app) != apps || entries.map(\.isVerified) != _saved.entries.map(\.isVerified) else { return }
		_saved.entries = entries
		_changed()
	}

	/// Whether Sign notices by itself when the app is deleted.
	func isVerified(_ id: String) -> Bool { _saved.entries.contains { $0.app.id == id && $0.isVerified } }

	func remove(_ id: String) {
		_saved.entries.removeAll { $0.app.id == id }
		_changed()
	}

	// MARK: Asking iOS

	/// Reads the list like a computer, if that is turned on. Not too often, because the VPN has to start for it.
	func readSometimes() async {
		let needsIcons = rows.contains { $0.match?.app.iconURL == nil && !_hasIcon($0.id) && !_askedForIcon.contains($0.id) }
		guard
			DeviceAccess.shared.isReady,
			needsIcons || (_saved.read ?? .distantPast).timeIntervalSinceNow < -30 * 60
		else {
			return
		}
		try? await read(isAutomatic: true)
	}

	func read(isAutomatic: Bool = false) async throws {
		if let _reading { return try await _reading.value }
		let reading = Task {
			defer { _reading = nil }
			let start = Date(), listed = Set(apps.map(\.id)), known = listed.filter(_hasIcon)
			try await DeviceAccess.shared.perform(isAutomatic: isAutomatic) { link, job in
				let found = try link.apps()
				// There are always some. An empty list must not look as if all were deleted.
				guard !found.isEmpty else { return }
				let (shown, present) = Self._sort(found, listed: listed, date: start)
				DispatchQueue.main.async {
					self._saved.read = start
					self.apply(Sighting(date: start, apps: shown, present: present, listed: self.apps))
				}
				// The list is there without them, so a problem here does not matter.
				let missing = shown.map(\.id).filter { !known.contains($0) }
				try? link.icons(of: missing, job: job) { id, data in
					DispatchQueue.main.async { self._keepIcon(data, of: id) }
				}
				DispatchQueue.main.async { self._askedForIcon.formUnion(missing) }
			}
		}
		_reading = reading
		try await reading.value
	}

	/// The apps worth showing, which are those that are not from Apple, and the IDs of all.
	private nonisolated static func _sort(
		_ found: [[String: Any]], listed: Set<String>, date: Date
	) -> (shown: [Installation], present: Set<String>) {
		var shown: [Installation] = [], present: Set<String> = []
		for info in found {
			guard let id = info["CFBundleIdentifier"] as? String else { continue }
			present.insert(id)
			let mark = AppMark(info), signer = info["SignerIdentity"] as? String ?? ""
			let isFromApple = signer.isEmpty || signer.hasPrefix("Apple iPhone OS") || signer.hasPrefix("TestFlight")
			guard mark != nil || listed.contains(id) || !isFromApple else { continue }
			let name = info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? id
			let version = info["CFBundleShortVersionString"] as? String ?? info["CFBundleVersion"] as? String ?? ""
			shown.append(Installation(id: id, name: name, version: version, date: date, mark: mark ?? .init()))
		}
		return (shown, present)
	}

	// MARK: Details

	private func _detailsFile(_ id: String) -> URL { Self._folder.appendingPathComponent(id + ".details") }

	/// The newest signed app in the library with this bundle ID.
	func signedCopy(of id: String) -> Signed? {
		let request = Signed.fetchRequest()
		request.predicate = NSPredicate(format: "identifier == %@", id)
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Signed.date, ascending: false)]
		request.fetchLimit = 1
		return try? Storage.shared.context.fetch(request).first
	}

	/// What is known without asking iOS: its last answer, or the copy in the library if it is the same version.
	func details(of app: Installation) -> AppDetails? {
		if
			let data = try? Data(contentsOf: _detailsFile(app.id)),
			let details = try? PropertyListDecoder().decode(AppDetails.self, from: data),
			details.version == nil || details.version == app.version
		{
			return details
		}
		guard
			let copy = signedCopy(of: app.id), copy.version == app.version,
			let folder = Storage.shared.getAppDirectory(for: copy)
		else {
			return nil
		}
		return AppDetails(folder: folder)
	}

	/// Asks iOS for everything about an app. `found` already gets it without the size, which can take half a minute.
	func readDetails(of id: String, isAutomatic: Bool, found: @escaping (AppDetails) -> Void) async throws -> AppDetails {
		let details = try await DeviceAccess.shared.perform(isAutomatic: isAutomatic) { link, job in
			guard let info = try link.app(id) else { throw DeviceError(.localized("The app is not installed anymore.")) }
			job.extend(30)
			let profiles = (try? link.profiles()) ?? []
			let first = AppDetails(info: info, profiles: profiles, appSize: nil, dataSize: nil)
			DispatchQueue.main.async { found(first) }
			job.extend(120)
			let size = try? link.size(of: id)
			return AppDetails(info: info, profiles: profiles, appSize: size?.app, dataSize: size?.data)
		}
		try? PropertyListEncoder().encode(details).write(to: _detailsFile(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
		return details
	}

	/// Deletes an app from this device, with all its data.
	func uninstall(_ id: String) async throws {
		try await DeviceAccess.shared.uninstall(id)
		remove(id)
	}

	/// Deletes several apps over one connection. Returns the problems, by ID.
	func uninstall(_ ids: [String]) async -> [String: Error] {
		deleting.formUnion(ids)
		defer { deleting.subtract(ids) }
		do {
			return try await DeviceAccess.shared.perform(limit: 60) { link, job in
				var problems: [String: Error] = [:]
				for id in ids {
					if job.isCancelled { break }
					job.extend(60)
					do {
						try link.uninstall(id)
						// At once, in case a later one hangs.
						DispatchQueue.main.async { self.remove(id) }
					} catch { problems[id] = error }
				}
				return problems
			}
		} catch {
			// Those that are still listed were not deleted.
			let left = Set(apps.map(\.id))
			return Dictionary(uniqueKeysWithValues: ids.filter(left.contains).map { ($0, error) })
		}
	}

	/// Takes over what the Mac found on this device.
	func apply(_ sighting: Sighting) {
		guard sighting.date > _saved.sighting ?? .distantPast else { return }
		_saved.sighting = sighting.date
		let gone = Set(sighting.gone)
		_saved.entries.removeAll { entry in
			gone.contains(entry.app.id) && entry.app.date < sighting.date && !(entry.isVerified && _isThere(entry.app) == true)
		}
		for var new in sighting.apps where new.id != Bundle.main.bundleIdentifier {
			new.date = sighting.date
			guard let index = _saved.entries.firstIndex(where: { $0.app.id == new.id }) else {
				// It can be deleted since the Mac looked.
				if _isThere(new) != false { _saved.entries.append(Entry(app: new)) }
				continue
			}
			let old = _saved.entries[index].app
			guard old.date < sighting.date, old.version != new.version || (old.mark.source == nil && new.mark.source != nil) else { continue }
			new.choice = old.choice
			new.mark.id = new.mark.id ?? old.mark.id
			new.mark.name = new.mark.name ?? old.mark.name
			new.mark.source = new.mark.source ?? old.mark.source
			new.mark.team = new.mark.team ?? old.mark.team
			new.mark.slot = new.mark.slot ?? old.mark.slot
			_saved.entries[index] = Entry(app: new)
		}
		_changed()
		check()
	}

	/// Another Mac starts from the beginning.
	func forgetSighting() {
		_saved.sighting = nil
		_changed()
	}

	func reset() {
		_watching.values.forEach { $0.cancel() }
		(_saved, _loading, _watching, _icons, _askedForIcon) = (Saved(), [:], [:], [:], [])
		_batch = []
		for file in (try? FileManager.default.contentsOfDirectory(at: Self._folder, includingPropertiesForKeys: nil)) ?? [] {
			try? FileManager.default.removeItem(at: file)
		}
		_rebuild()
	}

	// MARK: Signing

	/// The number of the URL scheme for an app that is being signed. It keeps the one it has.
	func slot(for id: String) -> Int? {
		if let slot = _saved.entries.first(where: { $0.app.id == id })?.app.mark.slot, Slots.all.contains(slot) { return slot }
		var used = Set(_saved.entries.compactMap(\.app.mark.slot))
		// Signed apps can be installed any time.
		for app in (try? Storage.shared.context.fetch(Signed.fetchRequest())) ?? [] {
			guard let slot = AppMark.of(app)?.slot else { continue }
			if app.identifier == id, Slots.all.contains(slot) { return slot }
			used.insert(slot)
		}
		return Slots.free(used, for: .phone)
	}

	private func _recipeFile(_ id: String) -> URL { Self._folder.appendingPathComponent(id + ".recipe") }
	private func _iconFile(_ id: String) -> URL { Self._folder.appendingPathComponent(id + ".png") }

	func remember(_ recipe: Recipe, for id: String) {
		try? JSONEncoder().encode(recipe).write(to: _recipeFile(id), options: .atomic)
	}

	/// The next update asks how to sign.
	func forgetRecipe(for id: String) {
		try? FileManager.default.removeItem(at: _recipeFile(id))
		objectWillChange.send()
	}

	func recipe(for id: String) -> Recipe? {
		(try? Data(contentsOf: _recipeFile(id))).flatMap { try? JSONDecoder().decode(Recipe.self, from: $0) }
	}

	private func _hasIcon(_ id: String) -> Bool {
		_icons[id] != nil || FileManager.default.fileExists(atPath: _iconFile(id).path)
	}

	private func _keepIcon(_ data: Data, of id: String) {
		guard let icon = UIImage(data: data) else { return }
		try? data.write(to: _iconFile(id), options: .atomic)
		objectWillChange.send()
		_icons[id] = icon
	}

	/// Apps the Mac installed can still be in the library.
	private func _findIcons() {
		let missing = Set(apps.map(\.id).filter { !_hasIcon($0) })
		guard !missing.isEmpty else { return }
		for app in (try? Storage.shared.context.fetch(Signed.fetchRequest())) ?? [] {
			guard let id = app.identifier, missing.contains(id), let data = AppIcons.image(for: app)?.pngData() else { continue }
			_keepIcon(data, of: id)
		}
	}

	func icon(of id: String) -> UIImage? {
		if let icon = _icons[id] { return icon }
		let icon = UIImage(contentsOfFile: _iconFile(id).path)
		_icons[id] = icon
		return icon
	}

	// MARK: Updates

	/// The bundle ID in the store. The protection against PPQ adds something to it.
	private func _originalID(_ app: Installation) -> String {
		if let id = app.mark.id { return id }
		let suffix = "." + OptionsManager.shared.options.ppqString
		return app.id.hasSuffix(suffix) ? String(app.id.dropLast(suffix.count)) : app.id
	}

	/// Sources that have the app, to choose one for updates.
	func sources(of app: Installation) -> [(url: URL, name: String)] {
		_index.sources(of: _originalID(app)).map { ($0, _name(of: $0)) }
	}

	/// `source` is a `sourceID`, empty for no updates, or nil for the one the app comes from.
	func choose(_ source: String?, for id: String) {
		guard let index = _saved.entries.firstIndex(where: { $0.app.id == id }) else { return }
		_saved.entries[index].app.choice = source
		_changed()
	}

	private func _name(of source: URL) -> String {
		SourcesViewModel.shared.store.repositories[source]?.name ?? source.host ?? source.absoluteString
	}

	/// Sources arrive one after the other.
	private func _rebuildSoon() {
		_rebuilding?.cancel()
		_rebuilding = Task {
			try? await Task.sleep(nanoseconds: 300_000_000)
			if !Task.isCancelled { _rebuild() }
		}
	}

	private func _rebuild() {
		_findIcons()
		let sources = Storage.shared.getSources().compactMap(\.sourceURL)
		let repositories = SourcesViewModel.shared.store.repositories
		_index = UpdateIndex(sources.compactMap { url in repositories[url].map { (url, $0) } }, ids: Set(apps.map(_originalID)))
		rows = apps.map { app in
			let source = app.choice?.isEmpty == false ? app.choice : app.mark.source
			let match = _index.find(_originalID(app), name: app.mark.name, version: app.mark.version ?? app.version, source: source)
			return Row(app: app, match: match, source: match.map { _name(of: $0.source) })
		}
		.sorted { a, b in
			a.hasUpdate != b.hasUpdate ? a.hasUpdate : a.app.name.localizedStandardCompare(b.app.name) == .orderedAscending
		}
	}

	/// Loads the new version, then signs it like the old one.
	func update(_ row: Row) {
		guard let match = row.match, let origin = match.app.origin() else { return }
		if let app = StoreLibrary.shared.apps[origin] { return _sign(app, for: row.app) }
		_loading[row.id] = origin
		DownloadManager.shared.startDownload(match.app)
	}

	/// Loads several new versions, then signs all of them on one page.
	func update(_ rows: [Row]) {
		let rows = rows.filter { row in !_batch.contains { $0.id == row.id } }
		if rows.count == 1, _batch.isEmpty { return update(rows[0]) }
		for row in rows {
			guard let match = row.match, let origin = match.app.origin() else { continue }
			if StoreLibrary.shared.apps[origin] == nil {
				guard match.app.downloadURL(of: nil) != nil else { continue }
				_loading[row.id] = origin
				DownloadManager.shared.startDownload(match.app)
			}
			_batch.append((row.id, origin))
		}
		_signBatch()
	}

	var isUpdatingSeveral: Bool { !_batch.isEmpty || Router.shared.updating != nil }

	/// Those that could not be loaded are left out.
	private func _signBatch() {
		guard
			!_batch.isEmpty, !_batch.contains(where: { _loading[$0.id] != nil }),
			UIApplication.shared.applicationState == .active, Router.shared.signing == nil, Router.shared.updating == nil
		else {
			return
		}
		let updates = _batch.compactMap { item -> AppUpdates.Item? in
			guard let app = StoreLibrary.shared.apps[item.origin], let row = rows.first(where: { $0.id == item.id }) else { return nil }
			return .init(app: app, installed: row.app)
		}
		_batch = []
		if updates.count == 1 {
			Router.shared.signing = AnyApp(base: updates[0].app, signAndInstall: true, update: updates[0].installed)
		} else if !updates.isEmpty {
			Router.shared.updating = AppUpdates(items: updates)
		}
	}

	private func _loaded(_ found: [URL: Imported]) {
		for (id, origin) in _loading {
			guard let app = found[origin] else { continue }
			_loading[id] = nil
			if _batch.contains(where: { $0.id == id }) { continue }
			// Otherwise the button in the list goes on from there.
			guard UIApplication.shared.applicationState == .active, Router.shared.signing == nil, Router.shared.updating == nil else { continue }
			if let row = rows.first(where: { $0.id == id }) { _sign(app, for: row.app) }
		}
		_signBatch()
	}

	private func _forgetStopped(_ downloads: [Download]) {
		let running = Set(downloads.compactMap(\.origin))
		let left = _loading.filter { running.contains($0.value) }
		if left.count != _loading.count { _loading = left }
		_signBatch()
	}

	private func _sign(_ app: Imported, for installed: Installation) {
		Router.shared.signing = AnyApp(base: app, signAndInstall: true, update: installed)
	}

	/// Tells about updates that were found while the app was closed.
	func announceUpdates() {
		_rebuild()
		guard OptionsManager.shared.options.notifications else { return }
		let new = rows.filter { $0.hasUpdate && _saved.announced[$0.id] != $0.match?.app.currentVersion }
		guard !new.isEmpty else { return }
		for row in new { _saved.announced[row.id] = row.match?.app.currentVersion }
		_changed()
		let content = UNMutableNotificationContent()
		content.title = new.count == 1 ? .localized("Update Available") : .localized("%lld Updates Available", arguments: new.count)
		content.body = new.map(\.app.name).formatted(.list(type: .and))
		content.sound = .default
		UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "updates", content: content, trigger: nil))
	}
}

// MARK: - Mark

extension AppMark {
	/// The file next to an app that was not signed yet. In the app itself it would break the signature.
	private static let _file = "mark.json"

	/// What Sign knows about an app in the library.
	static func of(_ app: AppInfoPresentable) -> AppMark? {
		if let copy = app as? InstallCopy { return copy.mark }
		if
			!app.isSigned,
			let file = Storage.shared.getUuidDirectory(for: app)?.appendingPathComponent(_file),
			let mark = try? JSONDecoder().decode(AppMark.self, from: Data(contentsOf: file))
		{
			return mark
		}
		guard
			let folder = Storage.shared.getAppDirectory(for: app),
			let info = NSDictionary(contentsOf: folder.appendingPathComponent("Info.plist")) as? [String: Any]
		else {
			return nil
		}
		return AppMark(info)
	}

	/// The one in an Info.plist.
	init?(_ info: [String: Any]) {
		guard
			let values = info[Self.key] as? [String: Any],
			let data = try? PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0),
			let mark = try? PropertyListDecoder().decode(AppMark.self, from: data)
		else {
			return nil
		}
		self = mark
	}

	func save(in folder: URL) {
		try? JSONEncoder().encode(self).write(to: folder.appendingPathComponent(Self._file))
	}

	/// Writes it into the Info.plist of an app, with the URL scheme that tells whether the app is installed.
	func write(to info: NSMutableDictionary) {
		guard
			let data = try? PropertyListEncoder().encode(self),
			let values = try? PropertyListSerialization.propertyList(from: data, format: nil)
		else {
			return
		}
		info[Self.key] = values
		var types = (info["CFBundleURLTypes"] as? [[String: Any]] ?? []).filter { $0["CFBundleURLName"] as? String != Self.key }
		if let slot {
			types.append(["CFBundleURLName": Self.key, "CFBundleTypeRole": "None", "CFBundleURLSchemes": [Slots.scheme(slot)]])
		}
		info["CFBundleURLTypes"] = types
	}
}
