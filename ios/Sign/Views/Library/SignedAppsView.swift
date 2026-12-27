//
//  SignedAppsView.swift
//  Sign
//

import SwiftUI
import CoreData

// MARK: - View
/// Signed apps, ready to install again.
struct SignedAppsView: View {
	@Binding var state: LibraryState
	let namespace: Namespace.ID

	@ObservedObject private var _trust = CertificateTrust.shared

	// MARK: Fetch
	@FetchRequest(
		entity: Signed.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \Signed.date, ascending: false)],
		animation: .snappy
	) private var _apps: FetchedResults<Signed>

	private var _found: [Signed] {
		_apps.filter { state.searchText.isEmpty || ($0.name ?? "").localizedCaseInsensitiveContains(state.searchText) }
	}

	// MARK: Body
	var body: some View {
		Group {
			if _apps.isEmpty {
				_empty
			} else {
				_list
			}
		}
		.toolbar {
			SelectionToolbar(state: $state, isEmpty: _apps.isEmpty, title: .localized("Install")) {
				state.bulkInstalling = BulkSelection(apps: _apps.filter { state.selected.contains($0.uuid ?? "") })
			} delete: {
				for app in _apps where state.selected.contains(app.uuid ?? "") { Storage.shared.deleteApp(for: app) }
			}
		}
	}
}

// MARK: - Extension: View
extension SignedAppsView {
	private var _list: some View {
		List(selection: $state.selected) {
			Section {
				ForEach(_found, id: \.uuid) { app in
					_row(app).tag(app.uuid ?? "")
				}
			}
		}
		.listStyle(.insetGrouped)
		.scrollContentBackground(.hidden)
		.column()
		.environment(\.editMode, $state.editMode)
		.overlay {
			if _found.isEmpty, !state.searchText.isEmpty {
				EmptyState(title: .localized("No Results"), symbol: "magnifyingglass", text: state.searchText)
			}
		}
	}

	private var _empty: some View {
		CenteredPage {
			EmptyState(
				title: .localized("No Signed Apps"),
				symbol: "checkmark.seal",
				text: .localized("Apps you sign are kept here, ready to install again.")
			) {
				Button(.localized("Sign an App")) { Router.shared.shelf = .downloaded }
					.prominent()
					.controlSize(.large)
			}
		}
	}

	private func _row(_ app: Signed) -> some View {
		AppRow(app: app, open: state.editMode.isEditing ? nil : { state.sheets.info = AnyApp(base: app) }) {
			_detail(app)
		} trailing: {
			Button(.localized("Install")) { state.sheets.install = AnyApp(base: app) }
				.fontWeight(.medium)
				.prominent()
				.accessibilityLabel(Text(verbatim: .localized("Install %@", arguments: app.name ?? "")))
		}
		.compatMatchedTransitionSource(id: app.uuid ?? "", ns: namespace)
		.swipeActions {
			if !state.editMode.isEditing {
				Button(.localized("Delete"), systemImage: "trash") { state.sheets.deleting = AnyApp(base: app) }.tint(.red)
			}
		}
		.actionMenu {
			if !state.editMode.isEditing { _actions(for: app) }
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
		Button(.localized("Sign Again"), systemImage: "signature") { state.sheets.signing = AnyApp(base: app) }
		Button(.localized("Export IPA"), systemImage: "square.and.arrow.up") {
			state.sheets.install = AnyApp(base: app, archive: true)
		}
		Divider()
		Button(.localized("Get Info"), systemImage: "info.circle") { state.sheets.info = AnyApp(base: app) }
		Button(.localized("Frameworks & Dylibs"), systemImage: "cube") { state.sheets.dylibs = AnyApp(base: app) }
		Divider()
		DeleteButton(title: .localized("Delete…")) { state.sheets.deleting = AnyApp(base: app) }
	}
}
