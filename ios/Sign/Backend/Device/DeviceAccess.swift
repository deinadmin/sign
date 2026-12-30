//
//  DeviceAccess.swift
//  Sign
//

import IDeviceSwift
import NimbleExtensions
import OSLog
import UIKit

/// Lets Sign install, update, delete and list apps by itself, like a paired computer would.
///
/// For that it needs a pairing file, which usually comes from the Mac, and a VPN that ends on this device. The VPN is
/// only on while something uses the connection. If several things happen at once, they share it.
@MainActor
final class DeviceAccess: ObservableObject {
	static let shared = DeviceAccess()

	enum Problem: LocalizedError {
		case badFile, noFile, noWiFi, noVPN, vpnDenied, vpnFailed, noAnswer, late

		var errorDescription: String? {
			switch self {
			case .badFile: .localized("This is not a pairing file.")
			case .noFile: .localized("The pairing file is missing.")
			case .noWiFi: .localized("Sign needs Wi‑Fi for this. Connect to a network and try again.")
			case .noVPN: .localized("The certificate of Sign does not allow a VPN.")
			case .vpnDenied: .localized("iOS did not allow the VPN of Sign.")
			case .vpnFailed: .localized("The VPN of Sign could not start.")
			case .noAnswer: .localized("iOS does not answer Sign. Turn on Wi‑Fi and try again.")
			case .late: .localized("iOS took too long to answer.")
			}
		}
	}

	/// The user knows what this does and wants it.
	@Published private(set) var isOn = UserDefaults.standard.bool(forKey: _key)
	@Published private(set) var hasFile = false
	/// Turning it on or testing it.
	@Published private(set) var isChecking = false
	/// Why it did not work the last time.
	@Published private(set) var problem: String?

	var isReady: Bool { isOn && hasFile }
	/// Whether there is a VPN at all, the one of Sign or LocalDevVPN.
	var hasVPN: Bool { Tunnel.id != nil || Self._localDevVPN.map(UIApplication.shared.canOpenURL) == true || Tunnel.hasOtherLoopback }

	private static let _key = "sign.directAccess", _offerKey = "sign.directAccess.offered"
	/// Turns LocalDevVPN on and comes back to Sign.
	private static let _localDevVPN = URL(string: "localdevvpn://enable?scheme=sign")

	/// Tasks and pages that need the connection.
	private var _users = 0
	/// Only the tasks.
	private var _working = 0
	private var _opening: Task<DeviceLink, Error>?
	private var _closing: Task<Void, Never>?
	/// Another VPN stays on.
	private var _startedVPN = false
	private var _time = UIBackgroundTaskIdentifier.invalid

	private init() {
		PairingFile.migrate()
		hasFile = PairingFile.exists
	}

	// MARK: - Settings

	/// Sign was opened.
	func activate() {
		hasFile = PairingFile.exists
		offer()
		guard isOn, _users == 0 else { return }
		Task {
			// iOS can end Sign while the VPN is on, for example to update it.
			await Tunnel.load()
			if _users == 0, _closing == nil { await Tunnel.stop() }
		}
	}

	func save(_ file: Data) throws {
		try PairingFile.save(file)
		(hasFile, problem) = (true, nil)
		UserDefaults.standard.removeObject(forKey: Self._offerKey)
		offer()
	}

	func deleteFile() {
		PairingFile.delete()
		(hasFile, problem) = (false, nil)
	}

	/// Asks once, as soon as everything is there.
	private func offer() {
		guard hasFile, !isOn, hasVPN, !UserDefaults.standard.bool(forKey: Self._offerKey) else { return }
		UserDefaults.standard.set(true, forKey: Self._offerKey)
		Task {
			// A page that just opens or closes cannot show anything.
			try? await Task.sleep(nanoseconds: 1_000_000_000)
			if !isOn { askToTurnOn() }
		}
	}

	/// iOS asks for two permissions, so the user hears first what they are for.
	func askToTurnOn() {
		guard let page = UIApplication.topViewController() else { return }
		var text = String.localized("Sign can install, update and delete apps by itself. You no longer have to confirm it each time.")
		if Tunnel.id != nil {
			text += "\n\n" + .localized("iOS will ask whether Sign may add a VPN and look for devices in the local network. The VPN never leaves this device, and Sign needs both to reach iOS.")
			text += "\n\n" + .localized("The VPN is only on while Sign works. Another VPN is disconnected then.")
		} else {
			text += "\n\n" + .localized("The certificate of Sign does not allow a VPN, so it uses the app LocalDevVPN. iOS will ask whether Sign may look for devices in the local network.")
		}
		UIAlertController.showAlert(
			page,
			title: .localized("Install Without Asking?"),
			message: text,
			actions: [
				UIAlertAction(title: .localized("Not Now"), style: .cancel),
				UIAlertAction(title: .localized("Turn On"), style: .default) { _ in Task { await self.turnOn() } }
			]
		)
	}

