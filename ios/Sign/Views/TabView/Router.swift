//
//  Router.swift
//  Sign
//

import SwiftUI

enum AppTab: String, Hashable {
	case sign, apps, store, library, settings
	/// Only in the sidebar of the iPad. On the iPhone they are part of the library.
	case certificates, tweaks, downloads, files

	var title: String {
		switch self {
		case .sign: .localized("Sign")
		case .apps: .localized("Apps")
		case .store: .localized("Store")
		case .library: .localized("Library")
		case .settings: .localized("Settings")
		case .certificates: .localized("Certificates")
		case .tweaks: .localized("Tweaks")
		case .downloads: .localized("Downloads")
		case .files: .localized("Files")
		}
	}

	var symbol: String {
		switch self {
		case .sign: "signature"
		case .apps: "square.stack"
		case .store: "bag"
		case .library: "books.vertical"
		case .settings: "gearshape"
		case .certificates: "checkmark.seal"
		case .tweaks: "puzzlepiece.extension"
		case .downloads: "arrow.down.circle"
		case .files: "folder"
		}
	}

	/// In the tab bar.
	static let main: [AppTab] = [.sign, .apps, .store]
	static let inLibrary: [AppTab] = [.certificates, .tweaks, .downloads, .files]

	@ViewBuilder
	var page: some View {
		switch self {
		case .sign: HomeView()
		case .apps: SignedAppsView()
		case .library: LibraryHubView()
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

	@Published var tab: AppTab = .sign
	/// An app from the store that is being signed.
	@Published var signing: AnyApp?

	private init() {}
}
