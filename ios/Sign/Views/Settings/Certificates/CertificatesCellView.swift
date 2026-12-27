//
//  CertificateCellView.swift
//  Feather
//
//  Created by samara on 16.04.2025.
//

import SwiftUI

// MARK: - View
/// Seal, name and status of a certificate.
struct CertificatesCellView: View {
	@ObservedObject private var _trust = CertificateTrust.shared
	@ObservedObject var cert: CertificatePair

	// MARK: Body
	var body: some View {
		HStack(spacing: 14) {
			CertificateSeal(status: _trust.status(of: cert))
			VStack(alignment: .leading, spacing: 3) {
				Text(_trust.name(of: cert))
					.font(.headline)
					.lineLimit(1)
				CertificateStatusLabel(status: _trust.status(of: cert))
			}
		}
		.frame(maxWidth: .infinity, alignment: .leading)
		.padding(.vertical, 4)
	}
}

struct CertificateSeal: View {
	let status: CertificateTrust.Status
	var size: CGFloat = 44

	var body: some View {
		SymbolTile(
			symbol: status.isBad ? "xmark.seal.fill" : "checkmark.seal.fill",
			color: status.isBad ? .red : AccentColorManager.shared.currentAccentColor,
			size: size
		)
	}
}

struct CertificateStatusLabel: View {
	let status: CertificateTrust.Status

	var body: some View {
		HStack(spacing: 5) {
			if status == .checking {
				ProgressView().controlSize(.mini)
			} else {
				Image(systemName: status.symbol).imageScale(.small)
			}
			Text(status.title)
		}
		.font(.subheadline.weight(.medium))
		.foregroundStyle(status.color)
		.contentTransition(.opacity)
		.animation(.smooth, value: status)
		.accessibilityElement(children: .combine)
	}
}

// MARK: - Extension: Status
extension CertificateTrust.Status {
	var title: String {
		switch self {
		case .checking: .localized("Checking")
		case .valid: .localized("Valid")
		case .revoked: .localized("Revoked by Apple")
		case .expired: .localized("Certificate Expired")
		case .unverified: .localized("Not verified")
		}
	}

	var symbol: String {
		switch self {
		case .valid: "checkmark.circle.fill"
		case .revoked, .expired: "xmark.circle.fill"
		case .checking, .unverified: "questionmark.circle.fill"
		}
	}

	var color: Color {
		switch self {
		case .checking: .secondary
		case .valid: .green
		case .revoked, .expired: .red
		case .unverified: .orange
		}
	}
}

extension CertificatePair {
	var daysLeft: Int? {
		expiration.map { max(0, Int($0.timeIntervalSinceNow / 86400)) }
	}

	/// "March 3, 2027 · 120 days left"
	var expirationText: String? {
		guard let expiration else { return nil }
		let date = expiration.formatted(date: .abbreviated, time: .omitted)
		guard expiration > Date() else { return date }
		return "\(date) · " + .localized("%@ left", arguments: expiration.expirationInfo().formatted)
	}
}
