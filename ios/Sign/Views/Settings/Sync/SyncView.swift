//
//  SyncView.swift
//  Sign
//

import NimbleViews
import SwiftUI
import VisionKit

// MARK: - Settings page
struct SyncView: View {
	@ObservedObject private var _sync = SyncManager.shared
	@ObservedObject private var _trust = CertificateTrust.shared
	@State private var _isScanning = false
	@State private var _isUnpairing = false
	@State private var _error: String?

	var body: some View {
		Group {
			if let mac = _sync.mac { _paired(mac) } else { _start }
		}
		.navigationTitle(.localized("Sync"))
		.navigationBarTitleDisplayMode(.inline)
		.sheet(isPresented: $_isScanning) { ScannerView() }
		.alert(.localized("Error"), isPresented: Binding(get: { _error != nil }, set: { if !$0 { _error = nil } })) {
			Button(.localized("Remove Anyway"), role: .destructive) { _sync.forget() }
			Button(.localized("OK"), role: .cancel) {}
		} message: { Text(_error ?? "") }
	}

	private var _start: some View {
		EmptyState(
			title: .localized("Sync with Your Mac"),
			symbol: "arrow.triangle.2.circlepath.icloud",
			text: _sync.problem ?? .localized("Certificates and sources stay the same on both. In Sign on your Mac, choose Pair iPhone and scan the code.")
		) {
			Button {
				_isScanning = true
			} label: {
				Label(.localized("Scan Code"), systemImage: "qrcode.viewfinder").padding(.horizontal, 10)
			}
			.prominent()
			.controlSize(.large)
		}
		.background(Color(uiColor: .systemGroupedBackground))
	}

	private func _paired(_ mac: String) -> some View {
		Form {
			if let count = _sync.question {
				Section {
					Text(verbatim: .localized("Your Mac deleted %d items that are still on this device. Delete them here too?", arguments: count))
					Button(.localized("Keep and Restore")) { _sync.sync(.keep) }
					Button(.localized("Delete Here Too"), role: .destructive) { _sync.sync(.follow) }
				}
			}
			Section {
				LabeledContent {
					if let date = _sync.macSeen {
						Text(date, format: .relative(presentation: .named))
					} else {
						Text(verbatim: .localized("Not active yet"))
					}
				} label: {
					Label(mac, systemImage: "desktopcomputer").labelStyle(.tile(.gray))
				}
				LabeledContent(.localized("Last Sync")) {
					if _sync.isSyncing {
						ProgressView()
					} else if let date = _sync.lastSync {
						Text(date, format: .relative(presentation: .named))
					} else {
						Text(verbatim: .localized("Never"))
					}
				}
				Button(.localized("Sync Now")) { _sync.sync(thorough: true) }.disabled(_sync.isSyncing)
			} footer: {
				if let problem = _sync.problem {
					Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
				} else {
					Text(verbatim: .localized("Next to your Mac is when it was last active. Its changes arrive here after that, and it does not have to be on for yours."))
				}
			}
			Section {
				LabeledContent(String("UDID")) {
					Text(verbatim: _trust.udid ?? .localized("Not known yet"))
						.font(_trust.udid == nil ? .body : .footnote.monospaced())
						.textSelection(.enabled)
				}
			} footer: {
				Text(verbatim: _trust.udid == nil
					? .localized("Your Mac sends it as soon as it sees this device by USB or Wi‑Fi. Then Sign picks the matching certificate by itself.")
					: .localized("With it Sign picks the certificate that works on this device."))
			}
			Section {
				Button(.localized("Unpair"), role: .destructive) { _isUnpairing = true }
					.confirmationDialog(.localized("Unpair this device?"), isPresented: $_isUnpairing, titleVisibility: .visible) {
						Button(.localized("Unpair"), role: .destructive) {
							Task { _error = await _sync.unpair() }
						}
					} message: {
						Text(verbatim: .localized("Certificates and sources stay on both devices."))
					}
			} footer: {
				Text(verbatim: .localized("Everything is encrypted with a key only this device and your Mac have. It is stored in your own Cloudflare account."))
			}
		}
		.scrollContentBackground(.hidden)
		.background(Color(uiColor: .systemGroupedBackground))
		.column()
	}
}

