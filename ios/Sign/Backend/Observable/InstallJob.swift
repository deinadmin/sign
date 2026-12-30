//
//  InstallJob.swift
//  Sign
//

import Combine
import IDeviceSwift
import NimbleExtensions
import SignSync
import UIKit

/// What an installation needs to know about an app. The app can be deleted from the library in the meantime.
struct InstallCopy: AppInfoPresentable {
	let name, version, identifier, icon, uuid: String?
	let date: Date?
	let isSigned: Bool
	let mark: AppMark?
	let image: UIImage?

	init(_ app: AppInfoPresentable) {
		(name, version, identifier, icon, uuid) = (app.name, app.version, app.identifier, app.icon, app.uuid)
		(date, isSigned) = (app.date, app.isSigned)
		(mark, image) = (AppMark.of(app), AppIcons.image(for: app))
	}
}

/// Installs or exports one app. An installation goes on when its page is closed.
@MainActor
final class InstallJob: ObservableObject, Identifiable {
	/// Keeps the jobs alive that no page shows.
	private static var _running: [InstallJob] = []

	let app: InstallCopy
	let isSharing: Bool
	let viewModel: InstallerStatusViewModel
	@Published private(set) var isRunning = false
	/// Closes the page that only shows this job.
	var close: (() -> Void)?

	private let _installer: ServerInstaller
	private let _prompt = InstallPrompt()
	private let _audio = BackgroundAudioManager.User.install(UUID())
	private var _pages = 0
	private var _work: Task<Void, Never>?
	private var _polling: Task<Void, Never>?
	/// Ends the job if nothing happens anymore.
	private var _ending: Task<Void, Never>?
	private var _observers: Set<AnyCancellable> = []

	/// iOS cannot be stopped once it has the app.
	var canCancel: Bool {
		if case .installing = viewModel.status { return false }
		return isRunning
	}

	/// The one that already installs this app, or a new one.
	static func of(_ app: AppInfoPresentable, isSharing: Bool = false) -> InstallJob {
		_running.first {
			$0.app.uuid != nil && $0.app.uuid == app.uuid && $0.app.isSigned == app.isSigned && $0.isSharing == isSharing
		} ?? InstallJob(app, isSharing: isSharing)
	}

