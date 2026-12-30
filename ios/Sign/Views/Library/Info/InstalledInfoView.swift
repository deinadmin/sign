//
//  InstalledInfoView.swift
//  Sign
//

import AltSourceKit
import NimbleViews
import NukeUI
import SignSync
import SwiftUI

// MARK: - View
/// Everything about an installed app, and what can be done with it.
struct InstalledInfoView: View {
	@Environment(\.dismiss) private var dismiss
	@ObservedObject private var _installed = InstalledApps.shared
	@ObservedObject private var _access = DeviceAccess.shared

	/// As it was when the page was opened.
	private let _first: InstalledApps.Row

	@State private var _details: AppDetails?
	@State private var _isLoading = false
	@State private var _problem: String?
	@State private var _icon: UIImage?
	@State private var _copy: Signed?
	@State private var _signing: AnyApp?
	@State private var _installing: AnyApp?

	init(row: InstalledApps.Row) {
		_first = row
		__details = State(initialValue: InstalledApps.shared.details(of: row.app))
		__copy = State(initialValue: InstalledApps.shared.signedCopy(of: row.id))
		__icon = State(initialValue: InstalledApps.shared.icon(of: row.id))
	}

	private var _row: InstalledApps.Row { _installed.rows.first { $0.id == _first.id } ?? _first }
	private var _isDeleting: Bool { _installed.deleting.contains(_first.id) }

	// MARK: Body
	var body: some View {
		NBNavigationView("", displayMode: .inline) {
			List {
				Section {} header: { _hero }
				_infoSection
				_updateSection
				_signatureSection
				_dataSection
				_contentsSection
				_actionSection
			}
			.scrollContentBackground(.hidden)
			.column(640)
			.background { Ambience(image: _icon) }
			.refreshable { await _load(isAutomatic: false) }
			.disabled(_isDeleting)
			.toolbar {
				BarItem(placement: .cancellationAction) {
					Button(.localized("Close"), systemImage: "xmark") { dismiss() }
				}
				if _isLoading || _isDeleting {
					ToolbarItem(placement: .topBarTrailing) { ProgressView() }
				}
			}
		}
		.pageAccent(_icon.flatMap { Color(icon: $0) })
		.task { await _loadIfNeeded() }
		.onChange(of: _access.isReady) { isReady in
			if isReady { Task { await _loadIfNeeded() } }
		}
		.onChange(of: _installed.rows.contains { $0.id == _first.id }) { isThere in
			if !isThere { dismiss() }
		}
		.onReceive(_installed.objectWillChange.receive(on: DispatchQueue.main)) { _ in
			if let icon = _installed.icon(of: _first.id) { _icon = icon }
		}
		.fullScreenCover(item: $_signing, onDismiss: _reloadCopy) { SigningView(app: $0.base, signAndInstall: true) }
		.sheet(item: $_installing) { InstallPreviewView(app: $0.base, isSharing: $0.archive) }
	}

	// MARK: Loading

	private func _loadIfNeeded() async {
		guard _access.isReady, (_details?.date ?? .distantPast).timeIntervalSinceNow < -10 * 60 else { return }
		await _load(isAutomatic: true)
	}

	private func _load(isAutomatic: Bool) async {
		guard _access.isReady, !_isLoading else { return }
		_isLoading = true
		// Pulling down ends its own task when the page is drawn again.
		await Task {
			do {
				let details = try await _installed.readDetails(of: _first.id, isAutomatic: isAutomatic) { details in
					withAnimation { _details = details.sized(like: _details) }
				}
				withAnimation { (_details, _problem) = (details, nil) }
			} catch {
				_problem = DeviceAccess.explain(error)
			}
		}.value
		_isLoading = false
	}

	private func _reloadCopy() { _copy = _installed.signedCopy(of: _first.id) }
}

// MARK: - Extension: View (Top)
extension InstalledInfoView {
	private var _version: String { _row.app.mark.version ?? _row.app.version }

	private var _hero: some View {
		VStack(spacing: 4) {
			_iconView.padding(.bottom, 10)
			Text(verbatim: _row.app.name)
				.font(.title2.weight(.semibold))
				.foregroundStyle(Color.primary)
				.multilineTextAlignment(.center)
			Text(verbatim: _row.hasUpdate
				? "\(_version) → \(_row.match?.app.currentVersion ?? "")"
				: [.localized("Installed"), _version].dotted
			)
			.font(.callout)
			.foregroundStyle(Color.secondary)
			Group {
				if _row.hasUpdate, let app = _row.match?.app {
					DownloadButtonView(app: app, place: .page, update: _update)
				} else {
					HeroButton(title: .localized("Open"), label: .localized("Open %@", arguments: _row.app.name)) {
						UIApplication.openApp(with: _first.id)
					}
				}
			}
			.padding(.top, 16)
		}
		.textCase(nil)
		.frame(maxWidth: .infinity, alignment: .center)
	}

