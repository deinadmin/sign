//
//  AppStore.swift
//  Sign
//

import Foundation

/// What Apple's App Store says about an app.
public struct AppStoreEntry: Decodable, Hashable, Sendable {
	public var bundleID: String?
	public var name: String
	public var developer: String?
	public var description: String?
	public var releaseNotes: String?
	public var version: String?
	public var updated: String?
	public var minimumOS: String?
	public var price: String?
	public var age: String?
	public var category: String?
	/// Two-letter codes, like EN.
	public var languages: [String]?
	public var rating: Double?
	public var ratingCount: Int?
	public var pageURL: URL?
	public var iconURL: URL?
	var phoneScreenshots: [String]?
	var padScreenshots: [String]?
	var kind: String?

	enum CodingKeys: String, CodingKey {
		case bundleID = "bundleId"
		case name = "trackName"
		case developer = "artistName"
		case description, releaseNotes, version, kind
		case updated = "currentVersionReleaseDate"
		case minimumOS = "minimumOsVersion"
		case price = "formattedPrice"
		case age = "trackContentRating"
		case category = "primaryGenreName"
		case languages = "languageCodesISO2A"
		case rating = "averageUserRating"
		case ratingCount = "userRatingCount"
		case pageURL = "trackViewUrl"
		case iconURL = "artworkUrl512"
		case phoneScreenshots = "screenshotUrls"
		case padScreenshots = "ipadScreenshotUrls"
	}

	/// What the title says besides the name of the app: "PSP emulator" of "PPSSPP - PSP emulator" or "PPSSPP: PSP emulator".
	/// The whole title if it starts with something else, and nil if it is only the name.
	public func subtitle(for name: String?) -> String? {
		func plain(_ text: some StringProtocol) -> String {
			text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
				.split { !$0.isLetter && !$0.isNumber }.joined(separator: " ")
		}
		let title = self.name.trimmingCharacters(in: .whitespacesAndNewlines), name = plain(name ?? "")
		guard !name.isEmpty else { return title.isEmpty ? nil : title }
		guard plain(title) != name else { return nil }
		// The name can have a separator too, so the last one that fits counts. A hyphen inside of a word is none.
		var rest = title, start = title.startIndex
		while let separator = title.range(of: #"\s*[:|–—]\s*|\s+-\s+"#, options: .regularExpression, range: start..<title.endIndex) {
			let head = plain(title[..<separator.lowerBound])
			// The one in the source can be longer, like "YouTube Plus".
			if !head.isEmpty, name == head || name.hasPrefix(head + " ") { rest = String(title[separator.upperBound...]) }
			start = separator.upperBound
		}
		return rest.isEmpty || plain(rest) == name ? nil : rest
	}

	public var updatedDate: Date? { updated.flatMap { ISO8601DateFormatter().date(from: $0) } }

	/// The pictures for this kind of device, or those for the other one if there are none.
	public func screenshots(pad: Bool) -> [URL] {
		let (phones, pads) = (phoneScreenshots ?? [], padScreenshots ?? [])
		return (pad ? (pads.isEmpty ? phones : pads) : (phones.isEmpty ? pads : phones)).compactMap(Self.large)
	}

