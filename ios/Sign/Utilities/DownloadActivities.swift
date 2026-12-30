//
//  DownloadActivities.swift
//  Sign
//

import ActivityKit
import ImageIO
import Nuke
import SwiftUI
import UniformTypeIdentifiers

/// Shows downloads from the store with the icon and name of the app. The activity that iOS shows for
/// background tasks always has the icon of Sign. Only used on the main thread.
@available(iOS 26.0, *)
final class DownloadActivities {
	static let shared = DownloadActivities()

	private final class Entry {
		let activity: Activity<DownloadAttributes>
		var state: DownloadAttributes.ContentState
		var needsUpdate = false
		var lastUpdate = Date()
		var updates: Task<Void, Never>?

		init(activity: Activity<DownloadAttributes>, state: DownloadAttributes.ContentState) {
			self.activity = activity
			self.state = state
		}
	}

	private var _entries: [String: Entry] = [:]

	var isEmpty: Bool { _entries.isEmpty }

	/// Without the extension (it can be removed when Sign gets signed) nothing would be visible, and without
	/// the audio Sign does not keep running in the background.
	private var _isAvailable: Bool {
		guard
			OptionsManager.shared.options.backgroundAudio,
			ActivityAuthorizationInfo().areActivitiesEnabled,
			let extensions = Bundle.main.builtInPlugInsURL
		else { return false }
		return FileManager.default.fileExists(atPath: extensions.appendingPathComponent("DownloadActivity.appex").path)
	}

	/// Call this when the app starts: removes what is left if Sign was closed during a download.
	@MainActor func prepare() {
		CancelDownloadIntent.cancel = { id in
			guard let download = DownloadManager.shared.downloads.first(where: { $0.id.md5 == id }) else { return false }
			DownloadManager.shared.askToCancel(download)
			return true
		}
		let old = Activity<DownloadAttributes>.activities
		Task {
			for activity in old { await activity.end(nil, dismissalPolicy: .immediate) }
		}
	}

	/// Returns false if the activity cannot be shown.
	func start(for downloadId: String, name: String, iconURL: URL?) -> Bool {
		guard _isAvailable else { return false }
		let state = DownloadAttributes.ContentState(status: .localized("Downloading"))
		let attributes = DownloadAttributes(
			id: downloadId.md5,
			name: String(name.prefix(60)),
			pausedText: .localized("Paused"),
			cancelText: .localized("Cancel")
		)
		do {
			let activity = try Activity.request(attributes: attributes, content: _content(state))
			_entries[downloadId] = Entry(activity: activity, state: state)
		} catch {
			print("Could not show the download: \(error.localizedDescription)")
			return false
		}
		if let iconURL {
			Task { @MainActor in
				guard
					let image = try? await ImagePipeline.shared.image(for: iconURL),
					let icon = await Task.detached(operation: { Self._smallIcon(image) }).value,
					let entry = self._entries[downloadId]
				else { return }
				entry.state.icon = icon
				entry.state.tint = Self._tint(image)
				self._send(entry)
			}
		}
		return true
	}

	/// Returns false if there is no activity for this download.
	func update(_ downloadId: String, progress: Double, isExtracting: Bool) -> Bool {
		guard let entry = _entries[downloadId] else { return false }
		// In steps of 5 %.
		let progress = (min(max(progress, 0), 1) * 20).rounded(.down) / 20
		let status: String = .localized(isExtracting ? "Extracting" : "Downloading")
		// A slow download also has to show that it is not paused.
		guard progress != entry.state.progress || status != entry.state.status || entry.lastUpdate.timeIntervalSinceNow < -30 else { return true }
		entry.state.progress = progress
		entry.state.status = status
		_send(entry)
		return true
	}

	func stop(_ downloadId: String, success: Bool) {
		guard let entry = _entries.removeValue(forKey: downloadId) else { return }
		entry.needsUpdate = false
		if success {
			entry.state.progress = 1
			entry.state.isFinished = true
			entry.state.status = .localized("Download Completed")
		}
		let state = entry.state
		// The audio stops now, and iOS could pause Sign before the activity is gone.
		let time = UIApplication.shared.beginBackgroundTask()
		Task { @MainActor in
			await entry.updates?.value
			await entry.activity.end(
				ActivityContent(state: state, staleDate: nil),
				dismissalPolicy: success ? .after(Date(timeIntervalSinceNow: 5)) : .immediate
			)
			UIApplication.shared.endBackgroundTask(time)
		}
	}

	/// One update after the other, so that an old one never replaces a newer one.
	private func _send(_ entry: Entry) {
		entry.needsUpdate = true
		entry.lastUpdate = Date()
		guard entry.updates == nil else { return }
		entry.updates = Task { @MainActor in
			while entry.needsUpdate {
				entry.needsUpdate = false
				await entry.activity.update(self._content(entry.state))
			}
			entry.updates = nil
		}
	}

	/// If no update follows, iOS has stopped Sign in the background.
	private func _content(_ state: DownloadAttributes.ContentState) -> ActivityContent<DownloadAttributes.ContentState> {
		ActivityContent(state: state, staleDate: Date(timeIntervalSinceNow: 90))
	}

	private static func _tint(_ image: UIImage) -> [Double]? {
		guard let color = Color(icon: image) else { return nil }
		var (red, green, blue): (CGFloat, CGFloat, CGFloat) = (0, 0, 0)
		guard UIColor(color).getRed(&red, green: &green, blue: &blue, alpha: nil) else { return nil }
		return [red, green, blue].map { (Double($0) * 1000).rounded() / 1000 }
	}

	/// The icon as sharp as possible in 2500 bytes. They become 3300 in the activity, which can have 4096.
	/// HEIC would look better, but extensions for activities cannot read it on an iPhone, only in the simulator.
	private static func _smallIcon(_ image: UIImage) -> Data? {
		for side in [112.0, 96, 84, 72, 60, 48] {
			let format = UIGraphicsImageRendererFormat()
			format.scale = 1
			format.opaque = true
			let size = CGSize(width: side, height: side)
			let small = UIGraphicsImageRenderer(size: size, format: format).image { context in
				// JPEG has no transparency. Black is the color of the Dynamic Island.
				UIColor.black.setFill()
				context.fill(CGRect(origin: .zero, size: size))
				image.draw(in: CGRect(origin: .zero, size: size))
			}
			guard let cgImage = small.cgImage else { return nil }
			for quality in [0.7, 0.55, 0.4] {
				let data = NSMutableData()
				guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
				CGImageDestinationAddImage(destination, cgImage, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
				if CGImageDestinationFinalize(destination), data.length <= 2500 { return data as Data }
			}
		}
		return nil
	}
}
