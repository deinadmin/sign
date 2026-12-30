//
//  SigningView.swift
//  Feather
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import CoreData
import PhotosUI
import NimbleViews
import SignSync

// MARK: - View
/// The editor from the Mac app: what to change, then sign, then install.
struct SigningView: View {
	@Environment(\.dismiss) private var dismiss
	@AppStorage("sign.selectedCert") private var _certificate: Int = 0
	@StateObject private var _optionsManager = OptionsManager.shared
	@ObservedObject private var _trust = CertificateTrust.shared

	let app: AppInfoPresentable
	let signAndInstall: Bool
	/// The installed app that gets replaced. It is signed the same way again, without asking.
	let update: Installation?

	private enum Phase: Equatable {
		case editing, signing, done
	}

	@State private var _phase: Phase = .editing
	@State private var _options: Options = OptionsManager.shared.options
	@State private var _hasAppeared = false

	// Text fields write into the options, but may be empty for a moment.
	@State private var _name = ""
	@State private var _identifier = ""
	@State private var _version = ""
	/// The identifier Sign filled in. As long as it is unchanged, it may be replaced.
	@State private var _suggestedIdentifier = ""

	/// Loaded once: the app may be deleted after signing.
	@State private var _originalIcon: UIImage?
	@State private var _icon: UIImage?
	@State private var _accent: Color?
	@State private var _minimumVersion: String?
	@State private var _hasAlternateIcons = false

	@State private var _signed: Signed?
	@State private var _installing: AnyApp?
	@State private var _problem: String?
	/// Why an update was not signed right away.
	@State private var _notice: String?

	@State private var _isAltPickerPresenting = false
	@State private var _isFilePickerPresenting = false
	@State private var _isImagePickerPresenting = false
	@State private var _isLogsPresenting = false
	@State private var _selectedPhoto: PhotosPickerItem?
	@FocusState private var _isTyping: Bool

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _selectedCertificate: CertificatePair? {
		_certificates.indices.contains(_certificate) ? _certificates[_certificate] : nil
	}

	/// The App ID of the certificate, if it is for a single app.
	private var _certificateAppID: String? {
		guard let id = _selectedCertificate.flatMap(_trust.appID(of:)), !id.isEmpty, !id.contains("*") else { return nil }
		return id
	}

	init(app: AppInfoPresentable, signAndInstall: Bool = false, update: Installation? = nil) {
		self.update = update
		self.app = app
		self.signAndInstall = signAndInstall
	}

	// MARK: Body
	var body: some View {
		NavigationStack {
			ZStack {
				Ambience(image: _icon ?? _originalIcon)
				switch _phase {
				case .editing: _editor.compatTransition()
				case .signing: _progress.compatTransition()
				case .done: _finished.compatTransition()
				}
			}
			.animation(.smooth, value: _phase)
			.navigationBarTitleDisplayMode(.inline)
			.toolbar { _toolbar }
		}
		.accent(_accent)
		.interactiveDismissDisabled(_phase == .signing)
		.onAppear(perform: _prepare)
		.onChange(of: _icon) { _ in _updateAccent() }
		.onChange(of: _certificate) { _ in _suggestIdentifier() }
		.onChange(of: _selectedPhoto, perform: _load)
		.onChange(of: _name) { _options.appName = _changed($0, from: app.name) }
		.onChange(of: _identifier) { _options.appIdentifier = _changed($0, from: app.identifier) }
		.onChange(of: _version) { _options.appVersion = _changed($0, from: app.version) }
		.sheet(isPresented: $_isAltPickerPresenting) {
			SigningAlternativeIconView(app: app, appIcon: $_icon, isModifing: .constant(true))
		}
		.sheet(isPresented: $_isFilePickerPresenting) {
			FileImporterRepresentableView(allowedContentTypes: [.image]) { urls in
				guard let url = urls.first else { return }
				_icon = UIImage.fromFile(url)?.resizeToSquare()
			}
			.ignoresSafeArea()
		}
		.photosPicker(isPresented: $_isImagePickerPresenting, selection: $_selectedPhoto, matching: .images)
		.sheet(isPresented: $_isLogsPresenting) {
			NavigationStack {
				LogsView(manager: LogsManager.shared)
					.toolbar { NBToolbarButton(role: .dismiss) }
			}
		}
		.sheet(item: $_installing) { InstallPreviewView(app: $0.base, isSharing: $0.archive) }
		.alert(.localized("Could Not Sign the App"), isPresented: Binding(presence: $_problem), presenting: _problem) { _ in
			Button(.localized("OK"), role: .cancel) {}
			Button(.localized("Show Logs")) { _isLogsPresenting = true }
		} message: {
			Text(verbatim: $0)
		}
	}

