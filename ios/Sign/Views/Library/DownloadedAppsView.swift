//
//  DownloadedAppsView.swift
//  Sign
//

import SwiftUI
import CoreData

// MARK: - View
/// The apps that are waiting to be signed.
struct DownloadedAppsView: View {
	@Binding var state: LibraryState
	let namespace: Namespace.ID
	/// Next to the list that is open, while the finger moves. That one has the buttons in the title bar.
	var isPreview = false
	/// There are no signed apps either.
	let isLibraryEmpty: Bool

	@ObservedObject private var _downloads = DownloadManager.shared
	@State private var _isAddingCertificate = false

	// MARK: Fetch
	@FetchRequest(
		entity: Imported.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Imported.date, ascending: false)],
		animation: .snappy
	) private var _apps: FetchedResults<Imported>

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _found: [Imported] {
		_apps.filter { state.searchText.isEmpty || ($0.name ?? "").localizedCaseInsensitiveContains(state.searchText) }
	}

	/// They become apps of this list.
	private var _running: [RunningActivity] {
		_downloads.downloads
			.filter { state.searchText.isEmpty || ($0.name ?? $0.fileName).localizedCaseInsensitiveContains(state.searchText) }
			.map(RunningActivity.download)
	}

	// MARK: Body
	var body: some View {
		Group {
			if _apps.isEmpty, _downloads.downloads.isEmpty {
				_empty
			} else {
				_list
			}
		}
		.toolbar {
			if !isPreview {
				SelectionToolbar(state: $state, isEmpty: _apps.isEmpty, title: .localized("Sign")) {
					state.bulkSigning = BulkSelection(apps: _apps.filter { state.selected.contains($0.uuid ?? "") })
				} delete: {
					for app in _apps where state.selected.contains(app.uuid ?? "") { Storage.shared.deleteApp(for: app) }
				}
			}
		}
		.sheet(isPresented: $_isAddingCertificate) { CertificatesAddView() }
	}
}

// MARK: - Extension: View (Start)
extension DownloadedAppsView {
	private var _empty: some View {
		CenteredPage {
			EmptyState(
				title: isLibraryEmpty ? .localized("No Apps Yet") : .localized("No Imported Apps"),
				symbol: "square.stack",
				text: isLibraryEmpty
					? .localized("Your library is empty. Where should the first app come from?")
					: .localized("Where should the next app come from?")
			) {
				VStack(spacing: 10) {
					Button { Router.shared.tab = .store } label: { _option(.localized("Browse the Store"), symbol: "bag") }
						.prominent()
					Button { state.importer.isChoosingFiles = true } label: { _option(.localized("Import from Files"), symbol: "folder") }
						.glassButton()
					Button { state.importer.isEnteringLink = true } label: { _option(.localized("Download from URL"), symbol: "link") }
						.glassButton()
				}
				.controlSize(.large)
			}
		}
	}

	/// All of them are equally wide.
	private func _option(_ title: String, symbol: String) -> some View {
		Label(title, systemImage: symbol).fontWeight(.semibold).frame(maxWidth: 260)
	}

	private var _certificatePrompt: some View {
		HStack(spacing: 14) {
			SymbolTile(symbol: "checkmark.seal.fill", color: .gray)
			VStack(alignment: .leading, spacing: 2) {
				Text(.localized("No Certificate")).fontWeight(.semibold)
				Text(.localized("You need one to sign apps."))
					.font(.subheadline)
					.foregroundStyle(.secondary)
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			Button(.localized("Add")) { _isAddingCertificate = true }.glassButton()
		}
	}
}

// MARK: - Extension: View (Apps)
extension DownloadedAppsView {
	private var _list: some View {
		AppCollection(
			apps: _found,
			state: $state,
			notice: _certificates.isEmpty ? _certificatePrompt : nil,
			running: _running,
			row: _row
		)
		.animation(.smooth, value: _downloads.downloads.map(\.id))
	}

	private func _row(_ app: Imported) -> some View {
		AppRow(app: app, open: state.editMode.isEditing ? nil : { state.sheets.signing = AnyApp(base: app) }) {
			Text([app.version ?? "", app.date?.relativeText ?? ""].dotted)
		} trailing: {
			Button(.localized("Sign")) { state.sheets.signing = AnyApp(base: app) }
				.fontWeight(.medium)
				.prominent()
				.accessibilityLabel(Text(verbatim: .localized("Sign %@", arguments: app.name ?? "")))
		}
		.compatMatchedTransitionSource(id: app.uuid ?? "", ns: namespace)
		.actionMenu {
			if !state.editMode.isEditing { _actions(for: app) }
		}
	}

	@ViewBuilder
	private func _actions(for app: Imported) -> some View {
		Button(.localized("Sign & Install"), systemImage: "arrow.down.app") {
			state.sheets.signing = AnyApp(base: app, signAndInstall: true)
		}
		Divider()
		Button(.localized("Get Info"), systemImage: "info.circle") { state.sheets.info = AnyApp(base: app) }
		Button(.localized("Frameworks & Dylibs"), systemImage: "cube") { state.sheets.dylibs = AnyApp(base: app) }
		Button(.localized("Export IPA"), systemImage: "square.and.arrow.up") {
			state.sheets.install = AnyApp(base: app, archive: true)
		}
		Button(.localized("Install Without Signing"), systemImage: "square.and.arrow.down") {
			state.sheets.install = AnyApp(base: app)
		}
		Divider()
		DeleteButton { state.sheets.deleting = AnyApp(base: app) }
	}
}
