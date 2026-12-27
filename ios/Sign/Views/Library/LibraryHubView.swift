//
//  LibraryHubView.swift
//  Sign
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
/// Everything that is needed to sign apps. The iPad shows these pages in the sidebar instead.
struct LibraryHubView: View {
	@AppStorage("sign.selectedCert") private var _selected: Int = 0
	@ObservedObject private var _trust = CertificateTrust.shared
	@ObservedObject private var _tweaks = TweakLibrary.shared
	@ObservedObject private var _downloads = DownloadManager.shared

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _certificate: CertificatePair? {
		_certificates.indices.contains(_selected) ? _certificates[_selected] : nil
	}

	// MARK: Body
	var body: some View {
		NavigationStack {
			List {
				Section {
					NavigationLink { CertificatesView() } label: { _certificateRow }
				} footer: {
					if _certificates.count > 1 {
						Text(verbatim: .localized("%lld certificates", arguments: _certificates.count))
					}
				}
				Section {
					NavigationLink { TweaksView() } label: {
						_row(.tweaks, text: .localized("Add features to apps"), count: _tweaks.tweaks.count)
					}
					NavigationLink { DownloaderView() } label: {
						_row(.downloads, text: .localized("IPA files from websites"), count: _downloads.downloads.count)
					}
					NavigationLink { FilesView() } label: {
						_row(.files, text: .localized("Everything Sign has stored"), count: 0)
					}
				}
			}
			.listStyle(.insetGrouped)
			.navigationTitle(.localized("Library"))
		}
		.onAppear {
			_tweaks.reload()
			if let _certificate { _trust.check(_certificate) }
		}
	}
}

// MARK: - Extension: View
extension LibraryHubView {
	@ViewBuilder
	private var _certificateRow: some View {
		if let _certificate {
			VStack(alignment: .leading, spacing: 0) {
				CertificatesCellView(cert: _certificate)
				if let days = _certificate.daysLeft, !_trust.status(of: _certificate).isBad {
					Text(verbatim: .localized("Expires in %@", arguments: _certificate.expiration?.expirationInfo().formatted ?? ""))
						.font(.subheadline)
						.foregroundStyle(days < 14 ? .orange : .secondary)
						.padding(.leading, 58)
						.padding(.bottom, 4)
				}
			}
		} else {
			HStack(spacing: 14) {
				SymbolTile(symbol: "checkmark.seal.fill", color: .gray)
				VStack(alignment: .leading, spacing: 2) {
					Text(.localized("Certificates")).font(.headline)
					Text(.localized("You need one to sign apps.")).font(.subheadline).foregroundStyle(.secondary)
				}
			}
			.padding(.vertical, 4)
		}
	}

	private func _row(_ tab: AppTab, text: String, count: Int) -> some View {
		HStack(spacing: 14) {
			SymbolTile(symbol: tab.symbol + ".fill")
			VStack(alignment: .leading, spacing: 2) {
				Text(tab.title).font(.headline)
				Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			if count > 0 {
				Text(count, format: .number).foregroundStyle(.secondary)
			}
		}
		.padding(.vertical, 4)
	}
}
