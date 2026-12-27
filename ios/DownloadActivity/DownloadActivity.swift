//
//  DownloadActivity.swift
//  Sign
//

import ActivityKit
import SwiftUI
import WidgetKit

@main
struct DownloadActivityBundle: WidgetBundle {
	var body: some Widget { DownloadActivity() }
}

/// Shows a download from the store with the icon and name of the app that is loaded.
struct DownloadActivity: Widget {
	var body: some WidgetConfiguration {
		ActivityConfiguration(for: DownloadAttributes.self) { context in
			VStack(spacing: 12) {
				HStack(spacing: 12) {
					AppIcon(data: context.state.icon, side: 48)
					Titles(context: context)
					Spacer(minLength: 0)
					CancelButton(context: context)
				}
				ProgressBar(state: context.state)
			}
			.padding(16)
		} dynamicIsland: { context in
			DynamicIsland {
				// The text starts below the camera, so the icon and the button move down to the same height.
				DynamicIslandExpandedRegion(.leading) {
					AppIcon(data: context.state.icon, side: 48).padding(.top, 14)
				}
				DynamicIslandExpandedRegion(.center) {
					Titles(context: context)
						.frame(maxWidth: .infinity, alignment: .leading)
				}
				DynamicIslandExpandedRegion(.trailing) {
					CancelButton(context: context).frame(minHeight: 48).padding(.top, 14)
				}
				DynamicIslandExpandedRegion(.bottom) {
					// Narrower than the row above, so that the round corners do not cut off the ends.
					ProgressBar(state: context.state).padding(.top, 8).padding(.horizontal, 12)
				}
			} compactLeading: {
				AppIcon(data: context.state.icon, side: 24).padding(.leading, 4)
			} compactTrailing: {
				Ring(state: context.state)
			} minimal: {
				Ring(state: context.state)
			}
		}
	}
}

private extension DownloadAttributes.ContentState {
	var color: Color {
		guard let tint, tint.count == 3 else { return .primary }
		return Color(.sRGB, red: tint[0], green: tint[1], blue: tint[2])
	}
}

private struct AppIcon: View {
	let data: Data?
	let side: CGFloat

	var body: some View {
		Group {
			if let image = data.flatMap(Self.bitmap) {
				Image(uiImage: image).resizable().interpolation(.high)
			} else {
				Rectangle().fill(.quaternary).overlay {
					Image(systemName: "app.dashed").font(.system(size: side * 0.5)).foregroundStyle(.secondary)
				}
			}
		}
		.frame(width: side, height: side)
		.clipShape(.rect(cornerRadius: side * 0.225, style: .continuous))
		.accessibilityHidden(true)
	}

	/// SwiftUI hands an image on in its original format. If the process that draws the activity cannot read that,
	/// it shows gray placeholders instead of the whole view. It can always read a bitmap.
	private static func bitmap(_ data: Data) -> UIImage? {
		guard let image = UIImage(data: data) else { return nil }
		let format = UIGraphicsImageRendererFormat()
		format.scale = 1
		format.preferredRange = .standard
		return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }
	}
}

private struct Titles: View {
	let context: ActivityViewContext<DownloadAttributes>

	var body: some View {
		VStack(alignment: .leading, spacing: 2) {
			Text(verbatim: context.attributes.name)
				.font(.headline)
			Text(verbatim: status)
				.font(.subheadline)
				.monospacedDigit()
				.foregroundStyle(.secondary)
		}
		.lineLimit(1)
	}

	private var status: String {
		if context.state.isFinished { return context.state.status }
		let status = context.isStale ? context.attributes.pausedText : context.state.status
		return "\(status) · \(context.state.progress.formatted(.percent.precision(.fractionLength(0))))"
	}
}

private struct CancelButton: View {
	let context: ActivityViewContext<DownloadAttributes>

	var body: some View {
		if context.state.isFinished {
			Image(systemName: "checkmark.circle.fill")
				.font(.title)
				.foregroundStyle(.green)
				.accessibilityHidden(true)
		} else {
			Button(intent: CancelDownloadIntent(id: context.attributes.id)) {
				Image(systemName: "xmark")
					.font(.subheadline.weight(.semibold))
					.frame(width: 34, height: 34)
					.background(.quaternary, in: .circle)
			}
			.buttonStyle(.plain)
			.accessibilityLabel(Text(verbatim: context.attributes.cancelText))
		}
	}
}

private struct ProgressBar: View {
	let state: DownloadAttributes.ContentState

	var body: some View {
		ProgressView(value: state.progress).tint(state.color)
	}
}

private struct Ring: View {
	let state: DownloadAttributes.ContentState

	var body: some View {
		if state.isFinished {
			Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
		} else {
			ProgressView(value: state.progress)
				.progressViewStyle(.circular)
				.tint(state.color)
				.frame(width: 22, height: 22)
		}
	}
}
