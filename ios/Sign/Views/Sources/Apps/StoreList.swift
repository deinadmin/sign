//
//  StoreList.swift
//  Sign
//

import AltSourceKit
import Foundation

/// A source and what it contains.
struct StoreSource: Equatable, Sendable {
	let url: URL
	let repository: ASRepository
}

/// Sorts and filters the apps of the store and finds what changed, away from the main thread. There can be more
/// than ten thousand.
actor StoreList {
	struct Query: Equatable, Sendable {
		var sources: [StoreSource]
		var searchText: String
		var sortOption: SourceAppsView.SortOption
		var sortAscending: Bool
		var columns: Int

		/// True if only the sources can differ.
		func isSameView(as other: Query) -> Bool {
			searchText == other.searchText && sortOption == other.sortOption && sortAscending == other.sortAscending
				&& columns == other.columns
		}

		/// With one source its icon would be the same everywhere.
		var showsSource: Bool { sources.count > 1 }
	}

	final class Entry: Sendable {
		let id: String
		let source: ASRepository
		let app: ASRepository.App

		init(source: StoreSource, app: ASRepository.App) {
			self.id = "\(source.url.absoluteString) \(app.key)"
			self.source = source.repository
			self.app = app
		}

		func looksLike(_ other: Entry) -> Bool {
			self === other || (app == other.app && source.currentIconURL == other.source.currentIconURL)
		}
	}

	/// The apps next to each other. Not just an array: UIKit would turn it into an NSArray, and all of those with
	/// the same length have the same hash. With thousands of rows the table then needs seconds.
	struct Row: Hashable, Sendable {
		let ids: [String]
		private let _hash: Int

		init(_ ids: [String]) { (self.ids, _hash) = (ids, ids.hashValue) }

		static func == (a: Row, b: Row) -> Bool { a._hash == b._hash && a.ids == b.ids }
		func hash(into hasher: inout Hasher) { hasher.combine(_hash) }
	}

	struct Section: Equatable, Sendable {
		let title: String
		let rows: [Row]
	}

	struct Content: Sendable {
		let query: Query
		let sections: [Section]
		let entries: [String: Entry]
		/// Rows that were there before and have to be drawn again.
		let changed: [Row]
		/// Few enough rows to animate.
		let isSmallChange: Bool
	}

	private typealias Group = (title: String, entries: [Entry])
	/// The last sorted list, because searching does not change the order.
	private var _sorted: (query: Query, groups: [Group])?

	/// Returns nil if it was cancelled.
	func content(for query: Query, after old: Content?) -> Content? {
		guard !Task.isCancelled else { return nil }
		var groups = _groups(for: query)

		let text = query.searchText.trimmingCharacters(in: .whitespacesAndNewlines)
		if !text.isEmpty {
			var isCancelled = false
			groups = groups.compactMap { title, entries in
				isCancelled = isCancelled || Task.isCancelled
				guard !isCancelled else { return nil }
				let found = entries.filter { Self._matches($0.app, text) }
				return found.isEmpty ? nil : (title, found)
			}
		}
		guard !Task.isCancelled else { return nil }

		var entries: [String: Entry] = [:], sections: [Section] = [], changed: [Row] = [], added = 0
		entries.reserveCapacity(groups.reduce(0) { $0 + $1.entries.count })
		let old = old.flatMap { $0.query.isSameView(as: query) ? $0 : nil }
		let isRedrawn = old.map { $0.query.showsSource != query.showsSource } ?? false
		var known: Set<Row> = []
		if let old { for section in old.sections { known.formUnion(section.rows) } }

		for group in groups {
			var rows: [Row] = []
			for start in stride(from: 0, to: group.entries.count, by: query.columns) {
				let apps = group.entries[start..<min(start + query.columns, group.entries.count)]
				let row = Row(apps.map(\.id))
				for app in apps { entries[app.id] = app }
				rows.append(row)
				guard let old else { continue }
				if !known.contains(row) {
					added += 1
				} else if isRedrawn || !apps.allSatisfy({ app in old.entries[app.id].map(app.looksLike) ?? false }) {
					changed.append(row)
				}
			}
			sections.append(Section(title: group.title, rows: rows))
		}
		let removed = known.count + added - sections.reduce(0) { $0 + $1.rows.count }
		return Content(query: query, sections: sections, entries: entries, changed: changed, isSmallChange: added + removed <= 100)
	}

	private static func _matches(_ app: ASRepository.App, _ text: String) -> Bool {
		[app.name, app.description, app.subtitle, app.localizedDescription].contains {
			$0?.localizedCaseInsensitiveContains(text) ?? false
		}
	}

	private func _groups(for query: Query) -> [Group] {
		if let sorted = _sorted, sorted.query.sortOption == query.sortOption, sorted.query.sortAscending == query.sortAscending,
		   sorted.query.sources == query.sources {
			return sorted.groups
		}
		let groups = _sort(query)
		_sorted = (query, groups)
		return groups
	}

	private func _sort(_ query: Query) -> [Group] {
		let entries = query.sources.flatMap { source in source.repository.apps.map { Entry(source: source, app: $0) } }
		let ascending = query.sortAscending

		switch query.sortOption {
		case .default:
			return [("", ascending ? entries : entries.reversed())]
		case .date:
			let sorted = entries.map { ($0, $0.app.currentDate?.date ?? .distantPast) }
				.sorted { ascending ? $0.1 < $1.1 : $0.1 > $1.1 }
			let days = Dictionary(grouping: sorted) { $0.1.stripTime() }
			let formatter = DateFormatter()
			formatter.dateFormat = "MMMM d, yyyy"
			return days.keys.sorted { ascending ? $0 > $1 : $0 < $1 }.map { day in
				(formatter.string(from: day), days[day]!.map(\.0))
			}
		case .name:
			let sorted = entries.sorted {
				let order = ($0.app.name ?? "").localizedCaseInsensitiveCompare($1.app.name ?? "")
				return order == (ascending ? .orderedAscending : .orderedDescending)
			}
			let letters = Dictionary(grouping: sorted) { entry -> String in
				let first = entry.app.name?.trimmingCharacters(in: .whitespacesAndNewlines).first?.uppercased() ?? "#"
				return first.count == 1 && ("A"..."Z").contains(first) && first.utf8.count == 1 ? first : "#"
			}
			return letters.keys.sorted {
				if $0 == "#" { return false }
				if $1 == "#" { return true }
				return ascending ? $0 < $1 : $0 > $1
			}.map { ($0, letters[$0]!) }
		}
	}
}
