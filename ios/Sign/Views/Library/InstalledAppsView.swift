//
//  InstalledAppsView.swift
//  Sign
//

import AltSourceKit
import NukeUI
import SignSync
import SwiftUI

// MARK: - View
/// The apps on this device, the ones with updates first.
struct InstalledAppsView: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@Binding var state: LibraryState
	let namespace: Namespace.ID
	/// Next to the list that is open, while the finger moves. That one has the buttons in the title bar.
	var isPreview = false
	@ObservedObject private var _installed = InstalledApps.shared

	private var _selected: [InstalledApps.Row] { _installed.rows.filter { state.selected.contains($0.id) } }

	private var _found: [InstalledApps.Row] {
		let rows = _installed.rows
		return state.searchText.isEmpty ? rows : rows.filter { $0.app.name.localizedCaseInsensitiveContains(state.searchText) }
	}

	// MARK: Body
	var body: some View {
		_page
			.task { await _installed.readSometimes() }
			.toolbar {
				if !isPreview {
					SelectionToolbar(
						state: $state,
						isEmpty: _installed.rows.isEmpty,
						title: .localized("Update"),
						canAct: _selected.contains(where: \.hasUpdate),
						deleteNote: .localized("This also deletes all data of the apps on this device."),
						canDelete: _canDelete
					) {
						let updates = _selected.filter(\.hasUpdate)
						withAnimation { state.stopSelecting() }
						_installed.update(updates)
					} delete: {
						_delete(_selected)
					}
				}
			}
	}

	/// iOS deletes apps only for a paired computer.
	private func _canDelete() -> Bool {
		let access = DeviceAccess.shared
		if access.isReady { return true }
		if access.hasFile {
			access.askToTurnOn()
		} else {
			UIAlertController.showAlertWithOk(
				title: .localized("Apps Cannot Be Deleted"),
				message: .localized("Sign can only delete apps when “Install Without Asking” is on in Settings → Installation.")
			)
		}
		return false
	}

	private func _delete(_ rows: [InstalledApps.Row]) {
		Task {
			let problems = await _installed.uninstall(rows.map(\.id))
			let failed = rows.filter { problems[$0.id] != nil }
			guard let first = failed.first, let problem = problems[first.id] else { return }
			UIAlertController.showAlertWithOk(
				title: failed.count == 1
					? .localized("“%@” Could Not Be Deleted", arguments: first.app.name)
					: .localized("%lld Apps Could Not Be Deleted", arguments: failed.count),
				message: failed.count == 1
					? DeviceAccess.explain(problem)
					: failed.map(\.app.name).formatted(.list(type: .and)) + "\n\n" + DeviceAccess.explain(problem)
			)
		}
	}

	@ViewBuilder
	private var _page: some View {
		if _installed.rows.isEmpty {
			CenteredPage {
				EmptyState(
					title: .localized("No Installed Apps"),
					symbol: "arrow.down.app",
					text: .localized("Apps you install with Sign appear here, together with their updates.")
				) {
					Button(.localized("Show Signed Apps")) { Router.shared.shelf = .signed }
						.prominent()
						.controlSize(.large)
				}
			}
		} else {
			Group {
				if horizontalSizeClass.showsAppGrid { _grid } else { _list }
			}
			.refreshable {
				_installed.check()
				SyncManager.shared.sync()
				async let sources: Void = SourcesViewModel.shared.refresh()
				if DeviceAccess.shared.isReady { try? await _installed.read() }
				await sources
			}
			.overlay {
				if _found.isEmpty {
					EmptyState(title: .localized("No Results"), symbol: "magnifyingglass", text: state.searchText)
				}
			}
			.animation(.snappy, value: _found.map(\.id))
		}
	}

	/// Nil while apps are being selected. The list handles the taps then.
	private func _open(_ row: InstalledApps.Row) -> (() -> Void)? {
		state.editMode.isEditing ? nil : { state.sheets.installed = row }
	}

	private var _list: some View {
		List(selection: $state.selected) {
			Section {
				ForEach(_found) { row in
					InstalledRow(row: row, open: _open(row))
						.padding(.vertical, 4)
						.liftsWholeRow()
						.compatMatchedTransitionSource(id: row.id, ns: namespace)
						.modifier(_Actions(row: row, open: _open(row)))
						.tag(row.id)
				}
			}
			.listRowInsets(EdgeInsets(top: 15, leading: 20, bottom: 15, trailing: 20))
			.listSectionSeparator(.hidden, edges: .top)
		}
		.listStyle(.plain)
		.scrollContentBackground(.hidden)
		.column()
		.environment(\.editMode, $state.editMode)
	}

	private var _grid: some View {
		ScrollView {
			LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: 2), spacing: 12) {
				ForEach(_found) { row in
					InstalledRow(row: row, open: _open(row))
						// The checkmark is there.
						.padding(.trailing, state.editMode.isEditing ? 36 : 0)
						.surface()
						.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 22, style: .continuous))
						.compatMatchedTransitionSource(id: row.id, ns: namespace)
						.modifier(_Actions(row: row, open: _open(row)))
						.overlay {
							if state.editMode.isEditing {
								SelectionCover(id: row.id, name: row.app.name, selected: $state.selected)
							}
						}
				}
			}
			.padding(.horizontal, 20)
			.padding(.vertical, 12)
			.frame(maxWidth: 1100)
			.frame(maxWidth: .infinity)
		}
	}
}

