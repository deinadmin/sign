//
//  AppRow.swift
//  Sign
//

import SwiftUI
import CoreData

/// A row with an app: icon, name, detail and what can be done with it.
struct AppRow<Detail: View, Trailing: View>: View {
	@Environment(\.isAppGrid) private var isGrid

	let app: AppInfoPresentable
	/// Nil while apps are being selected. The list handles the taps then.
	let open: (() -> Void)?
	@ViewBuilder var detail: Detail
	@ViewBuilder var trailing: Trailing

	var body: some View {
		if isGrid {
			_row
				.surface()
				.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 22, style: .continuous))
		} else {
			_row
				.padding(.vertical, 4)
				.liftsWholeRow()
		}
	}

	private var _row: some View {
		HStack(spacing: 8) {
			if let open {
				Button(action: open) { _label }.buttonStyle(.plain)
				trailing
			} else {
				// The grid shows its checkmark there.
				_label.padding(.trailing, isGrid ? 36 : 0)
			}
		}
	}

	private var _label: some View {
		HStack(spacing: 14) {
			FRAppIconView(app: app, size: 48)
			VStack(alignment: .leading, spacing: 2) {
				Text(app.name ?? .localized("Unknown"))
					.fontWeight(.medium)
					.lineLimit(1)
				detail
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(2)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
	}
}

// MARK: - Collection

private struct AppGridKey: EnvironmentKey {
	static let defaultValue = false
}

extension EnvironmentValues {
	/// Apps are cards in a grid instead of rows in a list.
	var isAppGrid: Bool {
		get { self[AppGridKey.self] }
		set { self[AppGridKey.self] = newValue }
	}
}

extension Optional where Wrapped == UserInterfaceSizeClass {
	/// The iPad shows apps in two columns, unless its window is as narrow as an iPhone.
	var showsAppGrid: Bool { self == .regular && UIDevice.current.userInterfaceIdiom == .pad }
}

/// The apps of the library: a list on the iPhone, two columns on the iPad.
struct AppCollection<App: NSManagedObject & AppInfoPresentable, Notice: View, Row: View>: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass

	let apps: [App]
	@Binding var state: LibraryState
	/// Above the apps, if there is something to say.
	let notice: Notice?
	/// At the very top: apps that are on their way.
	var running: [RunningActivity] = []
	@ViewBuilder let row: (App) -> Row

	var body: some View {
		Group {
			if horizontalSizeClass.showsAppGrid { _grid } else { _list }
		}
		.overlay {
			if apps.isEmpty, running.isEmpty, !state.searchText.isEmpty {
				EmptyState(title: .localized("No Results"), symbol: "magnifyingglass", text: state.searchText)
			}
		}
	}

	/// Those of the table in the store.
	private var _insets: EdgeInsets { EdgeInsets(top: 15, leading: 20, bottom: 15, trailing: 20) }

	private var _list: some View {
		List(selection: $state.selected) {
			if !running.isEmpty {
				Section { ForEach(running) { ActivityRow(activity: $0).padding(.vertical, 4) } }
					.listRowInsets(_insets)
					.listSectionSeparator(.hidden, edges: .top)
			}
			if let notice {
				Section { notice.padding(.vertical, 4) }
					.listRowInsets(_insets)
					.listSectionSeparator(.hidden, edges: .top)
			}
			Section {
				ForEach(apps, id: \.objectID) { app in
					row(app).tag(app.uuid ?? "")
				}
			}
			.listRowInsets(_insets)
			.listSectionSeparator(.hidden, edges: .top)
		}
		.listStyle(.plain)  // like the store
		.scrollContentBackground(.hidden)
		.column()
		.environment(\.editMode, $state.editMode)
	}

	private var _columns: [GridItem] {
		Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2)
	}

	private var _grid: some View {
		ScrollView {
			VStack(spacing: 12) {
				if !running.isEmpty {
					LazyVGrid(columns: _columns, spacing: 12) {
						ForEach(running) { ActivityRow(activity: $0).surface() }
					}
				}
				if let notice { notice.surface() }
				LazyVGrid(columns: _columns, spacing: 12) {
					ForEach(apps, id: \.objectID) { app in
						row(app).overlay {
							if state.editMode.isEditing {
								SelectionCover(id: app.uuid ?? "", name: app.name ?? .localized("Unknown"), selected: $state.selected)
							}
						}
					}
				}
			}
			.padding(.horizontal, 20)
			.padding(.vertical, 12)
			.frame(maxWidth: 1100)
			.frame(maxWidth: .infinity)
		}
		.environment(\.isAppGrid, true)
	}
}

/// Covers the whole card in a grid, so that a tap anywhere selects it.
struct SelectionCover: View {
	@Environment(\.accent) private var accent
	let id: String
	let name: String
	@Binding var selected: Set<String>

	var body: some View {
		let isSelected = selected.contains(id)
		Button {
			if isSelected { selected.remove(id) } else { selected.insert(id) }
		} label: {
			Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
				.font(.title2)
				.foregroundStyle(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(.tertiary))
				.padding(.trailing, 16)
				.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
				.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel(Text(verbatim: name))
		.accessibilityAddTraits(isSelected ? .isSelected : [])
	}
}

// MARK: - Sheets

/// What is open above a list of apps.
struct AppSheets {
	var info: AnyApp?
	var installed: InstalledApps.Row?
	var signing: AnyApp?
	var install: AnyApp?
	var dylibs: AnyApp?
	var deleting: AnyApp?
}

extension View {
	func appSheets(_ sheets: Binding<AppSheets>, namespace: Namespace.ID) -> some View {
		self
			.fullScreenCover(item: sheets.info) { app in
				LibraryInfoView(app: app.base)
					.compatNavigationTransition(id: app.id, ns: namespace)
			}
			.fullScreenCover(item: sheets.installed) { row in
				InstalledInfoView(row: row)
					.compatNavigationTransition(id: row.id, ns: namespace)
			}
			.sheet(item: sheets.install) { app in
				InstallPreviewView(app: app.base, isSharing: app.archive)
			}
			.fullScreenCover(item: sheets.signing) { app in
				SigningView(app: app.base, signAndInstall: app.signAndInstall)
					.compatNavigationTransition(id: app.id, ns: namespace)
			}
			.sheet(item: sheets.dylibs) { app in
				DylibsView(app: app.base)
			}
			.alert(
				String.localized("Delete App?"),
				isPresented: Binding(presence: sheets.deleting),
				presenting: sheets.wrappedValue.deleting
			) { app in
				Button(.localized("Delete"), role: .destructive) {
					withAnimation { Storage.shared.deleteApp(for: app.base) }
				}
				Button(.localized("Cancel"), role: .cancel) {}
			} message: { app in
				Text(verbatim: app.base.isSigned
					? .localized("“%@” is removed from Sign. An installed copy stays on your device.", arguments: app.base.name ?? "")
					: .localized("“%@” is removed from Sign.", arguments: app.base.name ?? "")
				)
			}
	}
}
