//
//  AppDetails.swift
//  Sign
//

import Foundation
import Security

/// Everything iOS tells about an installed app. Without a connection, a part of it comes from the copy in the library.
struct AppDetails: Codable {
	/// The Info.plist, with a few values that iOS adds.
	private let _info: Data
	private let _profile: Data?
	/// In bytes.
	let appSize: Int64?
	let dataSize: Int64?
	/// When iOS was asked. Nil if it comes from the library.
	let date: Date?

	let info: [String: Any]
	let profile: Certificate?

	private enum CodingKeys: String, CodingKey { case _info, _profile, appSize, dataSize, date }

	init(from decoder: Decoder) throws {
		let values = try decoder.container(keyedBy: CodingKeys.self)
		self.init(
			info: try values.decode(Data.self, forKey: ._info),
			profile: try values.decodeIfPresent(Data.self, forKey: ._profile),
			appSize: try values.decodeIfPresent(Int64.self, forKey: .appSize),
			dataSize: try values.decodeIfPresent(Int64.self, forKey: .dataSize),
			date: try values.decodeIfPresent(Date.self, forKey: .date)
		)
	}

	private init(info: Data, profile: Data?, appSize: Int64?, dataSize: Int64?, date: Date?) {
		(_info, _profile, self.appSize, self.dataSize, self.date) = (info, profile, appSize, dataSize, date)
		self.info = (try? PropertyListSerialization.propertyList(from: info, format: nil)) as? [String: Any] ?? [:]
		self.profile = profile.flatMap(CertificateReader.parseData)
	}

	/// `profiles` are all that are installed on the device.
	init(info: [String: Any], profiles: [Data], appSize: Int64?, dataSize: Int64?) {
		self.init(
			info: (try? PropertyListSerialization.data(fromPropertyList: info, format: .binary, options: 0)) ?? Data(),
			profile: Self._find(info, in: profiles), appSize: appSize, dataSize: dataSize, date: Date()
		)
	}

	/// An app in the library.
	init?(folder: URL) {
		guard let info = try? Data(contentsOf: folder.appendingPathComponent("Info.plist")) else { return nil }
		self.init(
			info: info, profile: try? Data(contentsOf: folder.appendingPathComponent("embedded.mobileprovision")),
			appSize: nil, dataSize: nil, date: nil
		)
	}

	/// With the sizes from before, until iOS has counted again.
	func sized(like old: AppDetails?) -> AppDetails {
		AppDetails(info: _info, profile: _profile, appSize: appSize ?? old?.appSize, dataSize: dataSize ?? old?.dataSize, date: date)
	}

	/// The profile that allows an app to run. With several, the one that lasts the longest counts.
	private static func _find(_ info: [String: Any], in profiles: [Data]) -> Data? {
		guard let id = (info["Entitlements"] as? [String: Any])?["application-identifier"] as? String else { return nil }
		let signer = info["SignerIdentity"] as? String
		return profiles
			.compactMap { data in CertificateReader.parseData(data).map { (data, $0) } }
			.filter { _, profile in
				guard let allowed = profile.Entitlements?["application-identifier"]?.value as? String else { return false }
				guard allowed == id || allowed.hasSuffix("*") && id.hasPrefix(allowed.dropLast()) else { return false }
				return signer.map(profile.contains) ?? true
			}
			.max { $0.1.ExpirationDate < $1.1.ExpirationDate }?.0
	}

	// MARK: Values

	private func _text(_ key: String) -> String? { (info[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }

	var version: String? { _text("CFBundleShortVersionString") }
	var build: String? { _text("CFBundleVersion") }
	var program: String? { _text("CFBundleExecutable") }
	var minimumSystem: String? { _text("MinimumOSVersion") }
	/// The version of iOS it was made for, for example "26.0".
	var sdk: String? {
		_text("DTPlatformVersion") ?? _text("DTSDKName").map { $0.trimmingCharacters(in: .letters) }
	}
	var entitlements: [String: Any] {
		info["Entitlements"] as? [String: Any] ?? profile?.Entitlements?.mapValues(\.value) ?? [:]
	}
	/// The name of the certificate.
	var signer: String? { _text("SignerIdentity") }
	var families: Set<Int> {
		Set((info["UIDeviceFamily"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue ?? ($0 as? String).flatMap(Int.init) })
	}

	/// The app was signed for development. Then iOS gives access to all of its data.
	var isDebuggable: Bool { entitlements["get-task-allow"] as? Bool == true }
	/// The app shows its documents in the Files app and to computers.
	var sharesDocuments: Bool { info["UIFileSharingEnabled"] as? Bool == true }

	var schemes: [String] {
		(info["CFBundleURLTypes"] as? [[String: Any]] ?? [])
			.filter { $0["CFBundleURLName"] as? String != "SignMark" }
			.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
	}

	var backgroundModes: [String] { info["UIBackgroundModes"] as? [String] ?? [] }

	/// What the app may ask for, and the reason it gives.
	var permissions: [(key: String, reason: String)] {
		info
			.filter { $0.key.hasPrefix("NS") && $0.key.hasSuffix("UsageDescription") }
			.map { ($0.key, $0.value as? String ?? "") }
			.sorted { $0.key < $1.key }
	}
}

extension Certificate {
	/// Whether one of the certificates in the profile has this name.
	func contains(_ signer: String) -> Bool {
		(DeveloperCertificates ?? []).contains { data in
			SecCertificateCreateWithData(nil, data as CFData).flatMap(SecCertificateCopySubjectSummary) as String? == signer
		}
	}
}
