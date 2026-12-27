//
//  CertificatesView.swift
//  Feather
//
//  Created by samara on 15.04.2025.
//

import SwiftUI
import CoreData
import NimbleViews

// MARK: - View
/// One section for every certificate, as in the Mac app.
struct CertificatesView: View {
	@AppStorage("sign.selectedCert") private var _selected: Int = 0
	@ObservedObject private var _trust = CertificateTrust.shared

	@State private var _isAddingPresenting = false
	@State private var _info: CertificatePair?
	@State private var _deleting: CertificatePair?

	// MARK: Fetch
	@FetchRequest(
		entity: CertificatePair.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \CertificatePair.date, ascending: false)],
		animation: .snappy
	) private var _certificates: FetchedResults<CertificatePair>

	// MARK: Body
	var body: some View {
		Group {
			if _certificates.isEmpty {
				EmptyState(
					title: .localized("No Certificates"),
					symbol: "checkmark.seal",
					text: .localized("To sign apps you need a certificate (.p12) and its profile (.mobileprovision).")
				) {
					Button(.localized("Add Certificate…")) { _isAddingPresenting = true }
						.prominent()
						.controlSize(.large)
				}
			} else {
				List {
					ForEach(Array(_certificates.enumerated()), id: \.element.objectID) { index, cert in
						_section(for: cert, at: index)
					}
				}
				.listStyle(.insetGrouped)
				.scrollContentBackground(.hidden)
				.column()
				.refreshable { _check(again: true) }
			}
		}
		.background(Color(uiColor: .systemGroupedBackground))
		.navigationTitle(.localized("Certificates"))
		.toolbar {
			BarItem(placement: .topBarTrailing) {
				Button(.localized("Add Certificate"), systemImage: "plus") { _isAddingPresenting = true }
			}
		}
		.sheet(item: $_info) { CertificatesInfoView(cert: $0) }
		.sheet(isPresented: $_isAddingPresenting) { CertificatesAddView() }
		.alert(.localized("Delete Certificate?"), isPresented: Binding(presence: $_deleting), presenting: _deleting) { cert in
			Button(.localized("Delete"), role: .destructive) { Storage.shared.deleteCertificate(for: cert) }
			Button(.localized("Cancel"), role: .cancel) {}
		} message: { cert in
			Text(verbatim: .localized("“%@” is removed from Sign. Apps you already installed keep working.", arguments: _trust.name(of: cert)))
		}
		.onAppear { _check(again: false) }
		.onChange(of: _certificates.count) { _ in _check(again: false) }
	}

	private func _check(again: Bool) {
		for cert in _certificates { _trust.check(cert, again: again) }
	}
}

// MARK: - Extension: View
extension CertificatesView {
	private func _section(for cert: CertificatePair, at index: Int) -> some View {
		Section {
			CertificatesCellView(cert: cert)
				.frame(maxWidth: .infinity, alignment: .leading)
				.contentShape(Rectangle())
				.actionMenu { _actions(for: cert) }
			if let devices = _trust.devices(of: cert) {
				LabeledContent(.localized("Devices"), value: devices)
			}
			if let expiration = cert.expirationText {
				LabeledContent(.localized("Expires"), value: expiration)
			}
			if let appID = _trust.appID(of: cert) {
				LabeledContent(.localized("App ID")) {
					Text(verbatim: appID == "*" ? .localized("Any") : appID).lineLimit(1).truncationMode(.middle)
				}
			}
			if _certificates.count > 1 {
				if index == _selected {
					Label(.localized("Used for signing"), systemImage: "checkmark")
						.fontWeight(.medium)
						.foregroundStyle(.tint)
				} else if _trust.fits(cert) == false, _certificates.contains(where: { _trust.fits($0) == true && !_trust.status(of: $0).isBad }) {
					// It would not stay selected.
					Text(.localized("Not for this device")).foregroundStyle(.secondary)
				} else {
					Button(.localized("Use for Signing")) {
						UISelectionFeedbackGenerator().selectionChanged()
						withAnimation { _selected = index }
					}
				}
			}
		}
	}

	@ViewBuilder
	private func _actions(for cert: CertificatePair) -> some View {
		Button(.localized("Get Info"), systemImage: "info.circle") { _info = cert }
		Button(.localized("Check Status Again"), systemImage: "arrow.clockwise") { _trust.check(cert, again: true) }
			.disabled(_trust.status(of: cert).isBad)
		Divider()
		DeleteButton(title: .localized("Delete…")) { _deleting = cert }
	}
}
