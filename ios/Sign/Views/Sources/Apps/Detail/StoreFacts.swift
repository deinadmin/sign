//
//  StoreFacts.swift
//  Sign
//

import SwiftUI
import AltSourceKit

/// Rating, age, category and languages in a row, like in the App Store.
struct StoreFacts: View {
	let entry: AppStoreEntry
	
	private struct Fact {
		let title: String
		let value: String
		var hasStar = false
		var detail = ""
	}
	
	private var _facts: [Fact] {
		var facts: [Fact] = []
		if let rating = entry.rating, let count = entry.ratingCount, count > 0 {
			facts.append(Fact(
				title: .localized("%@ Ratings", arguments: count.formatted(.number.notation(.compactName))),
				value: rating.formatted(.number.precision(.fractionLength(1))),
				hasStar: true
			))
		}
		if let age = entry.age { facts.append(Fact(title: .localized("Age"), value: age)) }
		if let category = entry.category { facts.append(Fact(title: .localized("Category"), value: category)) }
		if let languages = entry.languages, !languages.isEmpty {
			let own = Locale.current.language.languageCode?.identifier.uppercased() ?? "EN"
			facts.append(Fact(
				title: .localized("Languages"),
				value: languages.contains(own) ? own : languages.contains("EN") ? "EN" : languages[0],
				detail: languages.count > 1 ? "+ \(languages.count - 1)" : ""
			))
		}
		return facts
	}
	
	var body: some View {
		let facts = _facts
		if !facts.isEmpty {
			// Spread over the page, and scrollable if the text is too large for that.
			ViewThatFits(in: .horizontal) {
				_row(facts).frame(maxWidth: .infinity)
				// Scrolls to the edges of the screen, past the margins of the page.
				ScrollView(.horizontal, showsIndicators: false) { _row(facts).padding(.horizontal, 6) }
					.padding(.horizontal, -16)
			}
		}
	}
	
	private func _row(_ facts: [Fact]) -> some View {
		HStack(spacing: 0) {
			ForEach(facts.indices, id: \.self) { index in
				if index > 0 { Divider().frame(height: 34) }
				_cell(facts[index]).frame(maxWidth: .infinity)
			}
		}
		.padding(.vertical, 4)
	}
	
	private func _cell(_ fact: Fact) -> some View {
		VStack(spacing: 4) {
			Text(fact.title).font(.caption).foregroundStyle(.secondary)
			HStack(spacing: 4) {
				Text(fact.value).font(.headline)
				if fact.hasStar {
					Image(systemName: "star.fill").font(.caption).foregroundStyle(.tint)
				}
				if !fact.detail.isEmpty {
					Text(fact.detail).font(.subheadline).foregroundStyle(.secondary)
				}
			}
		}
		.lineLimit(1)
		.fixedSize()
		.padding(.horizontal, 10)
		.accessibilityElement(children: .combine)
	}
}