	@ToolbarContentBuilder
	private var _toolbar: some ToolbarContent {
		if _phase == .editing {
			BarItem(placement: .cancellationAction) {
				Button(.localized("Close"), systemImage: "xmark") { dismiss() }
			}
			BarItem(placement: .topBarTrailing) {
				Button(.localized("Reset"), systemImage: "arrow.counterclockwise", action: _reset)
			}
			ToolbarItemGroup(placement: .keyboard) {
				Spacer()
				Button(.localized("Done")) { _isTyping = false }.fontWeight(.semibold)
			}
		}
	}
}

// MARK: - Extension: View (Editor)
extension SigningView {
	private var _editor: some View {
		Form {
			Section {
				_field(.localized("Name"), text: $_name, original: app.name)
				_field(.localized("Bundle ID"), text: $_identifier, original: app.identifier)
					.keyboardType(.asciiCapable)
					.textInputAutocapitalization(.never)
				_field(.localized("Version"), text: $_version, original: app.version)
				if let id = _certificateAppID, id != _identifier {
					Button(.localized("Use the Certificate's App ID")) { _identifier = id }
				}
			} header: {
				_hero
			} footer: {
				if let _notice {
					Label(_notice, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
				} else if _certificateAppID != nil {
					Text(.localized("With the App ID of the certificate, the app can use features like push notifications."))
				}
			}

			NBSection(.localized("Tweaks")) {
				TweakToggles(options: $_options)
			}

			NBSection(.localized("Options")) {
				Toggle(.localized("Install on any device model"), isOn: $_options.removeSupportedDevices)
				Toggle(.localized("Show documents in the Files app"), isOn: $_options.fileSharing)
				Toggle(.localized("Allow 120 Hz"), isOn: $_options.proMotion)
				NavigationLink(.localized("All Options")) {
					Form { SigningOptionsView(options: $_options, temporaryOptions: _optionsManager.options) }
						.navigationTitle(.localized("Options"))
						.navigationBarTitleDisplayMode(.inline)
				}
			}

			NBSection(.localized("Contents")) {
				NavigationLink(.localized("Dylibs")) {
					SigningDylibView(app: app, options: $_options.optional())
				}
				NavigationLink(.localized("Frameworks & PlugIns")) {
					SigningFrameworksView(app: app, options: $_options.optional())
				}
				#if NIGHTLY || DEBUG
				NavigationLink(.localized("Entitlements")) {
					SigningEntitlementsView(bindingValue: $_options.appEntitlementsFile)
				}
				#endif
			}
		}
		.scrollContentBackground(.hidden)
		.scrollDismissesKeyboard(.interactively)
		.column(640)
		.bottomBar {
			if !_isTyping {
				SignBar(
					needsCertificate: !_options.doAdhocSigning && !_options.onlyModify,
					title: _options.onlyModify ? .localized("Save") : .localized("Sign"),
					sign: _start
				)
			}
		}
	}

	private var _hero: some View {
		VStack(spacing: 4) {
			Menu {
				Group {
					if _hasAlternateIcons {
						Button(.localized("Icons in the App"), systemImage: "square.grid.2x2") { _isAltPickerPresenting = true }
					}
					Button(.localized("Choose from Files"), systemImage: "folder") { _isFilePickerPresenting = true }
					Button(.localized("Choose from Photos"), systemImage: "photo") { _isImagePickerPresenting = true }
					if _icon != nil {
						Divider()
						Button(.localized("Use Original Icon"), systemImage: "arrow.uturn.backward") { _icon = nil }
					}
				}
				.tint(.primary)
			} label: {
				_iconView(size: 96)
					.overlay(alignment: .bottomTrailing) {
						Image(systemName: "pencil")
							.font(.system(size: 13, weight: .bold))
							.foregroundStyle(.white)
							.frame(width: 28, height: 28)
							.background(Color(uiColor: .systemGray), in: Circle())
							.overlay { Circle().strokeBorder(Color(uiColor: .systemGroupedBackground), lineWidth: 2.5) }
							.offset(x: 9, y: 9)
					}
			}
			.buttonStyle(.plain)
			.accessibilityLabel(Text(.localized("Change the icon")))
			.padding(.bottom, 12)

			Text(_name.isEmpty ? (app.name ?? " ") : _name)
				.font(.title.weight(.semibold))
				.foregroundStyle(Color.primary)
				.multilineTextAlignment(.center)
				.lineLimit(2)
			Text([
				_version.isEmpty ? (app.version ?? "") : _version,
				_minimumVersion.map { .localized("iOS %@ or later", arguments: $0) } ?? ""
			].dotted)
			.font(.callout)
			.foregroundStyle(Color.secondary)
		}
		.textCase(nil)
		.frame(maxWidth: .infinity)
		.padding(.bottom, 20)
	}

	@ViewBuilder
	private func _iconView(size: CGFloat) -> some View {
		if let icon = _icon ?? _originalIcon {
			Image(uiImage: icon).appIconStyle(size: size)
		} else {
			Image("App_Unknown").appIconStyle(size: size)
		}
	}

	private func _field(_ title: String, text: Binding<String>, original: String?) -> some View {
		LabeledContent(title) {
			TextField(title, text: text, prompt: Text(verbatim: original ?? ""))
				.multilineTextAlignment(.trailing)
				.autocorrectionDisabled()
				.focused($_isTyping)
				.submitLabel(.done)
		}
	}
}

// MARK: - Extension: View (Signing)
extension SigningView {
	private var _title: String { _name.isEmpty ? (app.name ?? "") : _name }