	private func turnOn() async {
		_set(true)
		await check()
	}

	func turnOff() {
		_set(false)
		problem = nil
		Task { if _users == 0 { await Tunnel.remove() } }
	}

	private func _set(_ value: Bool) {
		isOn = value
		UserDefaults.standard.set(value, forKey: Self._key)
	}

	/// Tries whether it works.
	func check() async {
		guard !isChecking else { return }
		isChecking = true
		do { try await InstalledApps.shared.read() } catch {
			if case Problem.vpnDenied = error { _set(false) }
		}
		isChecking = false
	}

	func reset() {
		deleteFile()
		turnOff()
	}

	// MARK: - Connection

	/// Runs something that blocks. `limit` is how long it may take without a sign of life. Things that happen without
	/// the user asking for them do not open LocalDevVPN.
	func perform<T>(
		isAutomatic: Bool = false, limit: TimeInterval = 30, _ work: @escaping (DeviceLink, DeviceJob) throws -> T
	) async throws -> T {
		guard hasFile else { throw Problem.noFile }
		// It cannot work then, so the VPN does not even start.
		guard Tunnel.hasWiFi else {
			if !isAutomatic { problem = Problem.noWiFi.localizedDescription }
			throw Problem.noWiFi
		}
		_users += 1
		_working += 1
		if _time == .invalid {
			_time = UIApplication.shared.beginBackgroundTask { [weak self] in MainActor.assumeIsolated { self?._endTime() } }
		}
		defer {
			_working -= 1
			// Without a page that holds the connection, the time is needed until the VPN is off.
			if _working == 0, _users > 1 { _endTime() }
			_leave()
		}
		do {
			let opening = _opening ?? Task { try await _open(isAutomatic) }
			_opening = opening
			let link: DeviceLink
			do { link = try await opening.value } catch {
				// The next one tries again.
				if _opening == opening { _opening = nil }
				throw error
			}
			try Task.checkCancellation()
			let result = try await Self._run(limit) { try work(link, $0) }
			problem = nil
			return result
		} catch {
			if !(error is CancellationError), !Task.isCancelled {
				problem = error.localizedDescription
				Logger.misc.error("Direct access: \(error.localizedDescription)")
			}
			throw error
		}
	}

	/// Keeps the connection between several tasks, for pages that ask again and again.
	func hold() { _users += 1 }
	func release() { _leave() }

	/// The next task connects again. For a held connection that broke.
	func reconnect() { if _working == 0 { _opening = nil } }

	private func _leave() {
		_users -= 1
		if _users == 0 { _close() }
	}

	private func _close() {
		_opening = nil
		let last = _closing
		let closing = Task {
			await last?.value
			// Someone else may need it by now.
			if _users == 0, _startedVPN {
				await Tunnel.stop()
				_startedVPN = false
			}
			if _users == 0 { _endTime() }
		}
		_closing = closing
		Task {
			await closing.value
			if _closing == closing { _closing = nil }
		}
	}

	private func _endTime() {
		UIApplication.shared.endBackgroundTask(_time)
		_time = .invalid
	}

