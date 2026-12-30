//
//  SourcesViewModel.swift
//  Feather
//
//  Created by samara on 30.04.2025.
//

import Foundation
import AltSourceKit
import SignSync

// MARK: - Class
/// The apps of all sources. They stay on the disk and are updated while the app is open.
@MainActor
final class SourcesViewModel: ObservableObject {
	static let shared = SourcesViewModel()
	/// For updates while the app is closed. Also in the Info.plist.
	nonisolated static let backgroundTask = "local.sign.ios.refresh"

	/// Not in the caches folder, because iOS empties that when it needs space.
	let store: RepositoryStore = {
		var folder = URL.applicationSupportDirectory.appendingPathComponent("Store", isDirectory: true)
		try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		var values = URLResourceValues()
		values.isExcludedFromBackup = true
		try? folder.setResourceValues(values)
		return RepositoryStore(folder: folder)
	}()

	private var _all: [URL] { Storage.shared.getSources().compactMap(\.sourceURL) }

	private init() {
		store.onChange = { [weak self] in self?.objectWillChange.send() }
	}

	/// The app is on the screen. Loads the apps before someone opens the store, and keeps them up to date.
	func activate() {
		store.keep(only: _all)
		store.keepUpdated { [weak self] in self?._all ?? [] }
		Task { await store.load(_all) }
	}

	/// Asks all servers now.
	func refresh() async { await store.refresh(_all) }

	/// What to remember about an app from the store.
	func mark(for app: ASRepository.App, version: ASRepository.App.Version? = nil) -> AppMark {
		let source = store.repositories.first { $0.value.apps.contains { $0.key == app.key && $0 == app } }?.key
		return AppMark(id: app.id, name: app.currentName, version: version?.version ?? app.currentVersion, source: source?.sourceID)
	}

	/// iOS gives the app a moment in the background.
	func updateInBackground() async {
		await withTaskCancellationHandler {
			await store.load(_all)
			InstalledApps.shared.check()
			InstalledApps.shared.announceUpdates()
		} onCancel: {
			Task { @MainActor in self.store.stop() }
		}
	}
}