	/// The addresses lead to small previews, like `…/392x696bb.png`. The server makes any size, and keeps the proportions.
	static func large(_ address: String) -> URL? {
		URL(string: address.replacingOccurrences(of: #"/\d+x\d+bb(?=\.\w+$)"#, with: "/1600x1600bb", options: .regularExpression))
	}
}

/// Looks up apps in the App Store. Apple gets the bundle ID, and the name if the ID is unknown there.
public actor AppStore {
	public static let shared = AppStore()

	/// Also remembers what does not exist. Forgotten when Sign quits.
	private var _known: [String: AppStoreEntry?] = [:]
	private let _session: URLSession = {
		let configuration = URLSessionConfiguration.default
		configuration.timeoutIntervalForRequest = 15
		return URLSession(configuration: configuration)
	}()

	private struct Answer: Decodable { let results: [Lossy] }
	/// One strange entry does not spoil the others.
	private struct Lossy: Decodable {
		let entry: AppStoreEntry?
		init(from decoder: any Decoder) { entry = try? AppStoreEntry(from: decoder) }
	}

	/// Nil if the app is not there, or if there is no connection.
	public func entry(for app: ASRepository.App) async -> AppStoreEntry? {
		let key = [app.id, app.name, app.developer].map { $0 ?? "" }.joined(separator: "\n")
		if let known = _known[key] { return known }
		do {
			let entry = try await _find(app)
			_known[key] = .some(entry)
			return entry
		} catch {
			return nil  // tried again the next time
		}
	}

	private func _find(_ app: ASRepository.App) async throws -> AppStoreEntry? {
		// Not every app is available in every country.
		var countries = [Locale.current.region?.identifier.lowercased() ?? "us"]
		if countries[0] != "us" { countries.append("us") }
		var problem: Error?

		func ask(_ path: String, _ country: String, _ query: [String: String]) async throws -> [AppStoreEntry] {
			do {
				return try await _ask(path, country, query)
			} catch let error as URLError where error.code == .badServerResponse {
				problem = error  // there is no App Store in this country
				return []
			}
		}

		if let id = app.id, !id.isEmpty {
			for country in countries {
				let found = try await ask("lookup", country, ["bundleId": id])
				if let entry = found.first(where: { $0.bundleID?.lowercased() == id.lowercased() }) { return entry }
			}
		}
		if let name = app.name, !name.isEmpty {
			for country in countries {
				let found = try await ask("search", country, ["term": name, "entity": "software", "limit": "10"])
				if let entry = found.first(where: { Self.isSame($0, app) }) { return entry }
			}
		}
		if let problem { throw problem }
		return nil
	}

	private func _ask(_ path: String, _ country: String, _ query: [String: String]) async throws -> [AppStoreEntry] {
		var parts = URLComponents(string: "https://itunes.apple.com/\(path)")!
		parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } + [
			URLQueryItem(name: "country", value: country),
			URLQueryItem(name: "lang", value: Self.language)
		]
		// A plus means a space there.
		parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
		let (data, response) = try await _session.data(from: parts.url!)
		guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
		return try Self.decode(data)
	}

	static func decode(_ data: Data) throws -> [AppStoreEntry] {
		// The same address also finds Mac apps.
		try JSONDecoder().decode(Answer.self, from: data).results.compactMap(\.entry).filter { $0.kind == "software" }
	}

	/// The language of Sign, like de_de.
	private static var language: String {
		let language = Locale(identifier: Bundle.main.preferredLocalizations.first ?? "en").language.languageCode?.identifier ?? "en"
		return language == "en" ? "en_us" : "\(language)_\(language)"
	}

	// MARK: Same app

	/// Sideloaded apps often have another bundle ID than in the App Store. The name alone is not enough, because
	/// there are many copies of well-known apps: the developer has to be the same as well.
	static func isSame(_ entry: AppStoreEntry, _ app: ASRepository.App) -> Bool {
		guard let name = app.name, !_names(name).isDisjoint(with: _names(entry.name)) else { return false }
		if let a = _vendor(app.id), a == _vendor(entry.bundleID) { return true }
		return !_words(app.developer).isDisjoint(with: _words(entry.developer))
	}

	/// "PPSSPP - PSP emulator" is also just "PPSSPP".
	private static func _names(_ name: String) -> Set<String> {
		let short = name.components(separatedBy: CharacterSet(charactersIn: ":–—|(")).first?.components(separatedBy: " - ").first
		return Set([name, short ?? ""].map { _plain($0).filter { $0.isLetter || $0.isNumber } }.filter { !$0.isEmpty })
	}

	private static func _plain(_ text: String) -> String {
		text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
	}

	private static let _common: Set<String> = [
		"and", "app", "apps", "co", "company", "contributors", "corp", "corporation", "dev", "developer", "developers", "development",
		"digital", "entertainment", "game", "games", "gmbh", "group", "inc", "interactive", "international", "labs", "limited", "llc",
		"ltd", "media", "mobile", "project", "software", "studio", "studios", "team", "tech", "technologies", "technology", "the", "unknown"
	]

	private static func _words(_ developer: String?) -> Set<String> {
		let words = _plain(developer ?? "").split { !$0.isLetter && !$0.isNumber }.map(String.init)
		return Set(words.filter { $0.count > 2 && !_common.contains($0) })
	}

	/// com.libretro of com.libretro.RetroArch
	private static func _vendor(_ id: String?) -> String? {
		let parts = (id ?? "").lowercased().split(separator: ".")
		guard parts.count > 2, !["example", "github", "gitlab", "yourcompany"].contains(parts[1]) else { return nil }
		return parts.prefix(2).joined(separator: ".")
	}
}
