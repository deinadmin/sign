//
//  AppImporter.swift
//  Sign
//

import SwiftUI
import NimbleViews

/// Brings apps into Sign, from the Files app or from a link.
struct AppImporter {
	var isChoosingFiles = false
	var isEnteringLink = false
	var link = ""

	static func add(_ files: [URL]) {
		let manager = DownloadManager.shared
		for file in files {
			let download = manager.startArchive(from: file, id: "SignManualDownload_\(UUID().uuidString)")
			manager.handlePachageFile(url: file, dl: download) { error in
				guard error != nil else { return }
				UIAlertController.showAlertWithOk(
					title: .localized("Could Not Open the App"),
					message: .localized("“%@” could not be unpacked. Another extraction library may help, you can choose it in the settings.", arguments: file.lastPathComponent)
				)
			}
		}
	}

	static func download(_ link: String) {
		var link = link.trimmingCharacters(in: .whitespacesAndNewlines)
		guard !link.isEmpty else { return }
		if !link.contains("://") { link = "https://" + link }
		guard let url = URL(string: link) else { return }
		_ = DownloadManager.shared.startDownload(from: url, id: "SignManualDownload_\(UUID().uuidString)")
	}
}

extension View {
	func appImporter(_ importer: Binding<AppImporter>) -> some View {
		self
			.sheet(isPresented: importer.isChoosingFiles) {
				FileImporterRepresentableView(allowedContentTypes: [.ipa, .tipa], allowsMultipleSelection: true) {
					AppImporter.add($0)
				}
				.ignoresSafeArea()
			}
			.alert(.localized("Download an App"), isPresented: importer.isEnteringLink) {
				TextField(String("https://example.com/app.ipa"), text: importer.link)
					.keyboardType(.URL)
					.textInputAutocapitalization(.never)
					.autocorrectionDisabled()
				Button(.localized("Cancel"), role: .cancel) { importer.wrappedValue.link = "" }
				Button(.localized("Download")) {
					AppImporter.download(importer.wrappedValue.link)
					importer.wrappedValue.link = ""
				}
			} message: {
				Text(.localized("Enter the link to an IPA file."))
			}
	}
}
