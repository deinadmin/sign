//
//  TweaksView.swift
//  Sign
//

import SwiftUI
import NimbleViews

// MARK: - View
/// The tweaks that can be added to apps.
struct TweaksView: View {
	@ObservedObject private var _library = TweakLibrary.shared
	@State private var _isAdding = false
	@State private var _deleting: URL?

	// MARK: Body
	var body: some View {
		Group {
			if _library.tweaks.isEmpty {
				EmptyState(
					title: .localized("No Tweaks"),
					symbol: "puzzlepiece.extension",
					text: .localized("Add a .dylib, .deb, .framework or .bundle to use it in apps you sign.")
				) {
					Button(.localized("Add Tweak…")) { _isAdding = true }
						.prominent()
						.controlSize(.large)
				}
			} else {
				List {
					Section {
						ForEach(_library.tweaks, id: \.absoluteString) { _row($0) }
					} footer: {
						Text(.localized("Turn them on for an app before you sign it."))
					}
				}
				.listStyle(.insetGrouped)
				.scrollContentBackground(.hidden)
				.column()
			}
		}
		.background(Color(uiColor: .systemGroupedBackground))
		.navigationTitle(.localized("Tweaks"))
		.toolbar {
			BarItem(placement: .topBarTrailing) {
				Button(.localized("Add Tweak"), systemImage: "plus") { _isAdding = true }
			}
		}
		.sheet(isPresented: $_isAdding) {
			FileImporterRepresentableView(allowedContentTypes: [.item], allowsMultipleSelection: true) {
				_library.add($0)
			}
			.ignoresSafeArea()
		}
		.alert(.localized("Delete Tweak?"), isPresented: Binding(presence: $_deleting), presenting: _deleting) { tweak in
			Button(.localized("Delete"), role: .destructive) { withAnimation { _library.delete(tweak) } }
			Button(.localized("Cancel"), role: .cancel) {}
		} message: { _ in
			Text(.localized("Apps you already signed keep the tweak."))
		}
		.onAppear { _library.reload() }
	}

	private func _row(_ tweak: URL) -> some View {
		SymbolRow(
			symbol: TweakLibrary.symbol(for: tweak),
			title: tweak.lastPathComponent,
			detail: tweak.sizeOnDisk.formattedByteCount
		)
		.contentShape(Rectangle())
		.actionMenu {
			Button(.localized("Share"), systemImage: "square.and.arrow.up") {
				UIActivityViewController.show(activityItems: [tweak])
			}
			DeleteButton(title: .localized("Delete…")) { _deleting = tweak }
		}
		.swipeActions {
			Button(.localized("Delete"), systemImage: "trash") { _deleting = tweak }.tint(.red)
		}
	}
}

// MARK: - Toggles
/// Rows to choose the tweaks for an app.
struct TweakToggles: View {
	@ObservedObject private var _library = TweakLibrary.shared
	@State private var _isAdding = false

	@Binding var options: Options

	var body: some View {
		ForEach(_library.tweaks, id: \.absoluteString) { tweak in
			Toggle(isOn: _isOn(tweak)) {
				Label(tweak.lastPathComponent, systemImage: TweakLibrary.symbol(for: tweak)).lineLimit(1)
			}
		}
		Button(.localized("Add Tweak…"), systemImage: "plus") { _isAdding = true }
			.sheet(isPresented: $_isAdding) {
				FileImporterRepresentableView(allowedContentTypes: [.item], allowsMultipleSelection: true) { urls in
					for tweak in _library.add(urls) { _isOn(tweak).wrappedValue = true }
				}
				.ignoresSafeArea()
			}
		if !options.injectionFiles.isEmpty {
			NavigationLink(.localized("Injection")) { SigningInjectionView(options: $options) }
		}
	}

	private func _isOn(_ tweak: URL) -> Binding<Bool> {
		Binding(
			get: { options.injectionFiles.contains { $0.isSameFile(as: tweak) } },
			set: { isOn in
				options.injectionFiles.removeAll { $0.isSameFile(as: tweak) }
				if isOn { options.injectionFiles.append(tweak) }
			}
		)
	}
}
