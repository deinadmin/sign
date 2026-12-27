//
//  SettingsView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
/// Laid out like the Settings app: the certificate where the account would be, then groups of rows with colored icons.
struct SettingsView: View {
	@AppStorage("sign.selectedCert") private var _selected: Int = 0
	@AppStorage("sign.installationMethod") private var _installationMethod: Int = 0
	@AppStorage("sign.userInterfaceStyle") private var _style: Int = UIUserInterfaceStyle.unspecified.rawValue
	@ObservedObject private var _trust = CertificateTrust.shared
	@ObservedObject private var _sync = SyncManager.shared
	@ObservedObject private var _tweaks = TweakLibrary.shared
	@ObservedObject private var _downloads = DownloadManager.shared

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
			Form {
				Section {
					NavigationLink { CertificatesView() } label: { _certificateCard }
				}

				Section {
					_link(.localized("Signing Options"), symbol: "slider.horizontal.3", color: .gray) { ConfigurationView() }
					_link(
						.localized("Installation"),
						symbol: "arrow.down.app.fill",
						color: .blue,
						value: _installationMethod == 1 ? .localized("idevice") : .localized("Server")
					) { InstallationView() }
					_link(
						.localized("Sync"),
						symbol: "arrow.triangle.2.circlepath",
						color: .green,
						value: _sync.mac ?? .localized("Off")
					) { SyncView() }
				}

				Section {
					_link(.localized("Tweaks"), symbol: "puzzlepiece.extension.fill", color: .purple, value: _count(_tweaks.tweaks.count)) {
						TweaksView()
					}
					_link(.localized("Downloads"), symbol: "arrow.down", color: .blue, value: _count(_downloads.downloads.count)) {
						DownloaderView()
					}
					_link(.localized("Files"), symbol: "folder.fill", color: .cyan) { FilesView() }
				}

				Section {
					_link(
						.localized("Appearance"),
						symbol: "paintbrush.fill",
						color: .indigo,
						value: _style == UIUserInterfaceStyle.unspecified.rawValue ? "" : UIUserInterfaceStyle(rawValue: _style)?.label ?? ""
					) { AppearanceView() }
					_link(.localized("Background & Notifications"), symbol: "bell.badge.fill", color: .red) { AppFeaturesView() }
					_link(.localized("Archive & Extraction"), symbol: "archivebox.fill", color: .orange) { ArchiveView() }
				}

				Section {
					_link(.localized("Logs"), symbol: "text.alignleft", color: .gray) { LogsView(manager: LogsManager.shared) }
					_folder(.localized("Open Documents"), symbol: "doc.fill", url: URL.documentsDirectory)
					_folder(.localized("Open Archives"), symbol: "shippingbox.fill", url: FileManager.default.archives)
				}

				Section {
					_link(.localized("About"), symbol: "info", color: .gray, value: Bundle.main.version) { AboutView() }
					_link(.localized("Reset"), symbol: "arrow.counterclockwise", color: .red) { ResetView() }
				}
			}
			.scrollContentBackground(.hidden)
			.background(Color(uiColor: .systemGroupedBackground))
			.column()
			.navigationTitle(.localized("Settings"))
		}
		.onAppear {
			_tweaks.reload()
			if let _certificate { _trust.check(_certificate) }
		}
	}
}

// MARK: - View extension
extension SettingsView {
	private var _certificateCard: some View {
		HStack(spacing: 14) {
			if let _certificate {
				let status = _trust.status(of: _certificate)
				CertificateSeal(status: status, size: 60)
				VStack(alignment: .leading, spacing: 3) {
					Text(_trust.name(of: _certificate)).font(.title3.weight(.semibold)).lineLimit(2)
					CertificateStatusLabel(status: status)
					if let days = _certificate.daysLeft, !status.isBad {
						Text(verbatim: .localized("Expires in %@", arguments: _certificate.expiration?.expirationInfo().formatted ?? ""))
							.font(.subheadline)
							.foregroundStyle(days < 14 ? .orange : .secondary)
					}
				}
			} else {
				SymbolTile(symbol: "checkmark.seal.fill", color: .gray, size: 60)
				VStack(alignment: .leading, spacing: 3) {
					Text(.localized("Add Certificate")).font(.title3.weight(.semibold))
					Text(.localized("You need one to sign apps.")).font(.subheadline).foregroundStyle(.secondary)
				}
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.vertical, 6)
		.accessibilityElement(children: .combine)
	}

	private func _count(_ count: Int) -> String { count > 0 ? count.formatted() : "" }

	private func _link<Page: View>(
		_ title: String,
		symbol: String,
		color: Color,
		value: String = "",
		@ViewBuilder page: @escaping () -> Page
	) -> some View {
		NavigationLink(destination: page) {
			LabeledContent {
				Text(value).lineLimit(1)
			} label: {
				Label(title, systemImage: symbol).labelStyle(.tile(color))
			}
		}
	}

	/// Opens a folder in the Files app.
	private func _folder(_ title: String, symbol: String, url: URL) -> some View {
		Button {
			if let url = url.toSharedDocumentsURL() { UIApplication.open(url) }
		} label: {
			HStack {
				Label(title, systemImage: symbol).labelStyle(.tile(.blue)).foregroundStyle(Color.primary)
				Spacer()
				Image(systemName: "arrow.up.forward")
					.font(.footnote.weight(.semibold))
					.foregroundStyle(.tertiary)
					.accessibilityHidden(true)
			}
			.contentShape(Rectangle())
		}
		.tint(.primary)
	}
}
