//
//  StatusViewModel.swift
//  Feather
//
//  Created by samara on 24.04.2025.
//

import Foundation
import Combine
import IDeviceSwift
import NimbleExtensions

extension InstallerStatusViewModel {
	
	var statusLabel: String {
		switch status {
		case .none: return .localized("Preparing")
		case .ready: return .localized("Waiting for confirmation")
		case .sendingManifest: return .localized("Starting")
		case .sendingPayload: return .localized("Transferring")
		case .installing: return .localized("Installing")
		case .completed: return .localized("Installed")
		case .broken: return .localized("Failed")
		}
	}
}
