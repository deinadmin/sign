//
//  TweakLibrary.swift
//  Sign
//

import Foundation

/// The tweaks that can be added to apps, stored in the "Tweaks" folder.
final class TweakLibrary: ObservableObject {
	static let shared = TweakLibrary()

	static let types: Set<String> = ["dylib", "deb", "framework", "bundle"]

	@Published private(set) var tweaks: [URL] = []

	private init() { reload() }

	func reload() {
		let files = (try? FileManager.default.contentsOfDirectory(at: FileManager.default.tweaks, includingPropertiesForKeys: nil)) ?? []
		tweaks = files
			.filter { Self.types.contains($0.pathExtension.lowercased()) }
			.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
	}

	/// Copies files into the folder and returns the new ones. A tweak with the same name is replaced.
	@discardableResult
	func add(_ urls: [URL]) -> [URL] {
		let folder = FileManager.default.tweaks
		var added: [URL] = []
		do {
			try FileManager.default.createDirectoryIfNeeded(at: folder)
			for url in urls where Self.types.contains(url.pathExtension.lowercased()) {
				let destination = folder.appendingPathComponent(url.lastPathComponent)
				try FileManager.default.removeFileIfNeeded(at: destination)
				try FileManager.default.copyItem(at: url, to: destination)
				added.append(destination)
			}
		} catch {
			print("Could not add the tweak: \(error.localizedDescription)")
		}
		reload()
		return tweaks.filter { tweak in added.contains { $0.isSameFile(as: tweak) } }
	}

	func delete(_ tweak: URL) {
		do {
			try FileManager.default.removeItem(at: tweak)
		} catch {
			print("Could not delete the tweak: \(error.localizedDescription)")
		}
		reload()
	}

	static func symbol(for tweak: URL) -> String {
		switch tweak.pathExtension.lowercased() {
		case "deb": "shippingbox"
		case "framework", "bundle": "cube"
		default: "puzzlepiece.extension"
		}
	}
}

extension URL {
	/// Folders may or may not end with a slash, so the URLs themselves can not be compared.
	func isSameFile(as other: URL) -> Bool {
		standardizedFileURL.path == other.standardizedFileURL.path
	}

	/// Size of a file, or of everything in a folder.
	var sizeOnDisk: Int64 {
		let keys: Set<URLResourceKey> = [.fileSizeKey, .isDirectoryKey]
		guard let values = try? resourceValues(forKeys: keys) else { return 0 }
		guard values.isDirectory == true else { return Int64(values.fileSize ?? 0) }
		let files = FileManager.default.enumerator(at: self, includingPropertiesForKeys: Array(keys))
		return (files?.allObjects as? [URL] ?? []).reduce(0) { $0 + Int64((try? $1.resourceValues(forKeys: keys))?.fileSize ?? 0) }
	}
}
