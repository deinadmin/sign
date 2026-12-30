//
//  PairingFile.swift
//  Sign
//

import Foundation
import IDeviceSwift

/// The key that lets Sign talk to iOS like a paired computer.
///
/// It gives far-reaching access to this device. So it is not in a folder other apps can open, not in backups, and must
/// never be logged or shared.
enum PairingFile {
	private static let _url = URL.applicationSupportDirectory.appendingPathComponent("pairing.plist")
	/// Where older versions kept it, visible in the Files app.
	private static let _old = URL.documentsDirectory.appendingPathComponent("pairingFile.plist")

	static var exists: Bool { FileManager.default.fileExists(atPath: _url.path) }

	static func load() -> Data? { try? Data(contentsOf: _url) }

	static func save(_ data: Data) throws {
		guard DeviceLink.isPairingFile(data) else { throw DeviceAccess.Problem.badFile }
		try FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
		try data.write(to: _url, options: [.atomic, .completeFileProtection])
		var url = _url, values = URLResourceValues()
		values.isExcludedFromBackup = true
		try url.setResourceValues(values)
	}

	static func delete() {
		try? FileManager.default.removeItem(at: _url)
	}

	/// Moves the file of an older version.
	static func migrate() {
		guard let data = try? Data(contentsOf: _old) else { return }
		if !exists, DeviceLink.isPairingFile(data) {
			do { try save(data) } catch { return }  // for example while the device is locked
		}
		try? FileManager.default.removeItem(at: _old)
	}
}