// MARK: - Row

private struct InstalledRow: View {
	let row: InstalledApps.Row
	let open: (() -> Void)?
	/// Icons can arrive later.
	@ObservedObject private var _installed = InstalledApps.shared

	var body: some View {
		HStack(spacing: 8) {
			if let open { Button(action: open) { _label }.buttonStyle(.plain) } else { _label }
			if _installed.deleting.contains(row.id) {
				ProgressView()
			} else if open == nil {
				EmptyView()
			} else if row.hasUpdate, let app = row.match?.app {
				DownloadButtonView(app: app) { InstalledApps.shared.update(row) }
			} else {
				Button(.localized("Open")) { UIApplication.openApp(with: row.id) }
					.fontWeight(.medium)
					.prominent()
					.accessibilityLabel(Text(verbatim: .localized("Open %@", arguments: row.app.name)))
			}
		}
	}

	private var _label: some View {
		HStack(spacing: 14) {
			_icon
			VStack(alignment: .leading, spacing: 2) {
				Text(verbatim: row.app.name).fontWeight(.medium).lineLimit(1)
				Text(verbatim: _detail)
					.font(.subheadline)
					.foregroundStyle(.secondary)
					.lineLimit(2)
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.contentShape(Rectangle())
	}

	private var _version: String { row.app.mark.version ?? row.app.version }

	private var _detail: String {
		guard row.hasUpdate, let new = row.match?.app.currentVersion else { return [_version, row.source ?? ""].dotted }
		return ["\(_version) → \(new)", row.source ?? ""].dotted
	}

	@ViewBuilder
	private var _icon: some View {
		if let icon = _installed.icon(of: row.id) {
			Image(uiImage: icon).appIconStyle(size: 48)
		} else {
			LazyImage(url: row.match?.app.iconURL) { state in
				if let image = state.image { image.appIconStyle(size: 48) } else { Image("App_Unknown").appIconStyle(size: 48) }
			}
			.processors([.resize(width: 48)])
		}
	}
}

private struct _Actions: ViewModifier {
	let row: InstalledApps.Row
	let open: (() -> Void)?
	@ObservedObject private var _installed = InstalledApps.shared
	@ObservedObject private var _access = DeviceAccess.shared

	func body(content: Content) -> some View {
		content.actionMenu { if open != nil, !_installed.deleting.contains(row.id) { _items } }
	}

	@ViewBuilder
	private var _items: some View {
		Group {
			Button(.localized("Open"), systemImage: "arrow.up.forward.app") { UIApplication.openApp(with: row.id) }
			Button(.localized("Get Info"), systemImage: "info.circle") { open?() }
			UpdateSourcePicker(row: row)
			if _access.isReady {
				Divider()
				DeleteButton(title: .localized("Delete App")) { row.askToDelete() }
			} else if !_installed.isVerified(row.id) {
				// The others disappear by themselves.
				Divider()
				Button(.localized("Remove from List"), systemImage: "minus.circle") { _installed.remove(row.id) }
			}
		}
	}
}

/// Which source updates come from.
struct UpdateSourcePicker: View {
	let row: InstalledApps.Row
	@ObservedObject private var _installed = InstalledApps.shared

	/// Empty for none.
	private var _choice: Binding<String> {
		Binding {
			row.app.choice ?? row.match?.source.sourceID ?? ""
		} set: {
			_installed.choose($0, for: row.id)
		}
	}

	var body: some View {
		let sources = _installed.sources(of: row.app)
		if !sources.isEmpty {
			Picker(selection: _choice) {
				ForEach(sources, id: \.url) { source in Text(verbatim: source.name).tag(source.url.sourceID) }
				Text(.localized("No Updates")).tag("")
			} label: {
				Label(.localized("Get Updates From"), systemImage: "arrow.triangle.2.circlepath")
			}
			.pickerStyle(.menu)
		}
	}
}

extension InstalledApps.Row {
	/// Deletes the app from the device after a question.
	@MainActor
	func askToDelete() {
		UIAlertController.showAlertWithCancel(
			title: .localized("Delete “%@”?", arguments: app.name),
			message: .localized("This also deletes all data of the app on this device."),
			actions: [UIAlertAction(title: .localized("Delete"), style: .destructive) { _ in _delete() }]
		)
	}

	@MainActor
	private func _delete() {
		Task {
			guard let problem = await InstalledApps.shared.uninstall([id])[id] else { return }
			UIAlertController.showAlertWithOk(
				title: .localized("“%@” Could Not Be Deleted", arguments: app.name),
				message: DeviceAccess.explain(problem)
			)
		}
	}
}
