//
//  AppFilesView.swift
//  Sign
//

import IDeviceSwift
import NimbleExtensions
import NimbleViews
import QuickLook
import SignSync
import SwiftUI

/// Keeps the connection to iOS while its pages are open, but not while Sign is in the background.
@MainActor
final class DeviceSession: ObservableObject {
	private final class Hold {
		init() { MainActor.assumeIsolated { DeviceAccess.shared.hold() } }
		deinit { Task { @MainActor in DeviceAccess.shared.release() } }
	}

	private var _hold: Hold? = Hold()
	private var _observers: [NSObjectProtocol] = []

	init() {
		// Copies from the last time.
		let folder = FileManager.default.temporaryDirectory
		for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
		where file.lastPathComponent.hasPrefix("AppFiles-") {
			try? FileManager.default.removeItem(at: file)
		}
		let center = NotificationCenter.default
		_observers = [
			center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { self?._hold = nil }
			},
			center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
				MainActor.assumeIsolated { if let self, self._hold == nil { self._hold = Hold() } }
			}
		]
	}

	deinit { _observers.forEach(NotificationCenter.default.removeObserver) }
}

// MARK: - View
/// The data of an installed app: look at files, save them, add new ones and delete them.
struct AppFilesView: View {
	let app: Installation
	/// All data, or only the documents the app shares.
	let isEverything: Bool
	@StateObject private var _session = DeviceSession()

	var body: some View {
		AppFolderView(app: app, isEverything: isEverything, path: isEverything ? "/" : "/Documents", title: .localized("Files"))
			.environmentObject(_session)
	}
}

private struct AppFolderView: View {
	let app: Installation
	let isEverything: Bool
	let path: String
	let title: String

	@State private var _files: [DeviceFile]?
	@State private var _problem: String?
	/// What Sign is doing right now.
	@State private var _work: String?
	@State private var _task: Task<Void, Never>?
	@State private var _preview: URL?
	@State private var _isImporting = false
	@State private var _deleting: DeviceFile?

