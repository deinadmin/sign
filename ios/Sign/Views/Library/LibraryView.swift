//
//  LibraryView.swift
//  Sign
//

import SwiftUI
import CoreData
import NimbleViews

/// The kinds of apps in the library.
enum Shelf: String, CaseIterable {
	case downloaded, signed, installed

	var title: String {
		switch self {
		case .downloaded: .localized("Imported")
		case .signed: .localized("Signed")
		case .installed: .localized("Installed")
		}
	}
}

/// Lives as long as the library, so that nothing closes when the other list appears, for example after a download.
struct LibraryState {
	var importer = AppImporter()
	var sheets = AppSheets()
	var searchText = ""

	var editMode: EditMode = .inactive
	var selected: Set<String> = []
	var bulkSigning: BulkSelection?
	var bulkInstalling: BulkSelection?

	mutating func stopSelecting() {
		editMode = .inactive
		selected = []
	}
}

/// Apps that were selected in a list.
struct BulkSelection: Identifiable {
	let id = UUID()
	let apps: [AppInfoPresentable]
}

// MARK: - View
/// All apps on this device: the ones that wait to be signed, that are ready to install, and that are installed.
struct LibraryView: View {
	@Environment(\.horizontalSizeClass) private var _horizontalSizeClass
	@ObservedObject private var _router = Router.shared
	@ObservedObject private var _installed = InstalledApps.shared

	@State private var _state = LibraryState()
	@State private var _swipe = PageSwipe()
	@Namespace private var _namespace
	/// The same apps are also in the previews, but nothing opens from there.
	@Namespace private var _previews

	// MARK: Fetch
	@FetchRequest(entity: Imported.entity(), sortDescriptors: [], animation: .snappy)
	private var _downloaded: FetchedResults<Imported>

	@FetchRequest(entity: Signed.entity(), sortDescriptors: [], animation: .snappy)
	private var _signed: FetchedResults<Signed>

	/// Before the first app there is nothing to switch, only the ways to add one.
	private var _isEmpty: Bool { _downloaded.isEmpty && _signed.isEmpty && _installed.rows.isEmpty }
	private var _shelf: Shelf { _isEmpty ? .downloaded : _router.shelf }

	// MARK: Body
	var body: some View {
		NavigationStack {
			// The lists change at once, and `PageSlide` moves what is in them. If they moved themselves, the title of the page would disappear.
			ZStack { _page(_shelf, state: $_state) }
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.background {
				PageSlide(
					page: _index,
					count: Shelf.allCases.count,
					isSwipeable: !_isEmpty && !_state.editMode.isEditing && _hasResults,
					swipe: _swipe
				) { page in
					_page(Shelf.allCases[page], state: .constant(_state), isPreview: true)
				}
			}
			// As in the store: only the cards of the iPad need a darker page.
			.background(Color(uiColor: _horizontalSizeClass.showsAppGrid ? .systemGroupedBackground : .systemBackground))
			.topBar {
				if !_isEmpty { _switch.transition(.opacity) }
			}
			.navigationTitle(.localized("Library"))
			.modifier(_Search(text: $_state.searchText, isOn: !_isEmpty))
			.toolbar {
				if !_isEmpty, !_state.editMode.isEditing {
					BarItem(placement: .topBarTrailing) { _addMenu }
				}
			}
			.animation(.smooth, value: _isEmpty)
		}
		.appImporter($_state.importer)
		.appSheets($_state.sheets, namespace: _namespace)
		.fullScreenCover(item: $_state.bulkSigning, onDismiss: _stopSelecting) { bulk in
			BulkSigningView(apps: bulk.apps)
		}
		.sheet(item: $_state.bulkInstalling, onDismiss: _stopSelecting) { bulk in
			BulkInstallPreviewView(apps: bulk.apps)
		}
		// What was added shows up with the downloaded apps.
		.onChange(of: _downloaded.count) { [count = _downloaded.count] new in
			if new > count, !_state.editMode.isEditing, !_installed.isUpdatingSeveral { _router.shelf = .downloaded }
		}
	}

	@ViewBuilder
	private func _page(_ shelf: Shelf, state: Binding<LibraryState>, isPreview: Bool = false) -> some View {
		switch shelf {
		case .downloaded:
			DownloadedAppsView(state: state, namespace: isPreview ? _previews : _namespace, isPreview: isPreview, isLibraryEmpty: _isEmpty)
				.transition(.identity)
		case .signed:
			SignedAppsView(state: state, namespace: isPreview ? _previews : _namespace, isPreview: isPreview).transition(.identity)
		case .installed:
			InstalledAppsView(state: state, namespace: isPreview ? _previews : _namespace, isPreview: isPreview).transition(.identity)
		}
	}

