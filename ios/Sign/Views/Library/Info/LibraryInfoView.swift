//
//  LibraryInfoView.swift
//  Feather
//
//  Created by samara on 14.04.2025.
//

import SwiftUI
import NimbleViews
import Zsign

// MARK: - View
struct LibraryInfoView: View {
	@Environment(\.dismiss) private var dismiss
	var app: AppInfoPresentable
	
	@State private var _isInstalling = false
	@State private var _hasAlternateIcons = false
	
	// MARK: Body
    var body: some View {
		NBNavigationView("", displayMode: .inline) {
			List {
				Section {} header: {
					VStack(spacing: 4) {
						FRAppIconView(app: app, size: 96)
							.padding(.bottom, 10)
						Text(app.name ?? .localized("Unknown"))
							.font(.title2.weight(.semibold))
							.foregroundStyle(Color.primary)
							.multilineTextAlignment(.center)
						Text([app.isSigned ? .localized("Signed") : .localized("Imported"), app.date?.relativeText ?? ""].dotted)
							.font(.callout)
							.foregroundStyle(Color.secondary)
						if app.isSigned {
							HeroButton(title: .localized("Install"), label: .localized("Install %@", arguments: app.name ?? "")) { _isInstalling = true }
								.padding(.top, 16)
						}
					}
					.textCase(nil)
					.frame(maxWidth: .infinity, alignment: .center)
				}
				
				_infoSection(for: app)
				_certSection(for: app)
				_bundleSection(for: app)
				_executableSection(for: app)
				
				Section {
					Button(.localized("Open App Files"), systemImage: "folder") {
						if let url = Storage.shared.getUuidDirectory(for: app)?.toSharedDocumentsURL() {
							UIApplication.open(url)
						}
					}
				}
			}
			.scrollContentBackground(.hidden)
			.column(640)
			.background { Ambience(image: AppIcons.image(for: app)) }
			.onAppear { _hasAlternateIcons = !AppIcons.alternates(for: app).isEmpty }
			.sheet(isPresented: $_isInstalling) { InstallPreviewView(app: app) }
			.toolbar {
				BarItem(placement: .cancellationAction) {
					Button(.localized("Close"), systemImage: "xmark") { dismiss() }
				}
			}
		}
		.accent(AppIcons.image(for: app).flatMap { Color(icon: $0) })
    }
}

// MARK: - Extension: View
extension LibraryInfoView {
	@ViewBuilder
	private func _infoSection(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Info")) {
			if let ver = app.version {
				_infoCell(.localized("Version"), desc: ver)
			}
			
			if let id = app.identifier {
				_infoCell(.localized("Bundle ID"), desc: id)
			}
			
			if let date = app.date {
				_infoCell(.localized("Date Added"), desc: date.formatted(date: .abbreviated, time: .shortened))
			}
		}
	}
	
	@ViewBuilder
	private func _certSection(for app: AppInfoPresentable) -> some View {
		if let cert = Storage.shared.getCertificate(from: app) {
			NBSection(.localized("Certificate")) {
				CertificatesCellView(cert: cert)
				if let expiration = cert.expirationText {
					_infoCell(.localized("Expires"), desc: expiration)
				}
			}
		}
	}
	
	@ViewBuilder
	private func _bundleSection(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Bundle")) {
			if _hasAlternateIcons {
				NavigationLink(.localized("Alternative Icons")) {
					SigningAlternativeIconView(app: app, appIcon: .constant(nil), isModifing: .constant(false))
				}
			}
			NavigationLink(.localized("Frameworks & PlugIns")) {
				SigningFrameworksView(app: app, options: .constant(nil))
			}
		}
	}
	
	@ViewBuilder
	private func _executableSection(for app: AppInfoPresentable) -> some View {
		NBSection(.localized("Executable")) {
			NavigationLink(.localized("Dylibs")) {
				SigningDylibView(app: app, options: .constant(nil))
			}
		}
	}
	
	@ViewBuilder
	private func _infoCell(_ title: String, desc: String) -> some View {
		LabeledContent(title) {
			Text(desc).textSelection(.enabled)
		}
	}
}

/// Looks like the button that gets an app on its page in the store.
struct HeroButton: View {
	@Environment(\.accent) private var accent
	let title: String
	let label: String
	let action: () -> Void
	
	var body: some View {
		Button(action: action) {
			Text(title)
				.font(.body.weight(.semibold))
				.foregroundStyle(.white)
				.fixedSize()
				.padding(.horizontal, 14)
				.frame(minWidth: 180, minHeight: 50)
				.contentShape(Capsule())
				.glassCapsule(tint: accent)
		}
		.buttonStyle(StillButtonStyle())
		.accessibilityLabel(Text(verbatim: label))
	}
}