	var body: some View {
		List {
			ForEach(_files ?? []) { file in
				_row(file)
					.swipeActions {
						if _canChange { DeleteButton { _deleting = file } }
						Button(.localized("Share"), systemImage: "square.and.arrow.up") { _share([file]) }
					}
					.contextMenu {
						Group {
							Button(.localized("Share"), systemImage: "square.and.arrow.up") { _share([file]) }
							if _canChange { DeleteButton { _deleting = file } }
						}
						.tint(.primary)
					}
			}
		}
		.overlay { _state }
		.overlay(alignment: .bottom) { _progress }
		.animation(.smooth, value: _work)
		.refreshable { await _load(again: true) }
		.task { if _files == nil { await _load() } }
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			BarItem(placement: .topBarTrailing) {
				Menu {
					if _canChange {
						Button(.localized("Add Files…"), systemImage: "plus") { _isImporting = true }
					}
					Button(
						path == "/" ? .localized("Save a Copy of All Data") : .localized("Share Folder"),
						systemImage: "square.and.arrow.up"
					) {
						_share(path == "/" ? _backup : _files ?? [])
					}
				} label: {
					Label(.localized("More"), systemImage: "ellipsis")
				}
				.disabled(_files == nil || _work != nil)
			}
		}
		.quickLookPreview($_preview)
		.sheet(isPresented: $_isImporting) {
			FileImporterRepresentableView(allowedContentTypes: [.item], allowsMultipleSelection: true, onDocumentsPicked: _askToAdd)
				.ignoresSafeArea()
		}
		.alert(
			String.localized("Delete “%@”?", arguments: _deleting?.name ?? ""),
			isPresented: Binding(presence: $_deleting),
			presenting: _deleting
		) { file in
			Button(.localized("Delete"), role: .destructive) { _delete(file) }
			Button(.localized("Cancel"), role: .cancel) {}
		} message: { _ in
			Text(verbatim: .localized("“%@” may lose data or stop working. Close the app first.", arguments: app.name))
		}
		.onDisappear { if _preview == nil { _task?.cancel() } }
	}

	/// The folders at the top belong to iOS.
	private var _canChange: Bool { path != "/" }
	/// The rest is only temporary, or not readable.
	private var _backup: [DeviceFile] { (_files ?? []).filter { ["Documents", "Library"].contains($0.name) } }

	@ViewBuilder
	private func _row(_ file: DeviceFile) -> some View {
		if file.isFolder {
			NavigationLink {
				AppFolderView(app: app, isEverything: isEverything, path: file.path, title: file.name)
			} label: {
				Label(file.name, systemImage: "folder.fill")
			}
		} else {
			Button { _open(file) } label: {
				Label {
					VStack(alignment: .leading, spacing: 2) {
						Text(verbatim: file.name).foregroundStyle(Color.primary).lineLimit(2)
						Text(verbatim: [
							file.size.formattedSize, file.modified?.formatted(date: .abbreviated, time: .shortened) ?? ""
						].dotted)
						.font(.subheadline)
						.foregroundStyle(Color.secondary)
					}
				} icon: {
					Image(systemName: "doc")
				}
			}
			.disabled(_work != nil)
		}
	}

	@ViewBuilder
	private var _state: some View {
		if let _problem, _files == nil {
			EmptyState(title: .localized("Could Not Open the Files"), symbol: "folder.badge.questionmark", text: _problem) {
				Button(.localized("Try Again")) { Task { await _load(again: true) } }.prominent()
			}
		} else if _files == nil {
			ProgressView()
		} else if _files?.isEmpty == true {
			EmptyState(title: .localized("No Files"), symbol: "folder", text: .localized("This folder is empty."))
		}
	}

	@ViewBuilder
	private var _progress: some View {
		if let _work {
			HStack(spacing: 10) {
				ProgressView()
				Text(verbatim: _work).font(.subheadline).lineLimit(1).monospacedDigit()
				Button(.localized("Cancel")) { _task?.cancel() }.font(.subheadline.weight(.semibold))
			}
			.padding(.horizontal, 18)
			.padding(.vertical, 12)
			.floatingCapsule()
			.padding(16)
			.transition(.move(edge: .bottom).combined(with: .opacity))
		}
	}
}

// MARK: - Extension: Actions
extension AppFolderView {
	private func _perform<T>(_ work: @escaping (DeviceLink.Files, DeviceJob) throws -> T) async throws -> T {
		let (id, all) = (app.id, isEverything)
		return try await DeviceAccess.shared.perform(limit: 60) { link, job in
			try link.files(of: id, all: all) { try work($0, job) }
		}
	}

	private func _load(again: Bool = false) async {
		if again, _problem != nil { DeviceAccess.shared.reconnect() }
		_problem = nil
		let path = path
		// Pulling down ends its own task when the page is drawn again.
		await Task {
			do {
				let files = try await _perform { files, _ in try files.list(path) }
				_files = files.sorted {
					$0.isFolder != $1.isFolder ? $0.isFolder : $0.name.localizedStandardCompare($1.name) == .orderedAscending
				}
			} catch {
				_problem = DeviceAccess.explain(error)
				if _files != nil { _show(error) }
			}
		}.value
	}

	private func _show(_ error: Error) {
		if error is CancellationError { return }
		UIAlertController.showAlertWithOk(title: .localized("Files"), message: DeviceAccess.explain(error))
	}

	/// Does something that takes a moment and can be cancelled.
	private func _run(_ title: String, _ work: @escaping () async throws -> Void) {
		guard _work == nil else { return }
		_work = title
		_task = Task {
			do { try await work() } catch { if !Task.isCancelled { _show(error) } }
			_work = nil
		}
	}

	private nonisolated static func _folder() throws -> URL {
		let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppFiles-" + UUID().uuidString, isDirectory: true)
		try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
		return folder
	}

	private func _open(_ file: DeviceFile) {
		_run(.localized("Loading…")) {
			let (target, _) = try await _download([file])
			_preview = target.appendingPathComponent(file.name)
		}
	}

