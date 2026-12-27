//
//  SourcesAddView.swift
//  Feather
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import NimbleViews
import AltSourceKit

// MARK: - View
struct SourcesAddView: View {
	@Environment(\.dismiss) var dismiss
	
	@State private var _isImporting = false
	@State private var _sourceURL = ""
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Add Source"), displayMode: .inline) {
			Form {
				Section {
					TextField(String("https://example.com/apps.json"), text: $_sourceURL)
						.keyboardType(.URL)
						.textInputAutocapitalization(.never)
						.autocorrectionDisabled()
				} footer: {
					Text(.localized("Enter the address of an AltStore source."))
				}
				
				Section {
					Button(.localized("Paste Sources"), systemImage: "doc.on.clipboard") {
						_isImporting = true
						_addCode(UIPasteboard.general.string) {
							UINotificationFeedbackGenerator().notificationOccurred(.success)
							dismiss()
						}
						
					}
					
					Button(.localized("Copy All Sources"), systemImage: "doc.on.doc") {
						UIPasteboard.general.string = Storage.shared.getSources().map {
							$0.sourceURL!.absoluteString
						}.joined(separator: "\n")
						UINotificationFeedbackGenerator().notificationOccurred(.success)
						UIAlertController.showAlertWithOk(title: .localized("Success"), message: .localized("All sources copied to clipboard."))
					}
				} footer: {
					Text(.localized("You can also paste lists from KravaSign, MapleSign and ESign."))
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
				
				if !_isImporting {
					ToolbarItem(placement: .confirmationAction) {
						Button(.localized("Add")) {
							FR.handleSource(_sourceURL) {
								dismiss()
							}
						}
						.disabled(_sourceURL.isEmpty)
					}
				} else {
					ToolbarItem(placement: .confirmationAction) {
						ProgressView()
					}
				}
			}
		}
		.presentationDetents([.medium, .large])
	}
	
	private func _importFailed() {
		_isImporting = false
		UIAlertController.showAlertWithOk(
			title: .localized("No Sources Found"),
			message: .localized("Copy the addresses of the sources first, then try again.")
		)
	}
	
	private func _addCode(
		_ code: String?,
		competion: @escaping () -> Void
	) {
		guard let code else { return _importFailed() }
		
		let handler = ASDeobfuscator(with: code)
		let repoUrls = handler.decode().compactMap { URL(string: $0) }

		guard !repoUrls.isEmpty else { return _importFailed() }
		
		Task { @MainActor in
			let store = SourcesViewModel.shared.store
			let repositories = await withTaskGroup(of: (URL, ASRepository?).self) { group in
				for url in repoUrls {
					group.addTask {
						do { return (url, try await store.add(url)) } catch {
							print("Failed to fetch \(url): \(error)")
							return (url, nil)
						}
					}
				}
				var found: [URL: ASRepository] = [:]
				for await (url, repository) in group { found[url] = repository }
				return found
			}
			Storage.shared.addSources(repos: repositories) { _ in
				competion()
			}
		}
	}
}
