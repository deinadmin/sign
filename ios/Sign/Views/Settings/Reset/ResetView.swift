//
//  ResetView.swift
//  Feather
//
//  Created by samara on 19.06.2025.
//

import SwiftUI
import NimbleViews
import Nuke
import CoreData

// MARK: - View
struct ResetView: View {
	// MARK: Body
    var body: some View {
		NBList(.localized("Reset")) {
			_cache()
			_coredata()
			_all()
		}
    }
	
	private func _cacheSize() -> String {
		var totalCacheSize = URLCache.shared.currentDiskUsage + SourcesViewModel.shared.store.size
		if let nukeCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
			totalCacheSize += nukeCache.totalSize
		}
		return "\(ByteCountFormatter.string(fromByteCount: Int64(totalCacheSize), countStyle: .file))"
	}
	
	static func resetAlert(
		title: String,
		message: String = "",
		action: @escaping () -> Void
	) {
		let action = UIAlertAction(
			title: .localized("Proceed"),
			style: .destructive
		) { _ in
			action()
			UIApplication.shared.suspendAndReopen()
		}
		
		let style: UIAlertController.Style = UIDevice.current.userInterfaceIdiom == .pad
		? .alert
		: .actionSheet
		
		var msg = ""
		if !message.isEmpty { msg = message + "\n" }
		msg.append(.localized("This action cannot be undone. Would you like to proceed?"))
	
		UIAlertController.showAlertWithCancel(
			title: title,
			message: msg,
			style: style,
			actions: [action]
		)
	}
}

// MARK: - View extension
extension ResetView {
	@ViewBuilder
	private func _cache() -> some View {
		Section {
			_row("Reset Work Cache", symbol: "hammer.fill", color: .gray) { Self.clearWorkCache() }
			_row("Reset Network Cache", symbol: "network", color: .blue, value: _cacheSize()) { Self.clearNetworkCache() }
		}
	}
	
	@ViewBuilder
	private func _coredata() -> some View {
		Section {
			_row("Reset Sources", symbol: "bag.fill", color: .cyan, value: Storage.shared.countContent(for: AltSource.self)) {
				Self.resetSources()
			}
			_row("Reset Signed Apps", symbol: "signature", color: .green, value: Storage.shared.countContent(for: Signed.self)) {
				Self.deleteSignedApps()
			}
			_row("Reset Imported Apps", symbol: "square.stack.fill", color: .indigo, value: Storage.shared.countContent(for: Imported.self)) {
				Self.deleteImportedApps()
			}
			_row("Reset Certificates", symbol: "checkmark.seal.fill", color: .orange, value: Storage.shared.countContent(for: CertificatePair.self)) {
				Self.resetCertificates()
			}
		}
	}
	
	@ViewBuilder
	private func _all() -> some View {
		Section {
			_row("Reset Settings", symbol: "gearshape.fill", color: .gray) { Self.resetUserDefaults() }
			_row("Reset All", symbol: "trash.fill", color: .red, titleColor: .red) { Self.resetAll() }
		}
	}

	/// Asks before it does anything.
	private func _row(
		_ key: String,
		symbol: String,
		color: Color,
		titleColor: Color = .primary,
		value: String = "",
		action: @escaping () -> Void
	) -> some View {
		Button {
			Self.resetAlert(title: .localized(key), message: value, action: action)
		} label: {
			// Not LabeledContent, because it moves the value below titles with two lines.
			HStack {
				Label {
					Text(verbatim: .localized(key)).foregroundStyle(titleColor)
				} icon: {
					Image(systemName: symbol)
				}
				.labelStyle(.tile(color))
				Spacer(minLength: 8)
				Text(value).monospacedDigit().foregroundStyle(.secondary)
			}
			.contentShape(Rectangle())
		}
		.tint(.primary)
	}
}

// MARK: - View extension: reset
extension ResetView {
	static func clearWorkCache() {
		let fileManager = FileManager.default
		let tmpDirectory = fileManager.temporaryDirectory
		
		if let files = try? fileManager.contentsOfDirectory(atPath: tmpDirectory.path()) {
			for file in files {
				try? fileManager.removeItem(atPath: tmpDirectory.appendingPathComponent(file).path())
			}
		}
	}
	
	static func clearNetworkCache() {
		URLCache.shared.removeAllCachedResponses()
		SourcesViewModel.shared.store.removeAll()
		HTTPCookieStorage.shared.removeCookies(since: Date.distantPast)
		
		if let dataCache = ImagePipeline.shared.configuration.dataCache as? DataCache {
			dataCache.removeAll()
		}
		
		if let imageCache = ImagePipeline.shared.configuration.imageCache as? Nuke.ImageCache {
			imageCache.removeAll()
		}
	}
	
	static func resetSources() {
		Storage.shared.clearContext(request: AltSource.fetchRequest())
	}
	
	static func deleteSignedApps() {
		Storage.shared.clearContext(request: Signed.fetchRequest())
		try? FileManager.default.removeFileIfNeeded(at: FileManager.default.signed)
	}
	
	static func deleteImportedApps() {
		Storage.shared.clearContext(request: Imported.fetchRequest())
		StoreLibrary.shared.reload()
		try? FileManager.default.removeFileIfNeeded(at: FileManager.default.unsigned)
	}
	
	static func resetCertificates(resetAll: Bool = false) {
		if !resetAll { UserDefaults.standard.set(0, forKey: "sign.selectedCert") }
		Storage.shared.clearContext(request: CertificatePair.fetchRequest())
		try? FileManager.default.removeFileIfNeeded(at: FileManager.default.certificates)
	}
	
	static func resetUserDefaults() {
		UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
	}
	
	static func resetAll() {
		// Before the rest, or the Mac would delete everything as well.
		SyncManager.shared.forget()
		InstalledApps.shared.reset()
		DeviceAccess.shared.reset()
		clearWorkCache()
		clearNetworkCache()
		resetSources()
		deleteSignedApps()
		deleteImportedApps()
		resetCertificates(resetAll: true)
		resetUserDefaults()
	}
}
