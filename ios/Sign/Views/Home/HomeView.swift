//
//  HomeView.swift
//  Sign
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
/// The apps that are waiting to be signed.
struct HomeView: View {
	@State private var _importer = AppImporter()
	@State private var _sheets = AppSheets()
	@State private var _isAddingCertificate = false
	@State private var _searchText = ""

	@State private var _editMode: EditMode = .inactive
	@State private var _selected: Set<String> = []
	@State private var _bulk: BulkSelection?
	@State private var _isDeletingSelected = false

	@Namespace private var _namespace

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
		_apps.filter { _searchText.isEmpty || ($0.name ?? "").localizedCaseInsensitiveContains(_searchText) }
	}

	// MARK: Body
	var body: some View {
		NavigationStack {
			Group {
				if _apps.isEmpty {
					_welcome
				} else {
					_list
				}
			}
			.background(Color(uiColor: .systemGroupedBackground))
			.navigationTitle(_apps.isEmpty ? "" : .localized("Sign"))
			.toolbar { _toolbar }
			.animation(.smooth, value: _apps.isEmpty)
		}
		.appImporter($_importer)
		.appSheets($_sheets, namespace: _namespace)
		.sheet(isPresented: $_isAddingCertificate) { CertificatesAddView() }
		.fullScreenCover(item: $_bulk, onDismiss: _stopSelecting) { bulk in
			BulkSigningView(apps: bulk.apps)
		}
	}

	private func _stopSelecting() {
		withAnimation {
			_editMode = .inactive
			_selected = []
		}
	}
}

/// Apps that were selected in a list.
struct BulkSelection: Identifiable {
	let id = UUID()
	let apps: [AppInfoPresentable]
}

// MARK: - Extension: View (Start)
extension HomeView {
	private var _welcome: some View {
		ScrollView {
			VStack(spacing: 0) {
				Button { _importer.isChoosingFiles = true } label: {
					GlassTile(symbol: "arrow.down.app", size: 148)
				}
				.buttonStyle(.plain)
				.accessibilityLabel(Text(.localized("Choose an App")))

				Text(.localized("Choose an app to sign"))
					.font(.title.weight(.semibold))
					.multilineTextAlignment(.center)
					.padding(.top, 28)
				Text(.localized("Pick an IPA file, paste a link, or find an app in the store."))
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
					.padding(.top, 6)

				Button { _importer.isChoosingFiles = true } label: {
					Text(.localized("Choose File…")).fontWeight(.semibold).frame(minWidth: 180)
				}
				.prominent()
				.controlSize(.large)
				.padding(.top, 28)

				HStack(spacing: 10) {
					Button(.localized("Link"), systemImage: "link") { _importer.isEnteringLink = true }
					Button(.localized("Store"), systemImage: "bag") { Router.shared.tab = .store }
				}
				.glassButton()
				.controlSize(.large)
				.padding(.top, 12)

				if _certificates.isEmpty {
					_certificatePrompt.surface().padding(.top, 44)
				}
			}
			.frame(maxWidth: 420)
			.padding(.horizontal, 24)
			.padding(.top, 56)
			.padding(.bottom, 24)
			.frame(maxWidth: .infinity)
		}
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
extension HomeView {
	private var _list: some View {
		List(selection: $_selected) {
			if _certificates.isEmpty {
				Section { _certificatePrompt.padding(.vertical, 4) }
			}
			NBSection(.localized("Ready to Sign")) {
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

	private func _row(_ app: Imported) -> some View {
		AppRow(app: app, open: _editMode.isEditing ? nil : { _sheets.signing = AnyApp(base: app) }) {
			Text([app.version ?? "", app.date?.relativeText ?? ""].dotted)
		} trailing: {
			Button(.localized("Sign")) { _sheets.signing = AnyApp(base: app) }
				.fontWeight(.medium)
				.prominent()
				.accessibilityLabel(Text(verbatim: .localized("Sign %@", arguments: app.name ?? "")))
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

	@ViewBuilder
	private func _actions(for app: Imported) -> some View {
		Button(.localized("Sign & Install"), systemImage: "arrow.down.app") {
			_sheets.signing = AnyApp(base: app, signAndInstall: true)
		}
		Divider()
		Button(.localized("Get Info"), systemImage: "info.circle") { _sheets.info = AnyApp(base: app) }
		Button(.localized("Frameworks & Dylibs"), systemImage: "cube") { _sheets.dylibs = AnyApp(base: app) }
		Button(.localized("Export IPA"), systemImage: "square.and.arrow.up") {
			_sheets.install = AnyApp(base: app, archive: true)
		}
		Button(.localized("Install Without Signing"), systemImage: "square.and.arrow.down") {
			_sheets.install = AnyApp(base: app)
		}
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
				Button(.localized("Sign")) {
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
			BarItem(placement: .topBarLeading) {
				Button(.localized("Select")) { withAnimation { _editMode = .active } }
			}
			BarItem(placement: .topBarTrailing) {
				Menu {
					Button(.localized("Choose File…"), systemImage: "folder") { _importer.isChoosingFiles = true }
					Button(.localized("Download from Link…"), systemImage: "link") { _importer.isEnteringLink = true }
					Button(.localized("Browse the Store"), systemImage: "bag") { Router.shared.tab = .store }
				} label: {
					Label(.localized("Add App"), systemImage: "plus")
				}
			}
		}
	}
}
