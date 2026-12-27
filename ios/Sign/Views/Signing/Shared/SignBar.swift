//
//  SignBar.swift
//  Sign
//

import SwiftUI
import CoreData
import NimbleViews

/// The one important decision, always in reach: which certificate, then sign.
struct SignBar: View {
	@Environment(\.accent) private var accent
	@ObservedObject private var _trust = CertificateTrust.shared

	/// Position in the list of certificates, the newest first. The choice is kept for the next app, as on the Mac.
	@AppStorage("sign.selectedCert") private var selection: Int = 0
	/// False if the app is only modified, or signed without a certificate.
	let needsCertificate: Bool
	let title: String
	let sign: () -> Void

	init(needsCertificate: Bool = true, title: String = .localized("Sign"), sign: @escaping () -> Void) {
		self.needsCertificate = needsCertificate
		self.title = title
		self.sign = sign
	}

	@State private var _isManaging = false
	@State private var _isAdding = false
	@State private var _isConfirming = false
	@State private var _isPrepared = false

	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	private var _certificate: CertificatePair? {
		_certificates.indices.contains(selection) ? _certificates[selection] : nil
	}

	var body: some View {
		HStack(spacing: 12) {
			if !needsCertificate {
				Label(.localized("Without a certificate"), systemImage: "seal")
					.font(.subheadline)
					.foregroundStyle(.secondary)
			} else if let _certificate {
				_menu(for: _certificate)
			} else {
				Button { _isAdding = true } label: {
					Label(.localized("Add Certificate…"), systemImage: "checkmark.seal").fontWeight(.medium)
				}
			}
			Spacer(minLength: 0)
			Button {
				if needsCertificate, let _certificate, _trust.status(of: _certificate).isBad {
					_isConfirming = true
				} else {
					sign()
				}
			} label: {
				Text(title).fontWeight(.semibold).frame(minWidth: 56)
			}
			.prominent()
			.controlSize(.large)
			.disabled(needsCertificate && _certificate == nil)
		}
		.padding(.leading, 18)
		.padding(.trailing, 9)
		.padding(.vertical, 9)
		.floatingCapsule(opacity: 0.3)
		.frame(maxWidth: 560)
		.padding(.horizontal, 16)
		.padding(.vertical, 8)
		.sheet(isPresented: $_isManaging) {
			NavigationStack {
				CertificatesView()
					.toolbar { NBToolbarButton(role: .cancel) }
			}
		}
		.sheet(isPresented: $_isAdding) { CertificatesAddView() }
		.alert(.localized("This certificate no longer works"), isPresented: $_isConfirming) {
			Button(.localized("Sign Anyway"), action: sign)
			Button(.localized("Cancel"), role: .cancel) {}
		} message: {
			Text(.localized("Apps signed with it will not install or open."))
		}
		.onAppear {
			// Once, so that another choice stays while this page is open.
			if !_isPrepared { Storage.shared.selectFittingCertificate() }
			_isPrepared = true
			if let _certificate { _trust.check(_certificate) }
		}
	}

	private func _menu(for certificate: CertificatePair) -> some View {
		let status = _trust.status(of: certificate)
		return Menu {
			Picker(.localized("Certificate"), selection: $selection) {
				ForEach(Array(_certificates.enumerated()), id: \.offset) { index, cert in
					Text(verbatim: [_trust.name(of: cert), _trust.fits(cert) == false ? .localized("Not for this device") : ""].dotted).tag(index)
				}
			}
			.pickerStyle(.inline)
			Button(.localized("Manage Certificates…"), systemImage: "checkmark.seal") { _isManaging = true }
				.tint(.primary)
		} label: {
			HStack(spacing: 10) {
				Image(systemName: status.isBad ? "xmark.seal.fill" : "checkmark.seal.fill")
					.font(.title2)
					.foregroundStyle(status.isBad ? .red : accent)
				VStack(alignment: .leading, spacing: 1) {
					Text(_trust.name(of: certificate))
						.font(.subheadline.weight(.medium))
						.foregroundStyle(.primary)
					Text(_detail(of: certificate, status: status))
						.font(.caption)
						.foregroundStyle(status.isBad ? .red : _trust.fits(certificate) == false ? .orange : .secondary)
				}
				.lineLimit(1)
				Image(systemName: "chevron.up.chevron.down")
					.font(.caption2.weight(.semibold))
					.foregroundStyle(.tertiary)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
		.accessibilityLabel(Text(verbatim: .localized("Certificate") + ": " + _trust.name(of: certificate)))
	}

	private func _detail(of certificate: CertificatePair, status: CertificateTrust.Status) -> String {
		if status.isBad { return status.title }
		if _trust.fits(certificate) == false { return .localized("Not for this device") }
		if let days = certificate.daysLeft, days < 30, let expiration = certificate.expiration {
			return .localized("%@ left", arguments: expiration.expirationInfo().formatted)
		}
		if _trust.udid != nil, _trust.fits(certificate) == true { return .localized("For this device") }
		return _trust.devices(of: certificate).map { .localized("For %@", arguments: $0) } ?? status.title
	}
}
