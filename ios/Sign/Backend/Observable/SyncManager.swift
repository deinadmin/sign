//
//  SyncManager.swift
//  Sign
//

import CoreData
import CryptoKit
import SignSync
import SwiftUI

/// Keeps certificates and sources in step with a Mac. Works only while the app is open.
/// docs/pairing.md in the project explains how.
@MainActor
final class SyncManager: ObservableObject {
	static let shared = SyncManager()

	enum Step: Equatable {
		case confirm, connecting(code: String), done, failed(String)
	}

	/// Kept outside of the settings and out of backups, because it has the key.
	private struct Saved: Codable {
		var invitation: Invitation?
		var journal = Journal()
		var synced: Date?
		var macSeen: Date?
		/// The UDID of this device, as the Mac knows it.
		var udid: String?
		/// Which pairing file came from the Mac, as a fingerprint. It is not stored again if the user deletes it.
		var pairingFile: String?
	}

	@Published private var _saved = Saved()
	@Published private(set) var isSyncing = false
	/// Why the last sync did not work.
	@Published private(set) var problem: String?
	/// The Mac deleted this many things that are still here.
	@Published var question: Int?
	/// Not nil while the sheet for pairing is open.
	@Published private(set) var step: Step?

	var mac: String? { _saved.invitation?.mac }
	var lastSync: Date? { _saved.synced }
	var macSeen: Date? { _saved.macSeen }

	private var _link: PairingLink?
	private var _pairing: Task<Void, Never>?
	private var _timer: Task<Void, Never>?
	private var _isActive = false
	private var _paired: Date?
	private var _isAskedAgain = false
	private let _place = PhonePlace()
	private let _file = URL.applicationSupportDirectory.appendingPathComponent("sync.json")

	private init() {
		if let data = try? Data(contentsOf: _file), let saved = try? JSONDecoder().decode(Saved.self, from: data) { _saved = saved }
		CertificateTrust.shared.learn(udid: _saved.udid)
		Storage.shared.selectFittingCertificate()
		NotificationCenter.default.addObserver(
			forName: NSManagedObjectContext.didSaveObjectsNotification, object: Storage.shared.context, queue: .main
		) { [weak self] note in
			let changed = [NSInsertedObjectsKey, NSUpdatedObjectsKey, NSDeletedObjectsKey]
				.compactMap { note.userInfo?[$0] as? Set<NSManagedObject> }.joined()
			guard changed.contains(where: { $0 is CertificatePair || $0 is AltSource }) else { return }
			MainActor.assumeIsolated { self?.syncSoon() }
		}
	}

