//
//  AppRow.swift
//  Sign
//

import SwiftUI

/// A row with an app: icon, name, detail and what can be done with it.
struct AppRow<Detail: View, Trailing: View>: View {
	let app: AppInfoPresentable
	/// Nil while apps are being selected. The list handles the taps then.
	let open: (() -> Void)?
	@ViewBuilder var detail: Detail
	@ViewBuilder var trailing: Trailing

	var body: some View {
		HStack(spacing: 8) {
			if let open {
				Button(action: open) { _label }.buttonStyle(.plain)
				trailing
			} else {
				_label
			}
		}
		.padding(.vertical, 4)
		.liftsWholeRow()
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

// MARK: - Sheets

/// What is open above a list of apps.
struct AppSheets {
	var info: AnyApp?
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
