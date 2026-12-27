//
//  CertificateTrust.swift
//  Sign
//

import Foundation

/// Whether certificates can still be used, and what is in their profiles.
final class CertificateTrust: ObservableObject {
	static let shared = CertificateTrust()

	enum Status {
		case checking, valid, revoked, expired, unverified

		/// Apps signed with it will not install or open.
		var isBad: Bool { self == .revoked || self == .expired }
	}

	/// What Apple said since the app was started.
	@Published private var _answers: [String: Status] = [:]
	private var _profiles: [String: Certificate] = [:]

	/// The UDID of this device, if it is known. Apps cannot read it.
	@Published private(set) var udid: String?
	/// The devices in the profile Sign itself was installed with. This one must be among them.
	private let _own: [String]?

	private init() {
		_own = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision")
			.flatMap { CertificateReader($0).decoded?.ProvisionedDevices }
		learn(udid: nil)
	}

	/// Takes the UDID from the paired Mac. The Mac can mix up two devices of the same model, so it has to fit to the
	/// profile of Sign. A profile for a single device tells it even without a Mac.
	func learn(udid: String?) {
		let only = _own?.count == 1 ? _own?.first : nil
		let told = udid.flatMap { udid in _own?.contains(udid) == false ? nil : udid }
		self.udid = only ?? told
	}

	/// Whether apps signed with it can be installed on this device. Nil if nobody knows.
	func fits(_ cert: CertificatePair) -> Bool? {
		guard let profile = profile(of: cert) else { return nil }
		if profile.ProvisionsAllDevices == true { return true }
		guard let devices = profile.ProvisionedDevices else { return false }
		return udid.map(devices.contains)
	}

	func status(of cert: CertificatePair) -> Status {
		if cert.revoked { return .revoked }
		if let expiration = cert.expiration, expiration < Date() { return .expired }
		return _answers[cert.uuid ?? ""] ?? .unverified
	}

	func check(_ cert: CertificatePair, again: Bool = false) {
		guard let uuid = cert.uuid, !status(of: cert).isBad else { return }
		if let answer = _answers[uuid], !again || answer == .checking { return }
		_answers[uuid] = .checking
		Storage.shared.revokagedCertificate(for: cert) { [weak self] status in
			self?._answers[uuid] = status == 0 ? .valid : status == 1 ? .revoked : .unverified
		}
	}

	/// The decoded profile. It never changes, so it is read only once.
	func profile(of cert: CertificatePair) -> Certificate? {
		guard let uuid = cert.uuid else { return nil }
		if let profile = _profiles[uuid] { return profile }
		let profile = Storage.shared.getProvisionFileDecoded(for: cert)
		_profiles[uuid] = profile
		return profile
	}

	func name(of cert: CertificatePair) -> String {
		if let nickname = cert.nickname, !nickname.isEmpty { return nickname }
		return profile(of: cert)?.TeamName ?? .localized("Unknown")
	}

	/// The App ID without the team in front of it, for example "com.example.app" or "*".
	func appID(of cert: CertificatePair) -> String? {
		guard let id = profile(of: cert)?.Entitlements?["application-identifier"]?.value as? String else { return nil }
		return id.split(separator: ".").dropFirst().joined(separator: ".")
	}

	func devices(of cert: CertificatePair) -> String? {
		guard let profile = profile(of: cert) else { return nil }
		if profile.ProvisionsAllDevices == true { return .localized("All devices") }
		guard let count = profile.ProvisionedDevices?.count else { return nil }
		return count == 1 ? .localized("1 device") : .localized("%lld devices", arguments: count)
	}
}
