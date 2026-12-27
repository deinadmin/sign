//
//  ActivityBar.swift
//  Sign
//

import SwiftUI

/// Downloads, imports and extractions, floating above the tab bar as long as they run.
struct ActivityBar: View {
	@ObservedObject private var _downloads = DownloadManager.shared
	@ObservedObject private var _extractions = ExtractManager.shared

	private var _count: Int { _downloads.manualDownloads.count + _extractions.extractItems.count }

	var body: some View {
		ZStack {
			if let download = _downloads.manualDownloads.first {
				_DownloadActivity(download: download, more: _count - 1).id(download.id)
			} else if let item = _extractions.extractItems.first {
				_ExtractActivity(item: item, more: _count - 1).id(item.id)
			}
		}
		.transition(.move(edge: .bottom).combined(with: .opacity))
		.animation(.smooth, value: _count)
	}
}

extension View {
	func activityBar() -> some View {
		safeAreaInset(edge: .bottom, spacing: 0) { ActivityBar() }
	}
}

private struct _DownloadActivity: View {
	@ObservedObject var download: Download
	let more: Int

	private var _detail: String {
		if download.onlyArchiving || download.unpackageProgress > 0 { return .localized("Importing") }
		guard download.totalBytes > 0 else { return .localized("Downloading") }
		return "\(download.bytesDownloaded.formattedByteCount) / \(download.totalBytes.formattedByteCount)"
	}

	var body: some View {
		_Activity(name: download.fileName, detail: _detail, progress: download.overallProgress, more: more)
	}
}

private struct _ExtractActivity: View {
	@ObservedObject var item: ExtractItem
	let more: Int

	var body: some View {
		_Activity(name: item.fileName, detail: .localized("Extracting"), progress: item.progress, more: more)
	}
}

private struct _Activity: View {
	@Environment(\.accent) private var accent

	let name: String
	let detail: String
	let progress: Double
	let more: Int

	var body: some View {
		HStack(spacing: 12) {
			ZStack {
				Circle().stroke(.primary.opacity(0.1), lineWidth: 3)
				Circle()
					.trim(from: 0, to: min(1, max(0.02, progress)))
					.stroke(accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
					.rotationEffect(.degrees(-90))
			}
			.frame(width: 24, height: 24)
			.animation(.smooth, value: progress)

			VStack(alignment: .leading, spacing: 1) {
				Text(name).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
				Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
			}
			.frame(maxWidth: .infinity, alignment: .leading)

			if more > 0 {
				Text(verbatim: "+\(more)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
			}
			Text(progress, format: .percent.precision(.fractionLength(0)))
				.font(.subheadline.monospacedDigit())
				.foregroundStyle(.secondary)
		}
		.padding(.leading, 14)
		.padding(.trailing, 18)
		.padding(.vertical, 10)
		.floatingCapsule()
		.frame(maxWidth: 520)
		.padding(.horizontal, 16)
		.padding(.vertical, 8)
		.accessibilityElement(children: .combine)
	}
}
