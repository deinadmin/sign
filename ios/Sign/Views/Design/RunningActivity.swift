//
//  RunningActivity.swift
//  Sign
//

import SwiftUI
import NukeUI

/// Something that runs for a while and has a progress.
enum RunningActivity: Identifiable {
	/// From the store or a link, or a file that is being imported. Ends up in the library.
	case download(Download)
	/// From the browser in the downloads. Stays a file.
	case file(DownloadItem)
	case extraction(ExtractItem)

	/// Not a string: a list would take that for the ID of an app that can be selected.
	enum ID: Hashable {
		case download(String), file(UUID), extraction(String)
	}

	var id: ID {
		switch self {
		case .download(let download): .download(download.id)
		case .file(let item): .file(item.id)
		case .extraction(let item): .extraction(item.id)
		}
	}
}

/// Keeps a view up to date with everything that runs.
struct RunningActivities: DynamicProperty {
	@ObservedObject private var _downloads = DownloadManager.shared
	@ObservedObject private var _files = IPADownloadManager.shared
	@ObservedObject private var _extractions = ExtractManager.shared

	var all: [RunningActivity] {
		_downloads.downloads.map(RunningActivity.download)
			+ _files.activeItems.map(RunningActivity.file)
			+ _extractions.extractItems.map(RunningActivity.extraction)
	}
}

/// What there is to show about an activity at the moment.
struct ActivityInfo {
	let name: String
	let detail: String
	let progress: Double
	var icon: URL?
	/// False if it can never be stopped.
	var isDownload = true
	/// Asks first. Nil if it cannot be stopped at the moment.
	var cancel: (@MainActor () -> Void)?

	init(_ download: Download) {
		name = download.name ?? download.fileName
		detail = download.isImporting ? .localized("Importing") : Self._size(download.bytesDownloaded, of: download.totalBytes)
		progress = download.overallProgress
		icon = download.iconURL
		isDownload = !download.onlyArchiving
		if !download.isImporting { cancel = { @MainActor in DownloadManager.shared.askToCancel(download) } }
	}

	init(_ item: DownloadItem) {
		name = item.title
		detail = Self._size(item.bytesDownloaded, of: item.totalBytes)
		progress = item.progress
		cancel = { @MainActor in IPADownloadManager.shared.askToCancel(item) }
	}

	init(_ item: ExtractItem) {
		name = item.fileName
		detail = .localized("Extracting")
		progress = item.progress
		isDownload = false
	}

	private static func _size(_ bytes: Int64, of total: Int64) -> String {
		total > 0 ? "\(bytes.formattedByteCount) / \(total.formattedByteCount)" : .localized("Downloading")
	}
}

/// Follows the progress of one activity, so that the views around it do not have to.
struct ActivityReader<Content: View>: View {
	let activity: RunningActivity
	@ViewBuilder let content: (ActivityInfo) -> Content

	var body: some View {
		switch activity {
		case .download(let download): _Following(object: download) { content(ActivityInfo(download)) }
		case .file(let item): content(ActivityInfo(item))
		case .extraction(let item): _Following(object: item) { content(ActivityInfo(item)) }
		}
	}

	private struct _Following<Object: ObservableObject, Inner: View>: View {
		@ObservedObject var object: Object
		@ViewBuilder let content: () -> Inner

		var body: some View { content() }
	}
}

// MARK: - Views

/// Looks like the row of an app, which it becomes later.
struct ActivityRow: View {
	let activity: RunningActivity

	var body: some View {
		ActivityReader(activity: activity) { info in
			HStack(spacing: 14) {
				ActivityIcon(url: info.icon, size: 48)
				VStack(alignment: .leading, spacing: 2) {
					Text(info.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
					Text(info.detail).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
				ActivityProgress(info: info)
			}
		}
	}
}

/// The icon from the store. Files and links do not have one yet.
struct ActivityIcon: View {
	let url: URL?
	let size: CGFloat
	/// Without edge and shadow, which the glass would turn into a dark outline.
	var isOnGlass = false

	var body: some View {
		LazyImage(url: url) { state in
			let image = state.image ?? Image("App_Unknown")
			if isOnGlass {
				image.resizable().scaledToFit()
					.frame(width: size, height: size)
					.clipShape(RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous))
			} else {
				image.appIconStyle(size: size)
			}
		}
		.processors([.resize(width: size)])
		.accessibilityHidden(true)
	}
}

/// The progress, as a button that stops a download. Imports and extractions only have the ring.
struct ActivityProgress: View {
	let info: ActivityInfo

	var body: some View {
		if info.isDownload {
			ProgressCircle(progress: info.progress) { info.cancel?() }
				.disabled(info.cancel == nil)
		} else {
			ActivityRing(progress: info.progress, size: 30)
		}
	}
}

/// Only shows the progress. `ProgressCircle` can also stop it.
struct ActivityRing: View {
	@Environment(\.accent) private var accent

	let progress: Double
	let size: CGFloat

	var body: some View {
		ZStack {
			Circle().stroke(.primary.opacity(0.1), lineWidth: 3)
			Circle()
				.trim(from: 0, to: min(1, max(0.02, progress)))
				.stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
				.rotationEffect(.degrees(-90))
		}
		.frame(width: size, height: size)
		.animation(.smooth, value: progress)
		.accessibilityElement()
		.accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
	}
}