	private func _save() {
		do {
			try FileManager.default.createDirectory(at: _file.deletingLastPathComponent(), withIntermediateDirectories: true)
			try JSONEncoder().encode(_saved).write(to: _file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
			var file = _file, values = URLResourceValues()
			values.isExcludedFromBackup = true
			try file.setResourceValues(values)
		} catch { problem = error.localizedDescription }
	}

	// MARK: Pairing

	/// Links can come from any website, so this asks first.
	func open(_ url: URL) -> Bool {
		guard url.scheme == "sign", url.host == "pair" else { return false }
		if case .connecting = step { return true }
		_link = PairingLink(deepLink: url)
		step = _link == nil ? .failed(.localized("This is not a code for pairing. Scan the code on your Mac again.")) : .confirm
		return true
	}

	/// A code from the scanner in the app. Returns false if it is something else.
	func scanned(_ text: String) -> Bool {
		guard let link = PairingLink(text) else { return false }
		_link = link
		pair()
		return true
	}

	func pair() {
		guard let _link, let request = try? PairingRequest(_link, name: UIDevice.current.name, model: _model) else { return }
		step = .connecting(code: request.code)
		_pairing = Task {
			do {
				let invitation = try await request.send()
				if let old = _saved.invitation { Task { try? await old.mailbox.close(.phone) } }
				_saved = Saved(invitation: invitation)
				InstalledApps.shared.forgetSighting()
				_save()
				(problem, question, step, _paired) = (nil, nil, .done, Date())
				sync()
			} catch {
				if !Task.isCancelled { step = .failed(_text(error)) }
			}
		}
	}

	/// iOS only gives "iPhone" as the name. With this the Mac finds the real one in its list of devices.
	private var _model: String {
		if let model = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] { return model }
		var system = utsname()
		uname(&system)
		return withUnsafeBytes(of: &system.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
	}

	func endPairing() {
		_pairing?.cancel()
		(_pairing, _link, step) = (nil, nil, nil)
	}

	/// Certificates and sources stay. The Mac learns of it the next time it looks.
	func unpair() async -> String? {
		guard let invitation = _saved.invitation else { return nil }
		do { try await invitation.mailbox.close(.phone) } catch { return _text(error) }
		forget()
		return nil
	}

	func forget() {
		_timer?.cancel()
		(_saved, problem, question) = (Saved(), nil, nil)
		CertificateTrust.shared.learn(udid: nil)
		try? FileManager.default.removeItem(at: _file)
	}

	// MARK: Sync

	func activate() {
		guard !_isActive else { return }
		_isActive = true
		// An older version of the app may have seen the UDID without knowing what it is.
		sync(thorough: _saved.synced == nil || _saved.udid == nil)
	}

	func deactivate() {
		_isActive = false
		_timer?.cancel()
	}

	/// For changes that come in groups.
	func syncSoon() {
		guard mac != nil, !isSyncing else { return _isAskedAgain = isSyncing }
		_wait(2)
	}

	private func _wait(_ seconds: Double) {
		_timer?.cancel()
		guard _isActive else { return }
		_timer = Task {
			try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
			if !Task.isCancelled { sync() }
		}
	}

	func sync(_ deletions: Deletions = .ask, thorough: Bool = false) {
		guard let mailbox = _saved.invitation?.mailbox else { return }
		guard !isSyncing else { return _isAskedAgain = true }
		isSyncing = true
		_timer?.cancel()
		// Leaving the app should not interrupt it.
		let time = UIApplication.shared.beginBackgroundTask()
		Task {
			do {
				var journal = _saved.journal
				let report = try await Sync.run(
					&journal, boxes: [mailbox], role: .phone, place: _place, deletions: deletions, thorough: thorough,
					installed: InstalledApps.shared.apps
				)
				// Unpaired or paired with another Mac in the meantime?
				if _saved.invitation?.mailbox == mailbox {
					if report.closed.isEmpty {
						(_saved.journal, _saved.synced) = (journal, Date())
						_saved.macSeen = report.seen[mailbox.id] ?? _saved.macSeen
						if let udid = report.udids[mailbox.id], udid != _saved.udid {
							_saved.udid = udid
							CertificateTrust.shared.learn(udid: udid)
							Storage.shared.selectFittingCertificate()
						}
						if let file = report.pairingFiles[mailbox.id] {
							let digest = Data(SHA256.hash(data: file)).hex
							if digest != _saved.pairingFile, (try? DeviceAccess.shared.save(file)) != nil { _saved.pairingFile = digest }
						}
						if let sighting = report.sightings[mailbox.id] { InstalledApps.shared.apply(sighting) }
						problem = report.problems.first
						if let count = report.question { question = count } else if deletions != .ask || thorough { question = nil }
						_save()
					} else {
						forget()
						problem = .localized("Your Mac ended the pairing. Your certificates and sources are still here.")
					}
				}
			} catch { problem = _text(error) }
			isSyncing = false
			UIApplication.shared.endBackgroundTask(time)
			if _isAskedAgain {
				_isAskedAgain = false
				_wait(2)
			} else { _wait(_pause) }
		}
	}

	/// Often right after pairing, and while the Mac is active as well.
	private var _pause: Double {
		if let _paired, _paired.timeIntervalSinceNow > -60 { return 5 }
		return (macSeen ?? .distantPast).timeIntervalSinceNow > -600 ? 60 : 300
	}

	private func _text(_ error: Error) -> String {
		.localized(error.localizedDescription)
	}
}

// MARK: - Place

/// The certificates and sources of this device, as sync sees them.
@MainActor
private final class PhonePlace: Place {
	private var _storage: Storage { .shared }

