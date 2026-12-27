//
//  DownloadAttributes.swift
//  Sign
//
//  Used by the app and by the extension.
//

import ActivityKit
import AppIntents

/// A download from the store. iOS allows 4 KB for all of this together, including the icon.
@available(iOS 26.0, *)
struct DownloadAttributes: ActivityAttributes {
	struct ContentState: Codable, Hashable {
		/// From 0 to 1.
		var progress = 0.0
		/// What happens at the moment, in the language of the app.
		var status: String
		var isFinished = false
		/// It is loaded after the activity has started, so it cannot be one of the fixed values.
		var icon: Data?
		/// The main color of the icon: red, green and blue in sRGB. Nil for icons without colors.
		var tint: [Double]?
	}

	let id: String
	let name: String
	// The extension has no translations of its own.
	let pausedText: String
	let cancelText: String
}

@available(iOS 26.0, *)
struct CancelDownloadIntent: LiveActivityIntent {
	static let title: LocalizedStringResource = "Cancel"
	static let isDiscoverable = false

	/// Set by the app, where the intent runs.
	@MainActor static var cancel: ((String) -> Void)?

	@Parameter(title: "ID") var id: String

	init() {}
	init(id: String) { self.id = id }

	@MainActor func perform() async throws -> some IntentResult {
		Self.cancel?(id)
		// Also if the app was closed in the meantime and no longer knows the download.
		for activity in Activity<DownloadAttributes>.activities where activity.attributes.id == id {
			await activity.end(nil, dismissalPolicy: .immediate)
		}
		return .result()
	}
}
