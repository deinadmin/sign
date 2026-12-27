//
//  BulkSigningView.swift
//  Ksign
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
/// Signs several apps one after the other, all with the same certificate.
struct BulkSigningView: View {
	@Environment(\.dismiss) private var dismiss
	@AppStorage("sign.selectedCert") private var _certificate: Int = 0

	private struct Item: Identifiable {
		let id: String
		let app: AppInfoPresentable
		let title: String
		let icon: UIImage?
		var options: Options
		var status: Status = .waiting
	}

	private enum Status: Equatable {
		case waiting, signing, done, failed(String)
	}

	@State private var _items: [Item]
	@State private var _isSigning = false
	@State private var _isDone = false

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _selectedCertificate: CertificatePair? {
		_certificates.indices.contains(_certificate) ? _certificates[_certificate] : nil
	}

	init(apps: [AppInfoPresentable]) {
		__items = State(initialValue: apps.map { app in
			Item(
				id: app.uuid ?? UUID().uuidString,
				app: app,
				title: app.name ?? .localized("Unknown"),
				icon: AppIcons.image(for: app),
				options: OptionsManager.shared.options
			)
		})
	}

	// MARK: Body
	var body: some View {
		NBNavigationView(.localized("Sign %lld Apps", arguments: _items.count), displayMode: .inline) {
			Form {
				Section {
					ForEach($_items) { $item in
						if _isSigning || _isDone {
							_row(item)
						} else {
							NavigationLink { _editor($item) } label: { _row(item) }
						}
					}
				} footer: {
					if !_isSigning, !_isDone {
						Text(.localized("Tap an app to change its name, tweaks or options."))
					}
				}
			}
			.scrollContentBackground(.hidden)
			.background(Color(uiColor: .systemGroupedBackground))
			.column(640)
			.toolbar {
				if !_isSigning {
					NBToolbarButton(role: _isDone ? .close : .cancel)
				}
			}
			.bottomBar {
				if _isDone {
					Button {
						Router.shared.showLibrary(.signed)
						dismiss()
					} label: {
						Text(.localized("Show Signed Apps")).fontWeight(.semibold).frame(maxWidth: .infinity)
					}
					.prominent()
					.controlSize(.large)
					.frame(maxWidth: 420)
					.padding(.horizontal, 20)
					.padding(.vertical, 12)
				} else if !_isSigning {
					SignBar(
						needsCertificate: _items.contains { !$0.options.doAdhocSigning && !$0.options.onlyModify },
						sign: { Task { await _sign() } }
					)
				}
			}
			.animation(.smooth, value: _isSigning)
		}
		.interactiveDismissDisabled(_isSigning)
	}
}

// MARK: - Extension: View
extension BulkSigningView {
	private func _row(_ item: Item) -> some View {
		HStack(spacing: 14) {
			Group {
				if let icon = item.icon {
					Image(uiImage: icon).appIconStyle(size: 44)
				} else {
					Image("App_Unknown").appIconStyle(size: 44)
				}
			}
			VStack(alignment: .leading, spacing: 2) {
				Text(item.options.appName ?? item.title).fontWeight(.medium).lineLimit(1)
				switch item.status {
				case .waiting: EmptyView()
				case .signing: Text(.localized("Signing…")).foregroundStyle(.secondary)
				case .done: Text(.localized("Signed")).foregroundStyle(.secondary)
				case .failed(let problem): Text(verbatim: problem).foregroundStyle(.red).lineLimit(3)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			switch item.status {
			case .waiting: EmptyView()
			case .signing: ProgressView()
			case .done: Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(.green)
			case .failed: Image(systemName: "exclamationmark.circle.fill").font(.title3).foregroundStyle(.red)
			}
		}
		.padding(.vertical, 4)
	}

	private func _editor(_ item: Binding<Item>) -> some View {
		let app = item.wrappedValue.app
		return Form {
			Section {
				_field(.localized("Name"), text: item.options.appName, original: app.name)
				_field(.localized("Bundle ID"), text: item.options.appIdentifier, original: app.identifier)
				_field(.localized("Version"), text: item.options.appVersion, original: app.version)
			}
			NBSection(.localized("Tweaks")) {
				TweakToggles(options: item.options)
			}
			Section {
				NavigationLink(.localized("Dylibs")) {
					SigningDylibView(app: app, options: item.options.optional())
				}
				NavigationLink(.localized("Frameworks & PlugIns")) {
					SigningFrameworksView(app: app, options: item.options.optional())
				}
			}
			SigningOptionsView(options: item.options, temporaryOptions: OptionsManager.shared.options)
		}
		.navigationTitle(item.wrappedValue.title)
		.navigationBarTitleDisplayMode(.inline)
	}

	private func _field(_ title: String, text: Binding<String?>, original: String?) -> some View {
		LabeledContent(title) {
			TextField(title, text: Binding(
				get: { text.wrappedValue ?? "" },
				set: { text.wrappedValue = $0.isEmpty || $0 == original ? nil : $0 }
			), prompt: Text(verbatim: original ?? ""))
			.multilineTextAlignment(.trailing)
			.textInputAutocapitalization(.never)
			.autocorrectionDisabled()
		}
	}
}

// MARK: - Extension: Actions
extension BulkSigningView {
	@MainActor
	private func _sign() async {
		_isSigning = true
		for index in _items.indices {
			withAnimation { _items[index].status = .signing }
			let item = _items[index]
			let error = await withCheckedContinuation { continuation in
				FR.signPackageFile(item.app, using: item.options, icon: nil, certificate: _selectedCertificate) {
					continuation.resume(returning: $0)
				}
			}
			withAnimation {
				_items[index].status = error.map { .failed($0.localizedDescription) } ?? .done
			}
			if error == nil, item.options.removeApp, !item.app.isSigned {
				Storage.shared.deleteApp(for: item.app)
			}
		}
		UINotificationFeedbackGenerator().notificationOccurred(.success)
		_isSigning = false
		_isDone = true
	}
}