	private func _open(_ isAutomatic: Bool) async throws -> DeviceLink {
		await _closing?.value
		guard let file = PairingFile.load() else { throw Problem.noFile }
		await Tunnel.load()
		if Tunnel.hasOtherLoopback {
			_startedVPN = false
		} else if Tunnel.id != nil {
			// Even if this fails, it could still start later.
			_startedVPN = true
			try await Tunnel.start()
		} else {
			guard !isAutomatic, let url = Self._localDevVPN, await UIApplication.shared.open(url) else { throw Problem.noVPN }
			for _ in 0 ..< 80 where !Tunnel.hasOtherLoopback { try? await Task.sleep(nanoseconds: 250_000_000) }
			guard Tunnel.hasOtherLoopback else { throw Problem.noVPN }
		}

		guard #available(iOS 17.4, *) else {
			return try await _connect(DeviceLink.lockdownPort, file) ?? { throw Problem.noAnswer }()
		}
		var tried: Set<UInt16> = [], failure: Error = Problem.noAnswer
		func connect(_ ports: [UInt16]) async -> DeviceLink? {
			for port in ports where tried.insert(port).inserted {
				do {
					guard let link = try await _connect(port, file) else { continue }
					PairingPort.remember(port)
					return link
				} catch { failure = error }
			}
			return nil
		}
		if let link = await connect(PairingPort.likely) { return link }
		if let link = await connect(await PairingPort().find(within: isChecking ? 15 : 5)) { return link }
		throw failure
	}

	/// Nil if nothing answers there.
	private func _connect(_ port: UInt16, _ file: Data) async throws -> DeviceLink? {
		let host = Tunnel.peer
		return try await Self._run(15) { _ in
			guard DeviceLink.answers(host: host, port: port, within: 3) else { return nil }
			return try DeviceLink(host: host, port: port, pairingFile: file)
		}
	}

	/// Moves blocking work off the main thread, and stops waiting for it when it takes too long.
	private static func _run<T>(_ limit: TimeInterval, _ work: @escaping (DeviceJob) throws -> T) async throws -> T {
		let job = DeviceJob(limit: limit)
		return try await withTaskCancellationHandler {
			try await withCheckedThrowingContinuation { done in
				let once = Once(done)
				DispatchQueue.global(qos: .userInitiated).async { once.finish(Result { try work(job) }) }
				func watch() {
					DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
						if once.isDone { return }
						guard job.isLate else { return watch() }
						job.cancel()
						once.finish(.failure(Problem.late))
					}
				}
				watch()
			}
		} onCancel: {
			job.cancel()
		}
	}

	private final class Once<T>: @unchecked Sendable {
		private var _done: CheckedContinuation<T, Error>?
		private let _lock = NSLock()
		init(_ done: CheckedContinuation<T, Error>) { _done = done }
		var isDone: Bool { _lock.withLock { _done == nil } }
		func finish(_ result: Result<T, Error>) {
			_lock.withLock {
				_done?.resume(with: result)
				_done = nil
			}
		}
	}

	// MARK: - Installing

	/// Installs or updates an app without a question of iOS. Returns false if that did not work and iOS has to ask.
	/// Sign itself can only be updated this way, because it ends then and cannot give the app to iOS.
	func install(_ app: AppInfoPresentable, _ package: URL, _ viewModel: InstallerStatusViewModel) async throws -> Bool {
		let isSign = app.identifier == Bundle.main.bundleIdentifier
		// Without Wi‑Fi iOS asks right away. For Sign itself that is not possible, so it says what is missing.
		guard isReady, isSign || Tunnel.hasWiFi else {
			viewModel.isIDevice = false
			return false
		}
		viewModel.isIDevice = true
		viewModel.status = .sendingManifest
		do {
			try await perform(limit: 60) { link, job in
				try link.install(package, job: job) { step in
					Task { @MainActor in
						// The last reports can arrive after the end.
						guard viewModel.isIDevice, !viewModel.isCompleted else { return }
						switch step {
						case .uploading(let progress):
							if case .sendingPayload = viewModel.status {} else { viewModel.status = .sendingPayload }
							viewModel.uploadProgress = progress
						case .installing(let progress):
							if case .installing = viewModel.status {} else {
								viewModel.status = .installing
								if isSign { UIApplication.shared.suspend() }
							}
							viewModel.installProgress = max(viewModel.installProgress, progress)
						}
					}
				}
			}
			InstalledApps.shared.installed(app)
			viewModel.status = .completed(.success(()))
			return true
		} catch {
			try Task.checkCancellation()
			if isSign || error is CancellationError { throw error }
			(viewModel.isIDevice, viewModel.uploadProgress, viewModel.installProgress) = (false, 0, 0)
			viewModel.note = Self.explain(error)
			return false
		}
	}

	func uninstall(_ id: String) async throws {
		try await perform(limit: 60) { link, _ in try link.uninstall(id) }
	}

	/// The reasons that say what to do. `signcli/devices.py` has the same list for the Mac.
	static func explain(_ error: Error) -> String { explain(error.localizedDescription) }

	static func explain(_ text: String) -> String {
		let reasons = [
			("0xe8008015|valid provisioning profile", "This device is not in the profile of the certificate."),
			("0xe8008018|identity used to sign", "The certificate is no longer valid."),
			("0xe8008016|entitlements", "The entitlements do not match the profile."),
			("MismatchedApplicationIdentifier", "The app was installed with another certificate. Delete it first."),
			("MinimumOSVersion|requires a newer version|OSVersionTooLow", "The app needs a newer version of iOS."),
			("not enough|insufficient.*storage", "There is not enough storage.")
		]
		let reason = reasons.first { text.range(of: $0.0, options: [.regularExpression, .caseInsensitive]) != nil }?.1
		return reason.map { .localized($0) } ?? text
	}
}
