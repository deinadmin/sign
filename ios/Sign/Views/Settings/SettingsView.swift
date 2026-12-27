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
struct SettingsView: View {
	@AppStorage("sign.selectedCert") private var _selected: Int = 0
	@AppStorage("sign.installationMethod") private var _installationMethod: Int = 0
	@ObservedObject private var _trust = CertificateTrust.shared
	@ObservedObject private var _sync = SyncManager.shared

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _certificateName: String {
		_certificates.indices.contains(_selected) ? _trust.name(of: _certificates[_selected]) : .localized("None")
	}

	// MARK: Body
	var body: some View {
		NavigationStack {
			Form {
				NBSection(.localized("Signing")) {
					_link(.localized("Certificate"), symbol: "checkmark.seal", value: _certificateName) { CertificatesView() }
					_link(.localized("Signing Options"), symbol: "slider.horizontal.3") { ConfigurationView() }
					_link(
						.localized("Installation"),
						symbol: "arrow.down.app",
						value: _installationMethod == 1 ? .localized("idevice") : .localized("Server")
					) { InstallationView() }
				}

				Section {
					_link(.localized("Sync"), symbol: "arrow.triangle.2.circlepath", value: _sync.mac ?? .localized("Off")) { SyncView() }
				}

				NBSection(.localized("App")) {
					_link(.localized("Appearance"), symbol: "paintbrush") { AppearanceView() }
					_link(.localized("Downloads & Background"), symbol: "arrow.down.circle") { AppFeaturesView() }
					_link(.localized("Archive & Extraction"), symbol: "archivebox") { ArchiveView() }
				}

				NBSection(.localized("Data")) {
					_link(.localized("Logs"), symbol: "text.alignleft") { LogsView(manager: LogsManager.shared) }
					_folder(.localized("Open Documents"), url: URL.documentsDirectory)
					_folder(.localized("Open Archives"), url: FileManager.default.archives)
					_link(.localized("Reset"), symbol: "trash", color: .red) { ResetView() }
				}

				Section {
					_link(.localized("About"), symbol: "info.circle", value: Bundle.main.version) { AboutView() }
				}
			}
			.scrollContentBackground(.hidden)
			.background(Color(uiColor: .systemGroupedBackground))
			.column()
			.navigationTitle(.localized("Settings"))
		}
	}
}

// MARK: - View extension
extension SettingsView {
	private func _link<Page: View>(
		_ title: String,
		symbol: String,
		color: Color? = nil,
		value: String = "",
		@ViewBuilder page: @escaping () -> Page
	) -> some View {
		NavigationLink(destination: page) {
			LabeledContent {
				Text(value).lineLimit(1)
			} label: {
				Label {
					Text(title)
				} icon: {
					Image(systemName: symbol).foregroundStyle(color.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.tint))
				}
			}
		}
	}

	private func _folder(_ title: String, url: URL) -> some View {
		Button {
			if let url = url.toSharedDocumentsURL() { UIApplication.open(url) }
		} label: {
			HStack {
				Label {
					Text(title).foregroundStyle(Color.primary)
				} icon: {
					Image(systemName: "folder")
				}
				Spacer()
				Image(systemName: "arrow.up.forward").font(.footnote.weight(.semibold)).foregroundStyle(Color.secondary.opacity(0.6))
			}
			.contentShape(Rectangle())
		}
	}
}