	@ViewBuilder
	private var _iconView: some View {
		if let _icon {
			Image(uiImage: _icon).appIconStyle(size: 96)
		} else {
			LazyImage(url: _row.match?.app.iconURL) { _ in Image("App_Unknown").appIconStyle(size: 96) }
				.onCompletion { result in
					if let image = try? result.get().image { withAnimation(.smooth) { _icon = image } }
				}
		}
	}

	/// The new version is signed on a page of its own, which cannot open above this one.
	private func _update() {
		let row = _row
		dismiss()
		Task {
			try? await Task.sleep(nanoseconds: 700_000_000)
			InstalledApps.shared.update(row)
		}
	}

	private func _cell(_ title: String, _ value: String?) -> some View {
		Group {
			if let value, !value.isEmpty {
				LabeledContent(title) { Text(verbatim: value).textSelection(.enabled) }
			}
		}
	}
}

// MARK: - Extension: View (Info)
extension InstalledInfoView {
	private var _infoSection: some View {
		Section {
			_cell(.localized("Version"), _versionText)
			_cell(.localized("Bundle ID"), _first.id)
			if let original = _row.app.mark.id, original != _first.id { _cell(.localized("Original Bundle ID"), original) }
			_cell(.localized("Developer"), _row.match?.app.developer)
			_cell(.localized("Last Changed"), _row.app.date.formatted(date: .abbreviated, time: .shortened))
			if let _details {
				_cell(.localized("Requires"), _details.minimumSystem.map { .localized("iOS %@ or later", arguments: $0) })
				_cell(.localized("Made for"), _details.sdk.map { "iOS \($0)" })
				_cell(.localized("Devices"), _devices(_details))
			}
		} header: {
			Text(.localized("Info"))
		} footer: {
			if !_access.isReady {
				_connect
			} else if let _problem {
				Text(verbatim: _problem).foregroundStyle(.red)
			}
		}
	}

	private var _versionText: String {
		guard let build = _details?.build, build != _row.app.version else { return _row.app.version }
		return "\(_row.app.version) (\(build))"
	}

	private func _devices(_ details: AppDetails) -> String {
		let names = [(1, "iPhone"), (2, "iPad"), (3, "Apple TV"), (4, "Apple Watch"), (6, "Mac"), (7, "Vision Pro")]
		return names.filter { details.families.contains($0.0) }.map(\.1).joined(separator: ", ")
	}

	/// Without the pairing file, iOS tells almost nothing.
	private var _connect: some View {
		VStack(alignment: .leading, spacing: 6) {
			Text(.localized("With “Install Without Asking”, Sign also shows the size, files and crash reports of this app and can delete it."))
			if _access.hasFile {
				Button(.localized("Turn On")) { _access.askToTurnOn() }.font(.footnote.weight(.semibold))
			} else {
				NavigationLink(.localized("Set Up")) { InstallationView() }.font(.footnote.weight(.semibold))
			}
		}
	}
}

// MARK: - Extension: View (Updates)
extension InstalledInfoView {
	private var _updateSection: some View {
		Section {
			UpdateSourcePicker(row: _row).labelStyle(.titleOnly)
			if let match = _row.match, let source = SourcesViewModel.shared.store.repositories[match.source] {
				NavigationLink { SourceAppsDetailView(source: source, app: match.app, icon: _icon) } label: {
					LabeledContent(.localized("Show in Store")) { Text(verbatim: match.app.currentVersion ?? "") }
				}
			}
			NavigationLink(.localized("Name, Tweaks & Options")) { InstalledOptionsView(id: _first.id, name: _row.app.name) }
		} header: {
			Text(.localized("Updates"))
		} footer: {
			if _row.match == nil {
				Text(.localized("None of your sources has this app, so there are no updates."))
			} else if _installed.recipe(for: _first.id) == nil {
				Text(.localized("Sign does not know how this app was signed, so it asks before the next update."))
			}
		}
	}
}

// MARK: - Extension: View (Signature)
extension InstalledInfoView {
	/// The one from Sign that the app was signed with.
	private var _certificate: CertificatePair? {
		if let _copy, _copy.version == _row.app.version, let certificate = _copy.certificate { return certificate }
		guard let signer = _details?.signer else { return nil }
		return Storage.shared.certificates.first { CertificateTrust.shared.profile(of: $0)?.contains(signer) == true }
	}

