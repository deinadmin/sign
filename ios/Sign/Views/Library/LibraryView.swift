//
//  LibraryView.swift
//  Sign
//

import SwiftUI
import CoreData
import NimbleViews

/// The two kinds of apps in the library.
enum Shelf: String, CaseIterable {
	case downloaded, signed

	var title: String {
		switch self {
		case .downloaded: .localized("Imported")
		case .signed: .localized("Signed")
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
/// All apps on this device: the ones that wait to be signed, and the ones that are ready to install.
struct LibraryView: View {
	@Environment(\.horizontalSizeClass) private var _horizontalSizeClass
	@ObservedObject private var _router = Router.shared

	@State private var _state = LibraryState()
	@Namespace private var _namespace

	// MARK: Fetch
	@FetchRequest(entity: Imported.entity(), sortDescriptors: [], animation: .snappy)
	private var _downloaded: FetchedResults<Imported>

	@FetchRequest(entity: Signed.entity(), sortDescriptors: [], animation: .snappy)
	private var _signed: FetchedResults<Signed>

	/// Before the first app there is nothing to switch, only the ways to add one.
	private var _isEmpty: Bool { _downloaded.isEmpty && _signed.isEmpty }
	private var _shelf: Shelf { _isEmpty ? .downloaded : _router.shelf }

	// MARK: Body
	var body: some View {
		NavigationStack {
			// The lists change at once, and `PageSlide` moves what is in them. If they moved themselves, the title of the page would disappear.
			ZStack {
				switch _shelf {
				case .downloaded:
					DownloadedAppsView(state: $_state, namespace: _namespace, isLibraryEmpty: _isEmpty).transition(.identity)
				case .signed:
					SignedAppsView(state: $_state, namespace: _namespace).transition(.identity)
				}
			}
			.frame(maxWidth: .infinity, maxHeight: .infinity)
			.background { PageSlide(page: Shelf.allCases.firstIndex(of: _shelf) ?? 0) }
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
			if new > count, !_state.editMode.isEditing { _router.shelf = .downloaded }
		}
	}

	private func _stopSelecting() {
		withAnimation { _state.stopSelecting() }
	}

	private var _switch: some View {
		SegmentedSwitch(
			title: .localized("Library"),
			options: [
				.init(value: Shelf.downloaded, title: _title(.downloaded, count: _downloaded.count)),
				.init(value: Shelf.signed, title: _title(.signed, count: _signed.count))
			],
			selection: $_router.shelf
		)
		.disabled(_state.editMode.isEditing)
		.barCapsule()
		.frame(maxWidth: 420)
		.padding(.horizontal, 16)
		// The title bar and the search field above already have the same space at their bottom.
		.padding(.bottom, 10)
	}

	private func _title(_ shelf: Shelf, count: Int) -> String {
		count > 0 ? "\(shelf.title) (\(count.formatted()))" : shelf.title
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

/// The title bar of both lists: select apps, then do something with all of them.
struct SelectionToolbar: ToolbarContent {
	@Binding var state: LibraryState
	let isEmpty: Bool
	/// What the main button does, "Sign" or "Install".
	let title: String
	let action: () -> Void
	let delete: () -> Void

	@State private var _isDeleting = false

	var body: some ToolbarContent {
		if state.editMode.isEditing {
			BarItem(placement: .topBarLeading) {
				DeleteButton { _isDeleting = true }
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
					}
			}
			BarItem(placement: .topBarTrailing) {
				Button(title, action: action)
					.fontWeight(.semibold)
					.prominent()
					.disabled(state.selected.isEmpty)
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