	private var _progress: some View {
		VStack(spacing: 30) {
			_iconView(size: 112)
				.overlay { SigningRing(size: 134) }
			VStack(spacing: 4) {
				Text(verbatim: .localized("Signing %@", arguments: _title))
					.font(.title2.weight(.semibold))
					.multilineTextAlignment(.center)
				Text(.localized("Large apps take a moment."))
					.foregroundStyle(Color.secondary)
			}
			Button(.localized("Show Logs")) { _isLogsPresenting = true }
				.glassButton()
		}
		.padding(24)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}

	private var _finished: some View {
		VStack(spacing: 0) {
			Spacer()
			_iconView(size: 112)
				.overlay(alignment: .bottomTrailing) {
					Image(systemName: "checkmark.circle.fill")
						.font(.system(size: 34))
						.symbolRenderingMode(.palette)
						.foregroundStyle(.white, .green)
						.background(Color(uiColor: .systemGroupedBackground), in: Circle().inset(by: -2))
						.offset(x: 11, y: 11)
				}
			Text(verbatim: _signed?.name ?? "")
				.font(.title.weight(.semibold))
				.multilineTextAlignment(.center)
				.padding(.top, 28)
			Text(_options.onlyModify ? .localized("The app was saved.") : .localized("The app is signed and ready to install."))
				.foregroundStyle(Color.secondary)
				.multilineTextAlignment(.center)
				.padding(.top, 4)
			Spacer()
			VStack(spacing: 10) {
				Button {
					if let _signed { _installing = AnyApp(base: _signed) }
				} label: {
					Text(.localized("Install")).fontWeight(.semibold).frame(maxWidth: .infinity)
				}
				.prominent()
				HStack(spacing: 10) {
					Button {
						if let _signed { _installing = AnyApp(base: _signed, archive: true) }
					} label: {
						Text(.localized("Export IPA")).frame(maxWidth: .infinity)
					}
					Button {
						Router.shared.showLibrary(.signed)
						dismiss()
					} label: {
						Text(.localized("Done")).frame(maxWidth: .infinity)
					}
				}
				.glassButton()
			}
			.controlSize(.large)
			.frame(maxWidth: 420)
		}
		.padding(24)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

// MARK: - Extension: Actions
extension SigningView {
	private func _prepare() {
		guard !_hasAppeared else { return }
		_hasAppeared = true
		TweakLibrary.shared.reload()
		_originalIcon = AppIcons.image(for: app)
		_updateAccent()
		_hasAlternateIcons = !AppIcons.alternates(for: app).isEmpty
		_minimumVersion = Storage.shared.getAppDirectory(for: app)
			.flatMap { NSDictionary(contentsOf: $0.appendingPathComponent("Info.plist")) }?["MinimumOSVersion"] as? String
		_reset()
		if let update { _startUpdate(of: update) }
	}

	private func _team(of cert: CertificatePair?) -> String? {
		cert.flatMap { _trust.profile(of: $0)?.TeamIdentifier.first }
	}

	/// Signs right away, unless something is different than the last time.
	private func _startUpdate(of installed: Installation) {
		if let team = installed.mark.team, team != _team(of: _selectedCertificate) {
			// iOS only replaces an app with one from the same team.
			if let index = _certificates.firstIndex(where: { _team(of: $0) == team && !_trust.status(of: $0).isBad && _trust.fits($0) != false }) {
				_certificate = index
			} else {
				_notice = .localized("“%@” was installed with a certificate of another team. iOS will probably refuse the update. If you delete the app first, its data is lost.", arguments: installed.name)
				return
			}
		}
		let recipe = InstalledApps.shared.recipe(for: installed.id)
		if recipe == nil {
			_notice = .localized("Sign does not know how this app was signed. Check the tweaks and options before you sign the update.")
			return
		}
		if _options.injectionFiles.count != recipe?.options.injectionFiles.count {
			_notice = .localized("A tweak from the last time is missing. Check the tweaks before you sign the update.")
			return
		}
		guard _options.doAdhocSigning || _options.onlyModify || _selectedCertificate.map({ !_trust.status(of: $0).isBad }) == true else { return }
		Task {
			// The text fields still write into the options, and the page is still opening.
			try? await Task.sleep(nanoseconds: 700_000_000)
			if _phase == .editing, _problem == nil { _start() }
		}
	}

	private func _reset() {
		_options = _optionsManager.options
		_icon = nil
		_name = _suggestedName
		_version = app.version ?? ""
		_identifier = app.identifier ?? ""
		_suggestedIdentifier = _identifier
		_suggestIdentifier()
		if let update { _reuse(InstalledApps.shared.recipe(for: update.id), for: update) }
	}

	/// The same name, tweaks and options as the installed app. With another bundle ID it would be a second app.
	private func _reuse(_ recipe: InstalledApps.Recipe?, for installed: Installation) {
		if let recipe {
			_options = recipe.renewed
			_name = recipe.options.appName ?? app.name ?? ""
			_icon = recipe.icon.flatMap { UIImage(data: $0) }
		}
		_identifier = installed.id
		_options.appIdentifier = _changed(_identifier, from: app.identifier)
	}

	/// The name from the signing options: another name for this app, a prefix and a suffix.
	private var _suggestedName: String {
		let original = app.name ?? ""
		let name = _options.displayNames[original] ?? original
		return (_options.prefix ?? "") + name + (_options.suffix ?? "")
	}

	/// The identifier from the signing options, as long as nobody typed another one.
	private func _suggestIdentifier() {
		guard update == nil, _identifier == _suggestedIdentifier, let original = app.identifier else { return }
		if let replacement = _options.identifiers[original] {
			_suggestedIdentifier = replacement
		} else if _optionsManager.options.ppqProtection, _selectedCertificate?.ppQCheck == true {
			_suggestedIdentifier = "\(original).\(_optionsManager.options.ppqString)"
		} else {
			_suggestedIdentifier = original
		}
		_identifier = _suggestedIdentifier
	}

	/// Nil if the text is empty or the same as in the app.
	private func _changed(_ text: String, from original: String?) -> String? {
		let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
		return text.isEmpty || text == original ? nil : text
	}

	private func _updateAccent() {
		_accent = (_icon ?? _originalIcon).flatMap { Color(icon: $0) }
	}

	private func _load(_ photo: PhotosPickerItem?) {
		guard let photo else { return }
		Task { @MainActor in
			if let data = try? await photo.loadTransferable(type: Data.self),
			   let image = UIImage(data: data)?.resizeToSquare() {
				_icon = image
			}
			_selectedPhoto = nil
		}
	}

	private func _start() {
		_isTyping = false
		UIImpactFeedbackGenerator(style: .light).impactOccurred()
		_phase = .signing
		_isLogsPresenting = _optionsManager.options.signingLogs
#if DEBUG
		LogsManager.shared.startCapture()
#endif
		FR.signPackageFile(
			app,
			using: _options,
			icon: _icon,
			certificate: _selectedCertificate
		) { error in
			if let error {
				UINotificationFeedbackGenerator().notificationOccurred(.error)
				_phase = .editing
				_problem = error.localizedDescription
				return
			}

			_signed = Storage.shared.latestSigned
			_phase = .done
			_isLogsPresenting = false
			UINotificationFeedbackGenerator().notificationOccurred(.success)

			// Nobody asked for the copy an update was made from.
			if _options.removeApp || update != nil, !app.isSigned {
				Storage.shared.deleteApp(for: app)
			}
			if signAndInstall, let _signed {
				_installing = AnyApp(base: _signed)
			}
		}
	}
}
