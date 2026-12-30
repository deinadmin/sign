//
//  AppUpdates.swift
//  Sign
//

import CryptoKit
import Foundation

public extension URL {
	/// Names a source without giving away its address.
	var sourceID: String {
		SHA256.hash(data: Data(absoluteString.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
	}
}

public enum AppVersion {
	/// Compares versions like 1.10, v2.0.1 or 434.0.0_3.2. What follows the first number only counts if both have it.
	public static func isNewer(_ new: String, than old: String) -> Bool {
		let (a, b) = (parts(new), parts(old))
		guard !a.main.isEmpty, !b.main.isEmpty else { return false }
		if let result = compare(a.main, b.main) { return result }
		guard !a.rest.isEmpty, !b.rest.isEmpty else { return false }
		return compare(a.rest, b.rest) ?? false
	}

	/// Nil if they are the same.
	private static func compare(_ a: [Int], _ b: [Int]) -> Bool? {
		for index in 0..<max(a.count, b.count) {
			let (x, y) = (index < a.count ? a[index] : 0, index < b.count ? b[index] : 0)
			if x != y { return x > y }
		}
		return nil
	}

	private static func parts(_ text: String) -> (main: [Int], rest: [Int]) {
		let text = text.drop { !$0.isASCII || !$0.isNumber }
		let main = text.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
		return (numbers(main), numbers(text.dropFirst(main.count)))
	}

	private static func numbers(_ text: Substring) -> [Int] {
		text.split { !($0.isASCII && $0.isNumber) }.map { Int($0) ?? .max }
	}
}

/// The apps of all sources by their bundle ID, to find the ones that are installed.
public struct UpdateIndex: Sendable {
	public struct Match: Equatable, Sendable {
		public let app: ASRepository.App
		public let source: URL
		public let isNewer: Bool
	}

	private var _apps: [String: [(source: URL, app: ASRepository.App)]] = [:]

	/// Sources can have thousands of apps. Only those in `ids` are kept.
	public init(_ sources: [(url: URL, repository: ASRepository)] = [], ids: Set<String> = []) {
		for source in sources {
			for app in source.repository.apps {
				guard let id = app.id, ids.contains(id) else { continue }
				_apps[id, default: []].append((source.url, app))
			}
		}
	}

	/// The sources that have an app.
	public func sources(of id: String) -> [URL] {
		var known: Set<URL> = []
		return (_apps[id] ?? []).map(\.source).filter { known.insert($0).inserted }
	}

	/// The newest version of an app, from one source or from any of them. A source can have several apps with the same
	/// ID, for example with different tweaks. Then the name tells which one it is.
	public func find(_ id: String, name: String?, version: String, source: String?) -> Match? {
		var found = (_apps[id] ?? []).filter { source == nil || $0.source.sourceID == source }
		let same = found.filter { $0.app.currentName == name }
		if !same.isEmpty { found = same }
		guard var best = found.first else { return nil }
		for other in found.dropFirst() where AppVersion.isNewer(other.app.currentVersion ?? "", than: best.app.currentVersion ?? "") {
			best = other
		}
		let isNewer = best.app.currentDownloadUrl != nil && AppVersion.isNewer(best.app.currentVersion ?? "", than: version)
		return Match(app: best.app, source: best.source, isNewer: isNewer)
	}
}
