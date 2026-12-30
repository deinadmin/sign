//
//  BulkSigningView.swift
//  Ksign
//

import SwiftUI
import CoreData
import NimbleViews
import SignSync

// MARK: - View
/// Signs several apps one after the other, all with the same certificate. Updates are signed like the last time and then installed.
struct BulkSigningView: View {
	@Environment(\.dismiss) private var dismiss
	@AppStorage("sign.selectedCert") private var _certificate: Int = 0
	@ObservedObject private var _trust = CertificateTrust.shared

	private struct Item: Identifiable {
		let id: String
		let app: AppInfoPresentable
		let title: String
		let icon: UIImage?
		var options: Options
		var status: Status = .waiting
		/// The installed app that gets replaced.
		var installed: Installation?
		/// Why an update should not be signed right away.
		var notice: String?
		var signed: Signed?
	}

	private enum Status: Equatable {
		case waiting, signing, done, failed(String)
	}

	@State private var _items: [Item]
	@State private var _isSigning = false
	@State private var _isDone = false
	@State private var _hasAppeared = false
	@State private var _installing: BulkSelection?
	private let _isUpdate: Bool

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _selectedCertificate: CertificatePair? {
		_certificates.indices.contains(_certificate) ? _certificates[_certificate] : nil
	}

	init(updates: [AppUpdates.Item]) {
		_isUpdate = true
		__items = State(initialValue: updates.map { update in
			let recipe = InstalledApps.shared.recipe(for: update.installed.id)
			var options = recipe?.renewed ?? OptionsManager.shared.options
			// With another bundle ID it would be a second app.
			options.appIdentifier = update.installed.id == update.app.identifier ? nil : update.installed.id
			var notice: String?
			if recipe == nil {
				notice = .localized("Sign does not know how this app was signed. Check the tweaks and options before you sign the update.")
			} else if options.injectionFiles.count != recipe?.options.injectionFiles.count {
				notice = .localized("A tweak from the last time is missing. Check the tweaks before you sign the update.")
			}
			return Item(
				id: update.installed.id,
				app: update.app,
				title: update.app.name ?? update.installed.name,
				icon: recipe?.icon.flatMap { UIImage(data: $0) } ?? AppIcons.image(for: update.app),
				options: options,
				installed: update.installed,
				notice: notice
			)
		})
	}

	init(apps: [AppInfoPresentable]) {
		_isUpdate = false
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
		NBNavigationView(.localized(_isUpdate ? "Update %lld Apps" : "Sign %lld Apps", arguments: _items.count), displayMode: .inline) {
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
						if _signed.isEmpty {
							Router.shared.showLibrary(.signed)
							dismiss()
						} else {
							_installing = BulkSelection(apps: _signed)
						}
					} label: {
						Text(_signed.isEmpty ? .localized("Show Signed Apps") : .localized("Install")).fontWeight(.semibold).frame(maxWidth: .infinity)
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
		.sheet(item: $_installing) { BulkInstallPreviewView(apps: $0.apps) }
		.onAppear(perform: _startUpdates)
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
				case .waiting:
					if let notice = _notice(item) { Text(verbatim: notice).font(.footnote).foregroundStyle(.orange) }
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
	/// The updates that can be installed now.
	private var _signed: [Signed] { _isUpdate ? _items.compactMap(\.signed) : [] }

	private func _team(of cert: CertificatePair?) -> String? {
		cert.flatMap { _trust.profile(of: $0)?.TeamIdentifier.first }
	}

	/// iOS only replaces an app with one from the same team.
	private func _certificate(for item: Item) -> CertificatePair? {
		guard let team = item.installed?.mark.team, team != _team(of: _selectedCertificate) else { return _selectedCertificate }
		return _certificates.first { _team(of: $0) == team && !_trust.status(of: $0).isBad && _trust.fits($0) != false }
			?? _selectedCertificate
	}

	private func _notice(_ item: Item) -> String? {
		if let installed = item.installed, let team = installed.mark.team, team != _team(of: _certificate(for: item)) {
			return .localized("“%@” was installed with a certificate of another team. iOS will probably refuse the update. If you delete the app first, its data is lost.", arguments: installed.name)
		}
		return item.notice
	}

	/// Signs right away, unless something is different than the last time.
	private func _startUpdates() {
		guard _isUpdate, !_hasAppeared else { return }
		_hasAppeared = true
		Task {
			// The page is still opening.
			try? await Task.sleep(nanoseconds: 700_000_000)
			let isReady = _items.allSatisfy { item in
				_notice(item) == nil && (
					item.options.doAdhocSigning || item.options.onlyModify
						|| _certificate(for: item).map { !_trust.status(of: $0).isBad } == true
				)
			}
			if isReady, !_isSigning, !_isDone { await _sign() }
		}
	}

	@MainActor
	private func _sign() async {
		guard !_isSigning else { return }
		_isSigning = true
		for index in _items.indices {
			withAnimation { _items[index].status = .signing }
			let item = _items[index]
			let error = await withCheckedContinuation { continuation in
				FR.signPackageFile(item.app, using: item.options, icon: _icon(for: item), certificate: _certificate(for: item)) {
					continuation.resume(returning: $0)
				}
			}
			withAnimation {
				_items[index].status = error.map { .failed($0.localizedDescription) } ?? .done
			}
			if error == nil, _isUpdate { _items[index].signed = Storage.shared.latestSigned }
			if error == nil, !_isUpdate, item.options.removeApp, !item.app.isSigned {
				Storage.shared.deleteApp(for: item.app)
			}
		}
		if _isUpdate {
			// Nobody asked for the copies the updates were made from. Two installed apps can come from the same one.
			let failed = Set(_items.filter { $0.signed == nil }.compactMap(\.app.uuid))
			var deleted = failed
			for item in _items where !item.app.isSigned {
				if let id = item.app.uuid, deleted.insert(id).inserted { Storage.shared.deleteApp(for: item.app) }
			}
		}
		UINotificationFeedbackGenerator().notificationOccurred(.success)
		_isSigning = false
		_isDone = true
		if !_signed.isEmpty { _installing = BulkSelection(apps: _signed) }
	}

	/// Only if it is not the one in the app.
	private func _icon(for item: Item) -> UIImage? {
		item.installed.flatMap { InstalledApps.shared.recipe(for: $0.id)?.icon }.flatMap { UIImage(data: $0) }
	}
}