	/// Several files or a folder become a ZIP file.
	private func _share(_ files: [DeviceFile]) {
		guard !files.isEmpty else { return }
		_run(.localized("Loading…")) {
			let (folder, skipped) = try await _download(files)
			var result = folder.appendingPathComponent(files[0].name)
			if files.count > 1 || files[0].isFolder {
				let name = files.count > 1 ? [app.name, path == "/" ? "" : title].filter { !$0.isEmpty }.joined(separator: " - ") : files[0].name
				let source = files.count > 1 ? folder : result
				result = try await Task.detached { try Self._zip(source, name: name.replacingOccurrences(of: "/", with: "-")) }.value
				try? FileManager.default.removeItem(at: folder)
			}
			try Task.checkCancellation()
			if skipped == 0 {
				UIActivityViewController.show(activityItems: [result])
			} else {
				UIAlertController.showAlertWithOk(
					title: .localized("Not Complete"),
					message: .localized("iOS did not allow Sign to read %lld files. They are missing in the copy.", arguments: skipped)
				) {
					UIActivityViewController.show(activityItems: [result])
				}
			}
		}
	}

	private nonisolated static func _zip(_ folder: URL, name: String) throws -> URL {
		let target = try _folder().appendingPathComponent(name + ".zip")
		var problem: NSError?, result: Result<Void, Error> = .success(())
		// The system packs folders that are going to be uploaded.
		NSFileCoordinator().coordinate(readingItemAt: folder, options: .forUploading, error: &problem) { packed in
			result = Result { try FileManager.default.moveItem(at: packed, to: target) }
		}
		if let problem { throw problem }
		try result.get()
		return target
	}

	/// Returns the folder with the files, and how many could not be read.
	private func _download(_ files: [DeviceFile]) async throws -> (URL, Int) {
		let target = try Self._folder()
		do {
			let skipped = try await _perform { link, job in
				var loaded: Int64 = 0, shown = Date.distantPast, skipped = 0
				func load(_ file: DeviceFile, into folder: URL) throws {
					if job.isCancelled { throw CancellationError() }
					job.extend(60)
					let place = folder.appendingPathComponent(file.name, isDirectory: file.isFolder)
					do {
						if file.isFolder {
							try FileManager.default.createDirectory(at: place, withIntermediateDirectories: true)
							for child in try link.list(file.path) { try load(child, into: place) }
						} else {
							try link.read(file.path, to: place, job: job) { count in
								loaded += Int64(count)
								guard shown.timeIntervalSinceNow < -0.2 else { return }
								shown = Date()
								let text = loaded.formattedSize
								DispatchQueue.main.async { if _work != nil { _work = text } }
							}
						}
					} catch let error as DeviceError {
						// One that was asked for, instead of one of many in a folder.
						if files.count == 1, files[0] == file { throw error }
						try? FileManager.default.removeItem(at: place)
						skipped += 1
					}
				}
				for file in files { try load(file, into: target) }
				return skipped
			}
			return (target, skipped)
		} catch {
			try? FileManager.default.removeItem(at: target)
			throw error
		}
	}

	private func _askToAdd(_ urls: [URL]) {
		let old = Set((_files ?? []).map(\.name)), replaced = urls.map(\.lastPathComponent).filter(old.contains)
		guard !replaced.isEmpty else { return _add(urls) }
		// The page to choose files is still closing.
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
			UIAlertController.showAlertWithCancel(
				title: .localized("Replace Files?"),
				message: .localized("These files are already there: %@", arguments: replaced.formatted(.list(type: .and))),
				actions: [UIAlertAction(title: .localized("Replace"), style: .destructive) { _ in _add(urls) }]
			)
		}
	}

	private func _add(_ urls: [URL]) {
		let path = path
		_run(.localized("Copying…")) {
			try await _perform { files, job in
				for url in urls {
					try files.write(url, to: (path as NSString).appendingPathComponent(url.lastPathComponent), job: job)
				}
			}
			await _load()
		}
	}

	private func _delete(_ file: DeviceFile) {
		_run(.localized("Deleting…")) {
			try await _perform { files, _ in try files.delete(file) }
			await _load()
		}
	}
}
