//
//  InstallationView.swift
//  Feather
//
//  Created by samara on 3.06.2025.
//

import SwiftUI
import IDeviceSwift
import NimbleViews

// MARK: - View
struct InstallationView: View {
	@ObservedObject private var _access = DeviceAccess.shared
	@ObservedObject private var _sync = SyncManager.shared
	@State private var _isImporting = false

	// MARK: Body
	var body: some View {
		NBList(.localized("Installation")) {
			Section {
				Toggle(isOn: _isOn) {
					Label(.localized("Install Without Asking"), systemImage: "bolt.fill").labelStyle(.tile(.green))
				}
				.disabled(!_access.hasFile || !(_access.hasVPN || _access.isOn))
				if _access.isOn, _access.hasFile {
					Button {
						Task { await _access.check() }
					} label: {
						LabeledContent {
							if _access.isChecking { ProgressView() }
						} label: {
							Label(.localized("Test Connection"), systemImage: "checkmark.circle").labelStyle(.tile(.blue))
						}
					}
					.tint(.primary)
					.disabled(_access.isChecking)
				}
			} footer: {
				VStack(alignment: .leading, spacing: 8) {
					if let problem = _access.problem {
						Text(verbatim: DeviceAccess.explain(problem)).foregroundStyle(.red)
					}
					Text(_explanation)
				}
			}

			Section {
				LabeledContent {
					Text(_access.hasFile ? .localized("Available") : .localized("Missing"))
				} label: {
					Label(.localized("Pairing File"), systemImage: "key.fill").labelStyle(.tile(.orange))
				}
				Button(.localized("Import Pairing File"), systemImage: "square.and.arrow.down") { _isImporting = true }
				if _access.hasFile {
					DeleteButton(title: .localized("Delete Pairing File")) { _access.deleteFile() }
				}
			} footer: {
				Text(
					_sync.mac == nil
						? .localized("It comes from Sign on your Mac: pair this device under Sync, then connect it to the Mac with a cable once.")
						: .localized("It comes from your Mac: open Sign there and connect this device with a cable once. The file is encrypted on the way.")
				)
			}

			if !_access.hasVPN {
				Section {
					Button(.localized("Download LocalDevVPN"), systemImage: "arrow.down.app") {
						UIApplication.open("https://apps.apple.com/us/app/localdevvpn/id6755608044")
					}
				} footer: {
					Text(.localized("The certificate of Sign does not allow a VPN. With the app LocalDevVPN it works anyway."))
				}
			}

			ServerView()
		}
		.sheet(isPresented: $_isImporting) {
			FileImporterRepresentableView(
				allowedContentTypes: [.xmlPropertyList, .plist, .mobiledevicepairing],
				onDocumentsPicked: { urls in
					if let url = urls.first { _import(url) }
				}
			)
		}
	}

	private var _isOn: Binding<Bool> {
		Binding {
			_access.isOn
		} set: {
			if $0 { _access.askToTurnOn() } else { _access.turnOff() }
		}
	}

	private var _explanation: String {
		.localized("Sign installs, updates and deletes apps itself, like a computer would. If that does not work, iOS asks as usual. For this, Sign turns on a VPN that never leaves this device. Another VPN is disconnected then.")
	}

	private func _import(_ url: URL) {
		do { try _access.save(Data(contentsOf: url)) } catch {
			UIAlertController.showAlertWithOk(title: .localized("Import Pairing File"), message: error.localizedDescription)
		}
	}
}
