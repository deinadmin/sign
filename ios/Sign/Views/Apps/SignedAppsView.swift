//
//  SignedAppsView.swift
//  Sign
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
/// Signed apps, ready to install again.
struct SignedAppsView: View {
	@ObservedObject private var _trust = CertificateTrust.shared

	@State private var _sheets = AppSheets()
	@State private var _searchText = ""

	@State private var _editMode: EditMode = .inactive
	@State private var _selected: Set<String> = []
	@State private var _bulk: BulkSelection?
	@State private var _isDeletingSelected = false

	@Namespace private var _namespace

	// MARK: Fetch
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .snappy
	) private var _apps: FetchedResults<Signed>

	private var _found: [Signed] {
		_apps.filter { _searchText.isEmpty || ($0.name ?? "").localizedCaseInsensitiveContains(_searchText) }
	}

	// MARK: Body
	var body: some View {
		NavigationStack {
			Group {
				if _apps.isEmpty {
					EmptyState(
						title: .localized("No Signed Apps"),
						symbol: "square.stack",
						text: .localized("Apps you sign are kept here, ready to install again.")
					) {
						Button(.localized("Sign an App")) { Router.shared.tab = .sign }
							.prominent()
							.controlSize(.large)
					}
				} else {
					_list
				}
			}
			.background(Color(uiColor: .systemGroupedBackground))
			.navigationTitle(.localized("Apps"))
			.toolbar { _toolbar }
		}
		.appSheets($_sheets, namespace: _namespace)
		.sheet(item: $_bulk, onDismiss: _stopSelecting) { bulk in
			BulkInstallPreviewView(apps: bulk.apps)
		}
	}

	private func _stopSelecting() {
		withAnimation {
			_editMode = .inactive
			_selected = []
		}
	}
}

// MARK: - Extension: View
extension SignedAppsView {
	private var _list: some View {
		List(selection: $_selected) {
			NBSection(.localized("Signed Apps")) {
				ForEach(_found, id: \.uuid) { app in
					_row(app).tag(app.uuid ?? "")
				}
			}
		}
		.listStyle(.insetGrouped)
		.scrollContentBackground(.hidden)
		.column()
		.environment(\.editMode, $_editMode)
		.searchable(text: $_searchText)
		.overlay {
			if _found.isEmpty, !_searchText.isEmpty {
				EmptyState(title: .localized("No Results"), symbol: "magnifyingglass", text: _searchText)
			}
		}
	}

	private func _row(_ app: Signed) -> some View {
		AppRow(app: app, open: _editMode.isEditing ? nil : { _sheets.info = AnyApp(base: app) }) {
			_detail(app)
		} trailing: {
			Button(.localized("Install")) { _sheets.install = AnyApp(base: app) }
				.fontWeight(.medium)
				.prominent()
				.accessibilityLabel(Text(verbatim: .localized("Install %@", arguments: app.name ?? "")))
		}
		.compatMatchedTransitionSource(id: app.uuid ?? "", ns: _namespace)
		.swipeActions {
			if !_editMode.isEditing {
				Button(.localized("Delete"), systemImage: "trash") { _sheets.deleting = AnyApp(base: app) }.tint(.red)
			}
		}
		.actionMenu {
			if !_editMode.isEditing { _actions(for: app) }
		}
	}

	/// Problems with the certificate are more important than the date.
	@ViewBuilder
	private func _detail(_ app: Signed) -> some View {
		if let cert = app.certificate, _trust.status(of: cert).isBad {
			Text(_trust.status(of: cert).title).foregroundStyle(.red)
		} else if let days = app.certificate?.daysLeft, days < 14 {
			Text(verbatim: .localized("Expires in %@", arguments: app.certificate?.expiration?.expirationInfo().formatted ?? ""))
				.foregroundStyle(.orange)
		} else {
			Text([app.version ?? "", app.date?.relativeText ?? ""].dotted)
		}
	}

	@ViewBuilder
	private func _actions(for app: Signed) -> some View {
		if let id = app.identifier {
			Button(.localized("Open"), systemImage: "arrow.up.forward.app") { UIApplication.openApp(with: id) }
		}
		Button(.localized("Sign Again"), systemImage: "signature") { _sheets.signing = AnyApp(base: app) }
		Button(.localized("Export IPA"), systemImage: "square.and.arrow.up") {
			_sheets.install = AnyApp(base: app, archive: true)
		}
		Divider()
		Button(.localized("Get Info"), systemImage: "info.circle") { _sheets.info = AnyApp(base: app) }
		Button(.localized("Frameworks & Dylibs"), systemImage: "cube") { _sheets.dylibs = AnyApp(base: app) }
		Divider()
		DeleteButton(title: .localized("Delete…")) { _sheets.deleting = AnyApp(base: app) }
	}

	@ToolbarContentBuilder
	private var _toolbar: some ToolbarContent {
		if _editMode.isEditing {
			BarItem(placement: .topBarLeading) {
				DeleteButton { _isDeletingSelected = true }
					.disabled(_selected.isEmpty)
					.confirmationDialog(
						String.localized("Delete %lld apps?", arguments: _selected.count),
						isPresented: $_isDeletingSelected,
						titleVisibility: .visible
					) {
						Button(.localized("Delete"), role: .destructive) {
							for app in _apps where _selected.contains(app.uuid ?? "") { Storage.shared.deleteApp(for: app) }
							_stopSelecting()
						}
					}
			}
			BarItem(placement: .topBarTrailing) {
				Button(.localized("Install")) {
					_bulk = BulkSelection(apps: _apps.filter { _selected.contains($0.uuid ?? "") })
				}
				.fontWeight(.semibold)
				.prominent()
				.disabled(_selected.isEmpty)
			}
			BarItem(placement: .topBarTrailing) {
				Button(.localized("Done"), action: _stopSelecting)
			}
		} else if !_apps.isEmpty {
			BarItem(placement: .topBarTrailing) {
				Button(.localized("Select")) { withAnimation { _editMode = .active } }
			}
		}
	}
}
