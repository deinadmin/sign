//
//  Router.swift
//  Sign
//

import SwiftUI

enum AppTab: String, Hashable {
	case library, store, settings
	/// Only in the sidebar of the iPad. Everywhere they are also part of the settings.
	case certificates, tweaks, downloads, files

	var title: String {
		switch self {
		case .library: .localized("Library")
		case .store: .localized("Store")
		case .settings: .localized("Settings")
		case .certificates: .localized("Certificates")
		case .tweaks: .localized("Tweaks")
		case .downloads: .localized("Downloads")
		case .files: .localized("Files")
		}
	}

	var symbol: String {
		switch self {
		case .library: "square.stack"
		case .store: "bag"
		case .settings: "gearshape"
		case .certificates: "checkmark.seal"
		case .tweaks: "puzzlepiece.extension"
		case .downloads: "arrow.down.circle"
		case .files: "folder"
		}
	}

	/// In the tab bar.
	static let main: [AppTab] = [.library, .store, .settings]
	static let inSettings: [AppTab] = [.certificates, .tweaks, .downloads, .files]

	@ViewBuilder
	var page: some View {
		switch self {
		case .library: LibraryView()
		case .settings: SettingsView()
		case .store: NavigationStack { StoreView() }
		case .certificates: NavigationStack { CertificatesView() }
		case .tweaks: NavigationStack { TweaksView() }
		case .downloads: NavigationStack { DownloaderView() }
		case .files: NavigationStack { FilesView() }
		}
	}
}

/// Where the app is, so that one screen can send people to another.
final class Router: ObservableObject {
	static let shared = Router()

	@Published var tab: AppTab = .library
	/// The part of the library that is open.
	@Published var shelf: Shelf = .downloaded
	/// An app from the store that is being signed.
	@Published var signing: AnyApp? {
		// Only one of them can be open.
		didSet { if signing != nil { isShowingDownloads = false } }
	}
	/// Several updates that are being signed.
	@Published var updating: AppUpdates? {
		didSet { if updating != nil { isShowingDownloads = false } }
	}
	/// The sheet with everything that is being downloaded.
	@Published var isShowingDownloads = false

	private init() {}

	func showLibrary(_ shelf: Shelf) {
		self.shelf = shelf
		tab = .library
	}
}