// MARK: - Pairing

/// Opens over everything when a code was scanned.
struct PairingSheet: View {
	@ObservedObject private var _sync = SyncManager.shared

	var body: some View {
		Group {
			switch _sync.step {
			case .confirm:
				EmptyState(
					title: .localized("Pair with Your Mac?"),
					symbol: "desktopcomputer",
					text: .localized("Certificates, their passwords and your sources will be shared with it. Continue only if you just scanned the code on your own Mac.")
				) {
					_buttons(.localized("Pair")) { _sync.pair() }
				}
			case .connecting(let code):
				EmptyState(title: code, symbol: "desktopcomputer", text: .localized("Confirm on your Mac that it shows this number.")) {
					VStack(spacing: 22) {
						ProgressView()
						Button(.localized("Cancel"), role: .cancel) { _sync.endPairing() }.glassButton().controlSize(.large)
					}
				}
				.monospacedDigit()
			case .done:
				EmptyState(
					title: .localized("Paired with %@", arguments: _sync.mac ?? ""),
					symbol: "checkmark.circle",
					text: .localized("Certificates and sources now stay in sync, also away from home and while your Mac is off.")
				) {
					Button(.localized("Done")) { _sync.endPairing() }.prominent().controlSize(.large)
				}
			case .failed(let text):
				EmptyState(title: .localized("Pairing Did Not Work"), symbol: "exclamationmark.triangle", text: text) {
					Button(.localized("OK")) { _sync.endPairing() }.prominent().controlSize(.large)
				}
			case nil: Color.clear
			}
		}
		.presentationDetents([.medium])
		.interactiveDismissDisabled()
	}

	private func _buttons(_ title: String, action: @escaping () -> Void) -> some View {
		HStack {
			Button(.localized("Cancel"), role: .cancel) { _sync.endPairing() }.glassButton()
			Button(title, action: action).prominent()
		}
		.controlSize(.large)
	}
}

// MARK: - Scanner

/// The key never goes through a web page this way.
private struct ScannerView: View {
	@Environment(\.dismiss) private var dismiss
	@State private var _isWrong = false

	var body: some View {
		NavigationStack {
			Group {
				if DataScannerViewController.isSupported, DataScannerViewController.isAvailable {
					Scanner { text in
						_isWrong = !SyncManager.shared.scanned(text)
						if !_isWrong { dismiss() }
					}
					.ignoresSafeArea(edges: .bottom)
					.overlay(alignment: .bottom) {
						Text(verbatim: _isWrong ? .localized("This is not a code for pairing. Scan the code on your Mac again.") : .localized("Point the camera at the code on your Mac."))
							.multilineTextAlignment(.center)
							.padding(.horizontal, 18)
							.padding(.vertical, 12)
							.floatingCapsule()
							.padding(24)
					}
				} else {
					EmptyState(
						title: .localized("Camera Not Available"),
						symbol: "camera",
						text: .localized("Allow the camera for Sign in the Settings app, or scan the code with the Camera app.")
					)
				}
			}
			.navigationTitle(.localized("Scan Code"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				BarItem(placement: .cancellationAction) {
					Button(.localized("Cancel"), role: .cancel) { dismiss() }
				}
			}
		}
	}
}

private struct Scanner: UIViewControllerRepresentable {
	let onScan: (String) -> Void

	func makeUIViewController(context: Context) -> DataScannerViewController {
		let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
		scanner.delegate = context.coordinator
		try? scanner.startScanning()
		return scanner
	}

	func updateUIViewController(_ controller: DataScannerViewController, context: Context) {
		context.coordinator.onScan = onScan
	}

	static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
		controller.stopScanning()
	}

	func makeCoordinator() -> Coordinator { Coordinator(onScan: onScan) }

	final class Coordinator: NSObject, DataScannerViewControllerDelegate {
		var onScan: (String) -> Void
		init(onScan: @escaping (String) -> Void) { self.onScan = onScan }

		func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
			for case .barcode(let code) in addedItems {
				if let text = code.payloadStringValue { return onScan(text) }
			}
		}
	}
}