	@ViewBuilder
	private var _signatureSection: some View {
		let profile = _details?.profile
		if profile != nil || _certificate != nil || _copy != nil || _details?.signer != nil {
			Section {
				if let _certificate {
					CertificatesCellView(cert: _certificate)
				} else {
					_cell(.localized("Certificate"), _details?.signer)
				}
				if let profile {
					LabeledContent(.localized("Expires")) {
						Text(verbatim: _expiration(profile.ExpirationDate))
							.foregroundStyle(profile.ExpirationDate.timeIntervalSinceNow < 14 * 86400 ? Color.orange : .secondary)
					}
					_cell(.localized("Team"), profile.TeamName)
					_cell(.localized("Profile"), profile.Name)
				}
				if let _details, _details.date != nil {
					_cell(.localized("Signed For"), _details.isDebuggable ? .localized("Development") : .localized("Distribution"))
				}
				if let _copy {
					Button(.localized("Sign Again"), systemImage: "signature") { _signing = AnyApp(base: _copy) }
					Button(.localized("Install Again"), systemImage: "arrow.down.app") { _installing = AnyApp(base: _copy) }
					Button(.localized("Export IPA"), systemImage: "square.and.arrow.up") {
						_installing = AnyApp(base: _copy, archive: true)
					}
				}
			} header: {
				Text(.localized("Signature"))
			} footer: {
				if let _copy {
					Text(verbatim: _copy.version == _row.app.version
						? .localized("The signed app is still in Sign. Its data stays when you install it again.")
						: .localized("Version %@ is still in Sign as a signed app.", arguments: _copy.version ?? "?")
					)
				}
			}
		}
	}

	private func _expiration(_ date: Date) -> String {
		let text = date.formatted(date: .abbreviated, time: .omitted)
		guard date > Date() else { return [text, .localized("Expired")].dotted }
		return [text, .localized("%@ left", arguments: date.expirationInfo().formatted)].dotted
	}
}

// MARK: - Extension: View (Data)
extension InstalledInfoView {
	@ViewBuilder
	private var _dataSection: some View {
		if _access.isReady, let _details, _details.date != nil {
			Section {
				if _details.appSize == nil, _isLoading {
					LabeledContent(.localized("App Size")) { ProgressView() }
				}
				_cell(.localized("App Size"), _details.appSize?.formattedSize)
				_cell(.localized("Documents & Data"), _details.dataSize?.formattedSize)
				if let app = _details.appSize, let data = _details.dataSize {
					_cell(.localized("Total"), (app + data).formattedSize)
				}
				if _details.isDebuggable || _details.sharesDocuments {
					NavigationLink {
						AppFilesView(app: _row.app, isEverything: _details.isDebuggable)
					} label: {
						Label(.localized("Files"), systemImage: "folder")
					}
				}
				if let program = _details.program {
					NavigationLink {
						CrashReportsView(program: program)
					} label: {
						Label(.localized("Crash Reports"), systemImage: "exclamationmark.triangle")
					}
				}
			} header: {
				Text(.localized("Data"))
			} footer: {
				if !_details.isDebuggable {
					Text(verbatim: _details.sharesDocuments
						? .localized("Sign can only open the documents this app shares. For all of its data, it has to be signed with a development certificate.")
						: .localized("Sign cannot open the files of this app. For this, it has to be signed with a development certificate or with the option to show its documents in the Files app.")
					)
				}
			}
		}
	}
}

// MARK: - Extension: View (Contents)
extension InstalledInfoView {
	@ViewBuilder
	private var _contentsSection: some View {
		if let _details {
			Section {
				let tweaks = _installed.recipe(for: _first.id)?.options.injectionFiles.map(\.lastPathComponent) ?? []
				if !tweaks.isEmpty { _list(.localized("Tweaks"), tweaks) }
				if !_details.permissions.isEmpty {
					NavigationLink { AppPermissionsView(permissions: _details.permissions) } label: {
						LabeledContent(.localized("Privacy")) { Text(verbatim: "\(_details.permissions.count)") }
					}
				}
				if !_details.entitlements.isEmpty {
					NavigationLink { AppValuesView(title: .localized("Entitlements"), values: _details.entitlements) } label: {
						LabeledContent(.localized("Entitlements")) { Text(verbatim: "\(_details.entitlements.count)") }
					}
				}
				if !_details.schemes.isEmpty { _list(.localized("URL Schemes"), _details.schemes) }
				if !_details.backgroundModes.isEmpty { _list(.localized("Background Modes"), _details.backgroundModes) }
				NavigationLink("Info.plist") { AppValuesView(title: "Info.plist", values: _details.info) }
			} header: {
				Text(.localized("Contents"))
			}
		}
	}

	private func _list(_ title: String, _ values: [String]) -> some View {
		DisclosureGroup {
			ForEach(Array(values.enumerated()), id: \.offset) { Text(verbatim: $0.element).textSelection(.enabled) }
		} label: {
			LabeledContent(title) { Text(verbatim: "\(values.count)") }
		}
	}

