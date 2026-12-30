//
//  ActivityBar.swift
//  Sign
//

import SwiftUI

/// Everything that is being downloaded, imported or extracted, floating above the tab bar as long as it runs.
/// A tap shows all of it.
struct ActivityBar: View {
	private var _running = RunningActivities()

	var body: some View {
		let all = _running.all
		ZStack {
			if let first = all.first {
				ActivityReader(activity: first) { _Content(info: $0, others: Array(all.dropFirst())) }
				.frame(maxWidth: 520)
				.padding(.horizontal, 16)
				.padding(.vertical, 8)
				.id(first.id)
			}
		}
		.transition(.move(edge: .bottom).combined(with: .opacity))
		.animation(.smooth, value: all.map(\.id))
	}

	/// The icon and name of the app, and at the other end the button with the progress, which stops the download.
	private struct _Content: View {
		let info: ActivityInfo
		let others: [RunningActivity]

		var body: some View {
			HStack(spacing: 0) {
				Button { Router.shared.isShowingDownloads = true } label: { _label }
					.buttonStyle(StillButtonStyle())
				ActivityProgress(info: info).tabBarAccent().padding(.trailing, 10)
			}
			.contentShape(Capsule())
			.modifier(_Glass())
		}

		private var _label: some View {
			HStack(spacing: 12) {
				_icons
				VStack(alignment: .leading, spacing: 1) {
					HStack(spacing: 6) {
						Text(info.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
						if !others.isEmpty {
							Text(verbatim: "+\(others.count)")
								.font(.caption2.weight(.semibold).monospacedDigit())
								.foregroundStyle(.secondary)
								.padding(.horizontal, 6)
								.padding(.vertical, 1)
								.background(.primary.opacity(0.08), in: Capsule())
								// A long name gets shorter instead.
								.fixedSize()
						}
					}
					Text(info.detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
				}
				.frame(maxWidth: .infinity, alignment: .leading)
			}
			.padding(.horizontal, 12)
			.padding(.vertical, 9)
			.contentShape(Rectangle())
		}

		/// The next ones look out from behind the first.
		private var _icons: some View {
			HStack(spacing: -24) {
				ActivityIcon(url: info.icon, size: 36, isOnGlass: true).zIndex(3)
				ForEach(Array(others.prefix(2).enumerated()), id: \.element.id) { index, activity in
					ActivityReader(activity: activity) { ActivityIcon(url: $0.icon, size: 36, isOnGlass: true) }
						.scaleEffect(index == 0 ? 0.84 : 0.68, anchor: .trailing)
						.zIndex(Double(2 - index))
				}
			}
		}
	}

	/// Clear interactive glass. Older systems get a material, because the bar floats over the page.
	private struct _Glass: ViewModifier {
		func body(content: Content) -> some View {
			if #available(iOS 26.0, *) {
				content.glassEffect(.regular.interactive(), in: .capsule)
			} else {
				content.floatingCapsule()
			}
		}
	}
}

extension View {
	func activityBar() -> some View {
		safeAreaInset(edge: .bottom, spacing: 0) { ActivityBar() }
	}
}

// MARK: - Sheet

/// All running downloads. Closes by itself after the last one.
struct RunningDownloadsView: View {
	@Environment(\.dismiss) private var dismiss
	private var _running = RunningActivities()

	var body: some View {
		let all = _running.all
		NavigationStack {
			List(all) { activity in
				ActivityRow(activity: activity)
					.listRowBackground(Color.clear)
					.listRowInsets(EdgeInsets(top: 12, leading: 20, bottom: 12, trailing: 20))
					.listSectionSeparator(.hidden, edges: .top)
			}
			.listStyle(.plain)
			.scrollContentBackground(.hidden)
			.animation(.smooth, value: all.map(\.id))
			.navigationTitle(.localized("Downloads"))
			.navigationBarTitleDisplayMode(.inline)
		}
		.presentationDetents([.medium, .large])
		.presentationDragIndicator(.visible)
		.onChange(of: all.isEmpty) { if $0 { dismiss() } }
	}
}
