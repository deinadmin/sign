//
//  DownloadsFolder.swift
//  Sign
//

import Foundation

/// Where IPA files are kept that were downloaded, visible in the Files app.
enum DownloadsFolder {
	static let deletesImportedKey = "sign.deleteImportedDownloads"

	static var url: URL { URL.documentsDirectory.appendingPathComponent("Downloads", isDirectory: true) }

	/// If the file of an app is deleted once the app is in the library. On, unless it was turned off.
	static var deletesImported: Bool {
		UserDefaults.standard.object(forKey: deletesImportedKey) as? Bool ?? true
	}

	/// Call it only after the app was added to the library. Files in other folders are never touched.
	static func removeImported(_ file: URL) {
		guard deletesImported, contains(file) else { return }
		do {
			try FileManager.default.removeItem(at: file)
		} catch {
			print("Could not delete the imported file: \(error.localizedDescription)")
		}
	}

	static func contains(_ file: URL) -> Bool {
		let folder = url.resolvingSymlinksInPath().pathComponents
		let path = file.resolvingSymlinksInPath().pathComponents
		return path.count > folder.count && Array(path.prefix(folder.count)) == folder
	}

	/// The same name with a number, if there already is a file.
	static func unused(_ file: URL) -> URL {
		let name = file.deletingPathExtension().lastPathComponent
		var result = file
		var number = 2
		while FileManager.default.fileExists(atPath: result.path) {
			result = file.deletingLastPathComponent().appendingPathComponent("\(name) \(number)")
			if !file.pathExtension.isEmpty { result.appendPathExtension(file.pathExtension) }
			number += 1
		}
		return result
	}
}