	private var _actionSection: some View {
		Section {
			if _row.hasUpdate {
				Button(.localized("Open"), systemImage: "arrow.up.forward.app") { UIApplication.openApp(with: _first.id) }
			}
			if _access.isReady {
				DeleteButton(title: .localized("Delete App")) { _row.askToDelete() }
			} else if !_installed.isVerified(_first.id) {
				Button(.localized("Remove from List"), systemImage: "minus.circle") { _installed.remove(_first.id) }
			}
		}
	}
}

extension Int64 {
	/// As in the settings of iOS, for example "128 MB".
	var formattedSize: String { ByteCountFormatter.string(fromByteCount: self, countStyle: .file) }
}

// MARK: - Options

/// How the next updates of an app are signed.
private struct InstalledOptionsView: View {
	let id: String
	let name: String
	private let _recipe: InstalledApps.Recipe?
	@State private var _options: Options
	@State private var _isKnown: Bool

	init(id: String, name: String) {
		(self.id, self.name) = (id, name)
		TweakLibrary.shared.reload()
		_recipe = InstalledApps.shared.recipe(for: id)
		__options = State(initialValue: _recipe?.renewed ?? OptionsManager.shared.options)
		__isKnown = State(initialValue: _recipe != nil)
	}

	var body: some View {
		Form {
			Section {
				LabeledContent(.localized("Name")) {
					TextField(.localized("Name"), text: Binding(
						get: { _options.appName ?? "" },
						set: { _options.appName = $0.isEmpty ? nil : $0 }
					), prompt: Text(verbatim: name))
					.multilineTextAlignment(.trailing)
					.autocorrectionDisabled()
				}
			} footer: {
				Text(.localized("These settings are used for the next update."))
			}
			NBSection(.localized("Tweaks")) { TweakToggles(options: $_options) }
			SigningOptionsView(options: $_options, temporaryOptions: OptionsManager.shared.options)
			if _isKnown {
				Section {
					Button(.localized("Ask Before the Next Update"), systemImage: "questionmark.circle") {
						InstalledApps.shared.forgetRecipe(for: id)
						_isKnown = false
					}
				} footer: {
					Text(.localized("Sign forgets these settings and shows all options before it signs the next update."))
				}
			}
		}
		.navigationTitle(.localized("Options"))
		.navigationBarTitleDisplayMode(.inline)
		.onChange(of: _options) { options in
			InstalledApps.shared.remember(.init(options: options, icon: _recipe?.icon), for: id)
			_isKnown = true
		}
	}
}

// MARK: - Values

/// A property list as rows that can be opened.
private struct AppValuesView: View {
	let title: String
	let values: [String: Any]
	@State private var _search = ""

	var body: some View {
		let keys = values.keys.sorted().filter { _search.isEmpty || $0.localizedCaseInsensitiveContains(_search) }
		List(keys, id: \.self) { key in
			if let value = values[key] { CertificatesInfoEntitlementCellView(key: key, value: value) }
		}
		.searchable(text: $_search, placement: .platform())
		.navigationTitle(title)
		.navigationBarTitleDisplayMode(.inline)
	}
}

/// What an app may ask for, and why.
private struct AppPermissionsView: View {
	let permissions: [(key: String, reason: String)]

	private static let _names = [
		"NSAppleMusic": "Media Library", "NSBluetoothAlways": "Bluetooth", "NSBluetoothPeripheral": "Bluetooth",
		"NSCalendars": "Calendar", "NSCalendarsFullAccess": "Calendar", "NSCamera": "Camera", "NSContacts": "Contacts",
		"NSFaceID": "Face ID", "NSHealthShare": "Health", "NSHealthUpdate": "Health", "NSHomeKit": "Home",
		"NSLocalNetwork": "Local Network", "NSLocationAlways": "Location", "NSLocationAlwaysAndWhenInUse": "Location",
		"NSLocationWhenInUse": "Location", "NSMicrophone": "Microphone", "NSMotion": "Motion & Fitness",
		"NSPhotoLibrary": "Photos", "NSPhotoLibraryAdd": "Add Photos", "NSReminders": "Reminders",
		"NSRemindersFullAccess": "Reminders", "NSSiri": "Siri", "NSSpeechRecognition": "Speech Recognition",
		"NSUserTracking": "Tracking"
	]

	var body: some View {
		List(permissions, id: \.key) { permission in
			let name = permission.key.replacingOccurrences(of: "UsageDescription", with: "")
			VStack(alignment: .leading, spacing: 3) {
				Text(verbatim: Self._names[name].map { .localized($0) } ?? String(name.dropFirst(2)))
				if !permission.reason.isEmpty {
					Text(verbatim: permission.reason).font(.subheadline).foregroundStyle(.secondary)
				}
			}
		}
		.navigationTitle(.localized("Privacy"))
		.navigationBarTitleDisplayMode(.inline)
	}
}