	var name: String { "iphone" }

	func fingerprint() async -> String {
		(_storage.certificates.map { "\($0.uuid ?? "") \($0.nickname ?? "") \($0.password ?? "")" }
			+ _storage.getSources().compactMap { $0.sourceURL?.absoluteString }).sorted().joined(separator: "\n")
			.hashedForSync
	}

	private func _item(_ row: CertificatePair) -> Item? {
		guard
			let p12 = _storage.getFile(.certificate, from: row).flatMap({ try? Data(contentsOf: $0) }),
			let profile = _storage.getFile(.provision, from: row).flatMap({ try? Data(contentsOf: $0) })
		else { return nil }
		return .certificate(.init(name: row.nickname, p12: p12, profile: profile, password: row.password ?? ""))
	}

	func snapshot() async throws -> Snapshot {
		let certificates = _storage.certificates.map(_item)
		let sources = _storage.getSources().compactMap { source in
			source.sourceURL.map { Item.source(.init(url: $0, name: source.name, identifier: source.identifier, icon: source.iconURL)) }
		}
		// A certificate whose files cannot be read was not deleted, and nobody knows which one it is.
		let isBroken = certificates.contains { $0 == nil }
		return Snapshot(certificates.compactMap { $0 } + sources) { isBroken && Item.kind(of: $0) == .certificate }
	}

	func apply(_ changes: [Change]) async -> [String] {
		var problems: [String] = []
		for change in changes {
			do {
				switch change {
				case .put(.source(let source)):
					_storage.addSource(
						source.url, name: source.name ?? source.url.host, identifier: source.identifier ?? source.url.absoluteString, iconURL: source.icon
					) { _ in }
				case .put(.certificate(let certificate)): try await _put(certificate)
				case .delete(let id):
					if Item.kind(of: id) == .source {
						_storage.getSources().filter { $0.sourceURL?.absoluteString == Item.key(of: id) }.forEach(_storage.deleteSource)
					} else {
						_rows(id).forEach(_storage.deleteCertificate)
					}
				}
			} catch { problems.append(.localized("A certificate could not be added.")) }
		}
		if _storage.context.hasChanges { try? _storage.context.save() }
		return problems
	}

	private func _rows(_ id: String) -> [CertificatePair] {
		_storage.certificates.filter { _item($0)?.id == id }
	}

	private func _put(_ certificate: Item.Certificate) async throws {
		if let row = _rows(Item.certificate(certificate).id).first {
			row.password = certificate.password
			if let name = certificate.name { row.nickname = name }
			return
		}
		let uuid = UUID().uuidString, folder = FileManager.default.certificates(uuid)
		do {
			try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
			let profile = folder.appendingPathComponent("cert.mobileprovision")
			try certificate.profile.write(to: profile)
			try certificate.p12.write(to: folder.appendingPathComponent("cert.p12"))
			guard let decoded = CertificateReader(profile).decoded else { throw CocoaError(.fileReadCorruptFile) }
			await withCheckedContinuation { done in
				_storage.addCertificate(
					uuid: uuid, password: certificate.password, nickname: certificate.name,
					ppq: decoded.PPQCheck ?? false, expiration: decoded.ExpirationDate, haptic: false
				) { _ in done.resume() }
			}
		} catch {
			try? FileManager.default.removeItem(at: folder)
			throw error
		}
	}
}

private extension String {
	/// The passwords in it must not end up in a file.
	var hashedForSync: String { Data(SHA256.hash(data: Data(utf8))).hex }
}
