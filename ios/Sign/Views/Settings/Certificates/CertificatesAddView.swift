//
//  CertificatesAddView.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import NimbleViews
import UniformTypeIdentifiers

// MARK: - View
struct CertificatesAddView: View {
	@Environment(\.dismiss) private var dismiss
	
	@State private var _p12URL: URL? = nil
	@State private var _provisionURL: URL? = nil
	@State private var _p12Password: String = ""
	@State private var _certificateName: String = ""
	
	@State private var _isImporting = false
	@State private var _isSaving = false
	@State private var _problem: String?
	
	private var _isComplete: Bool { _p12URL != nil && _provisionURL != nil }
	
	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Add Certificate"), displayMode: .inline) {
			Form {
				Section {
					_file(.localized("Certificate"), type: ".p12", symbol: "checkmark.seal", url: _p12URL)
					_file(.localized("Profile"), type: ".mobileprovision", symbol: "doc.badge.gearshape", url: _provisionURL)
					Button(_isComplete ? .localized("Choose Other Files…") : .localized("Choose Files…")) { _isImporting = true }
				} footer: {
					Text(.localized("You can select both files at once."))
				}
				
				Section {
					SecureField(.localized("Password"), text: $_p12Password)
						.onChange(of: _p12Password) { _ in _problem = nil }
					TextField(.localized("Name (optional)"), text: $_certificateName)
				} footer: {
					if let _problem {
						Label(_problem, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
					} else {
						Text(.localized("Leave the password empty if the certificate has none."))
					}
				}
			}
			.toolbar {
				NBToolbarButton(role: .cancel)
			}
			.bottomBar {
				Button(action: _save) {
					Text(.localized("Add Certificate"))
						.fontWeight(.semibold)
						.frame(maxWidth: .infinity)
				}
				.prominent()
				.controlSize(.large)
				.disabled(!_isComplete || _isSaving)
				.padding(.horizontal, 20)
				.padding(.vertical, 12)
			}
			.sheet(isPresented: $_isImporting) {
				FileImporterRepresentableView(
					allowedContentTypes: [.p12, .mobileProvision],
					allowsMultipleSelection: true,
					onDocumentsPicked: _pick
				)
				.ignoresSafeArea()
			}
		}
		.presentationDetents([.height(620), .large])
	}
	
	private func _file(_ title: String, type: String, symbol: String, url: URL?) -> some View {
		SymbolRow(symbol: symbol, title: url?.lastPathComponent ?? title, detail: url == nil ? type : title) {
			if url != nil {
				Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
			}
		}
	}
}

// MARK: - Extension: View (import)
extension CertificatesAddView {
	private func _pick(_ urls: [URL]) {
		for url in urls {
			switch url.pathExtension.lowercased() {
			case "p12", "pfx": _p12URL = url
			case "mobileprovision", "provisionprofile": _provisionURL = url
			default: break
			}
		}
		_problem = nil
	}
	
	private func _save() {
		guard let p12URL = _p12URL, let provisionURL = _provisionURL else { return }
		
		guard FR.checkPasswordForCertificate(for: p12URL, with: _p12Password, using: provisionURL) else {
			UINotificationFeedbackGenerator().notificationOccurred(.error)
			withAnimation {
				_problem = _p12Password.isEmpty
				? .localized("This certificate needs a password.")
				: .localized("The password is wrong.")
			}
			return
		}
		
		_isSaving = true
		FR.handleCertificateFiles(
			p12URL: p12URL,
			provisionURL: provisionURL,
			p12Password: _p12Password,
			certificateName: _certificateName
		) { error in
			_isSaving = false
			if error == nil {
				dismiss()
			} else {
				withAnimation { _problem = .localized("The profile could not be read.") }
			}
		}
	}
}