	private init(_ app: AppInfoPresentable, isSharing: Bool) {
		self.app = InstallCopy(app)
		self.isSharing = isSharing
		viewModel = InstallerStatusViewModel(isIdevice: DeviceAccess.shared.isReady)
		_installer = try! ServerInstaller(app: self.app, viewModel: viewModel)
		viewModel.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }.store(in: &_observers)
		viewModel.$status.dropFirst().sink { [weak self] in self?._changed(to: $0) }.store(in: &_observers)
	}

	// MARK: - Pages

	/// A page shows this job. The first one starts it.
	func appear() {
		_pages += 1
		if _work == nil {
			_start()
		} else if isRunning, case .ready = viewModel.status, !_prompt.isAsking {
			// The question was declined, and the user wants the app after all.
			_prompt.ask(_installer)
		}
	}

	func disappear() {
		_pages -= 1
		guard _pages == 0 else { return }
		close = nil
		// Nobody is there anymore to get the file.
		if isSharing { cancel() }
	}

	func cancel() {
		guard isRunning, canCancel else { return }
		_work?.cancel()
		_end()
	}

	// MARK: - Work

	private func _start() {
		isRunning = true
		Self._running.append(self)
		BackgroundAudioManager.shared.start(for: _audio)
		_work = Task {
			do { try await _run() } catch {
				if Task.isCancelled || error is CancellationError { return _end() }
				_fail(error.localizedDescription, isServer: false)
			}
		}
	}

	private func _run() async throws {
		guard isSharing || app.identifier != Bundle.main.bundleIdentifier || DeviceAccess.shared.isReady else {
			return _fail(
				.localized("Sign can only update itself when “Install Without Asking” is on in Settings → Installation. You can also update it with your Mac."),
				isServer: false
			)
		}
		let handler = ArchiveHandler(app: app, viewModel: viewModel)
		try await handler.move()
		let package = try await handler.archive()
		try Task.checkCancellation()

		if isSharing {
			let useShareSheet = UserDefaults.standard.bool(forKey: "sign.useShareSheetForArchiving")
			let file = try await handler.moveToArchive(package, shouldOpen: !useShareSheet)
			_end()
			close?()
			if useShareSheet, let file { UIActivityViewController.show(activityItems: [file]) }
			return
		}
		// Without a question of iOS first. If that does not work, iOS has to ask.
		if try await !DeviceAccess.shared.install(app, package, viewModel) {
			try Task.checkCancellation()
			_installer.packageUrl = package
			viewModel.status = .ready
		}
	}

	private func _changed(to status: InstallerStatusViewModel.InstallerStatus) {
		_ending?.cancel()
		_ending = nil
		switch status {
		case .none:
			break
		case .ready:
			_prompt.ask(_installer)
			_endWithoutAnswer()
		case .sendingManifest:
			if !viewModel.isIDevice { _endWithoutAnswer() }
		case .sendingPayload:
			_prompt.stop()
		case .installing:
			guard !viewModel.isIDevice else { break }
			InstalledApps.shared.watch(app)
			_poll()
		case .completed(let result):
			if case .success = result, !viewModel.isIDevice { InstalledApps.shared.installed(app) }
			_end()
		case .broken(let error):
			// iOS may ask the server for the app again.
			_ending = Task { [weak self] in
				try? await Task.sleep(nanoseconds: 10_000_000_000)
				if !Task.isCancelled, let self, isRunning { _fail(DeviceAccess.explain(error), isServer: true) }
			}
		}
	}

	/// iOS does not tell when the user declines its question. Without a page, nobody could end the job then.
	private func _endWithoutAnswer() {
		_ending = Task { [weak self] in
			var seconds = 0
			while seconds < 60 {
				try? await Task.sleep(nanoseconds: 1_000_000_000)
				guard !Task.isCancelled, let self else { return }
				let isWaiting = _pages > 0 || _prompt.isAsking || UIApplication.shared.applicationState != .active
				seconds = isWaiting ? 0 : seconds + 1
			}
			self?.cancel()
		}
	}

	private func _poll() {
		guard _polling == nil, let id = app.identifier else { return }
		_polling = Task { [weak self] in
			let start = Date()
			var hasStarted = false
			while !Task.isCancelled {
				let progress = UIApplication.installProgress(for: id) ?? 0
				guard let self else { return }
				if progress > 0 {
					hasStarted = true
					viewModel.installProgress = min(1, max(0, (progress - 0.6) / 0.3))
				} else if hasStarted {
					viewModel.installProgress = 1
					viewModel.status = .completed(.success(()))
					return
				}
				// Small apps can be done before the first look. `InstalledApps` finds out whether it is there.
				if Date().timeIntervalSince(start) > (hasStarted ? 900 : 30) { return _end() }
				try? await Task.sleep(nanoseconds: 50_000_000)
			}
		}
	}

	private func _fail(_ text: String, isServer: Bool) {
		let message = DeviceAccess.explain(text)
		viewModel.note = message
		if !isServer { viewModel.status = .broken(NSError(domain: "Sign", code: 0, userInfo: [NSLocalizedDescriptionKey: text])) }
		_end()
		// The page for several apps shows the reason itself.
		guard _pages == 0 || (close != nil && !isServer) else { return }
		let title = _pages == 0 ? app.name : .localized("Install")
		Task {
			guard let page = await InstallPrompt.presenter() else { return }
			UIAlertController.showAlertWithOk(page, title: title, message: message, action: { self.close?() })
		}
	}

	private func _end() {
		_prompt.stop()
		_polling?.cancel()
		_ending?.cancel()
		(_polling, _ending) = (nil, nil)
		guard isRunning else { return }
		isRunning = false
		BackgroundAudioManager.shared.stop(for: _audio)
		// Without a page this also stops the server.
		Self._running.removeAll { $0 === self }
	}
}