	private var _index: Binding<Int> {
		Binding {
			Shelf.allCases.firstIndex(of: _shelf) ?? 0
		} set: {
			_router.shelf = Shelf.allCases[$0]
		}
	}

	/// The hint that nothing was found lies above the list, and cannot be swiped away with it.
	private var _hasResults: Bool {
		guard !_state.searchText.isEmpty else { return true }
		let names: [String] = switch _shelf {
		case .downloaded: _downloaded.map { $0.name ?? "" }
		case .signed: _signed.map { $0.name ?? "" }
		case .installed: _installed.rows.map(\.app.name)
		}
		return names.isEmpty || names.contains { $0.localizedCaseInsensitiveContains(_state.searchText) }
	}

	private func _stopSelecting() {
		withAnimation { _state.stopSelecting() }
	}

	private var _switch: some View {
		SegmentedSwitch(
			title: .localized("Library"),
			options: Shelf.allCases.map { .init(value: $0, title: $0.title) },
			selection: $_router.shelf,
			swipe: _swipe
		)
		.disabled(_state.editMode.isEditing)
		.barCapsule()
		.frame(maxWidth: 420)
		.padding(.horizontal, 16)
		// The title bar and the search field above already have the same space at their bottom.
		.padding(.bottom, 10)
	}

	private var _addMenu: some View {
		Menu {
			Button(.localized("Choose File…"), systemImage: "folder") { _state.importer.isChoosingFiles = true }
			Button(.localized("Download from Link…"), systemImage: "link") { _state.importer.isEnteringLink = true }
			Button(.localized("Browse the Store"), systemImage: "bag") { _router.tab = .store }
		} label: {
			Label(.localized("Add App"), systemImage: "plus")
		}
	}
}

/// One field for both lists, so that it stays in place when they change.
private struct _Search: ViewModifier {
	@Binding var text: String
	let isOn: Bool

	func body(content: Content) -> some View {
		if isOn { content.searchable(text: $text, placement: .platform()) } else { content }
	}
}

// MARK: - Selection

/// The title bar of the lists: select apps, then do something with all of them.
struct SelectionToolbar: ToolbarContent {
	@Binding var state: LibraryState
	let isEmpty: Bool
	/// What the main button does, "Sign", "Install" or "Update".
	let title: String
	/// False if it can do nothing with the selected apps.
	var canAct = true
	/// What to know before deleting.
	var deleteNote: String?
	/// Asked before the question whether to delete. Says itself why it is not possible.
	var canDelete: () -> Bool = { true }
	let action: () -> Void
	let delete: () -> Void

	@State private var _isDeleting = false

	var body: some ToolbarContent {
		if state.editMode.isEditing {
			BarItem(placement: .topBarLeading) {
				DeleteButton { if canDelete() { _isDeleting = true } }
					.disabled(state.selected.isEmpty)
					.confirmationDialog(
						String.localized("Delete %lld apps?", arguments: state.selected.count),
						isPresented: $_isDeleting,
						titleVisibility: .visible
					) {
						Button(.localized("Delete"), role: .destructive) {
							delete()
							_stop()
						}
					} message: {
						if let deleteNote { Text(verbatim: deleteNote) }
					}
			}
			BarItem(placement: .topBarTrailing) {
				Button(title, action: action)
					.fontWeight(.semibold)
					.prominent()
					.disabled(state.selected.isEmpty || !canAct)
			}
			// Without it, the system can put the main button on one glass surface with "Done" while it is disabled.
			if #available(iOS 26.0, *) {
				ToolbarSpacer(.fixed, placement: .topBarTrailing)
			}
			// Next to the tabs of the iPad there is only space for one of them.
			BarItem(placement: UIDevice.current.userInterfaceIdiom == .pad ? .topBarLeading : .topBarTrailing) {
				Button(.localized("Done"), action: _stop)
			}
		} else if !isEmpty {
			BarItem(placement: .topBarLeading) {
				Button(.localized("Select")) { withAnimation { state.editMode = .active } }
			}
		}
	}

	private func _stop() {
		withAnimation { state.stopSelecting() }
	}
}
