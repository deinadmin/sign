//
//  DownloadButtonView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import Combine
import AltSourceKit
import NimbleViews

struct DownloadButtonView: View {
	enum Place {
		case row
		/// The main button of the page.
		case page
		/// In the title bar, as big as the other buttons there.
		case bar
	}

	let app: ASRepository.App
	var place = Place.row
	/// The app is installed in an older version. What the button does instead of only loading or signing it.
	var update: (() -> Void)?
	@Environment(\.accent) private var accent
	@ObservedObject private var downloadManager = DownloadManager.shared
	@ObservedObject private var _library = StoreLibrary.shared

	@State private var downloadProgress: Double = 0
	@State private var cancellable: AnyCancellable?

	private var _current: Download? { downloadManager.getDownload(by: app.currentUniqueId) }
	/// The current version, if it is already in Sign.
	private var _downloaded: Imported? { _library.downloaded(app) }
	private var _height: CGFloat {
		switch place {
		case .row: 34
		case .page: 50
		case .bar: 44
		}
	}

	var body: some View {
		let isLoading = _current != nil
		let isDownloaded = _downloaded != nil
		let isAvailable = isDownloaded || app.currentDownloadUrl != nil
		// In a row the button shrinks towards the edge, in line with the buttons above and below.
		let alignment: Alignment = place == .page ? .center : .trailing

		Button(action: _tapped) {
			// The label keeps the space, so that nothing around the button moves. Text and progress are inside
			// of the glass, so that it reacts to touches and stretches them along.
			_label(isDownloaded)
				.hidden()
				.overlay {
					ZStack(alignment: alignment) {
						// It always exists: a view that gets removed would move along with the edge of the glass.
						_label(isDownloaded)
							.foregroundStyle(.white)
							.opacity(isLoading ? 0 : 1)
							.blur(radius: isLoading ? 6 : 0)
					}
					.modifier(ShrinkingGlass(
						shrinking: isLoading ? 1 : 0,
						progress: downloadProgress,
						alignment: alignment,
						tint: isLoading ? nil : (isAvailable ? accent : .gray)
					))
				}
		}
		.buttonStyle(StillButtonStyle())
		.disabled(isLoading ? !ProgressRing.canCancel(downloadProgress) : !isAvailable)
		.accessibilityLabel(Text(verbatim: isLoading ? .localized("Cancel") : .localized(update != nil ? "Update %@" : isDownloaded ? "Sign %@" : "Get %@", arguments: app.currentName)))
		.accessibilityValue(Text(verbatim: isLoading ? downloadProgress.formatted(.percent.precision(.fractionLength(0))) : ""))
		.onAppear(perform: setupObserver)
		.onDisappear { cancellable?.cancel() }
		.onChange(of: downloadManager.downloads.description) { _ in
			setupObserver()
		}
		.animation(.spring(response: 0.45, dampingFraction: 0.78), value: isLoading)
		.animation(.spring(response: 0.45, dampingFraction: 0.78), value: isDownloaded)
	}

	private func _label(_ isDownloaded: Bool) -> some View {
		Text(update != nil ? .localized("Update") : isDownloaded ? .localized("Sign") : .localized("Get"))
			.fontWeight(.semibold)
			.fixedSize()
			.padding(.horizontal, place == .bar ? 16 : 14)
			.frame(minWidth: place == .page ? 180 : _height, minHeight: _height)
	}

	private func _tapped() {
		if let current = _current {
			downloadManager.askToCancel(current)
		} else if let update {
			update()
		} else if let app = _downloaded {
			Router.shared.signing = AnyApp(base: app)
		} else {
			downloadManager.startDownload(app)
		}
	}

	private func setupObserver() {
		cancellable?.cancel()
		guard let download = downloadManager.getDownload(by: app.currentUniqueId) else {
			// The ring is still turning into the button.
			DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
				if _current == nil { downloadProgress = 0 }
			}
			return
		}
		downloadProgress = download.overallProgress

		let publisher = Publishers.CombineLatest(
			download.$progress,
			download.$unpackageProgress
		)

		// The publishers send before the new value is set.
		cancellable = publisher.receive(on: DispatchQueue.main).sink { _, _ in
			withAnimation(.smooth) { downloadProgress = download.overallProgress }
		}
	}
}

/// Deletes the loaded file of an app. Only there while the app is ready to be signed.
struct DeleteDownloadButton: View {
	let app: ASRepository.App
	@ObservedObject private var _library = StoreLibrary.shared
	
	var body: some View {
		if _library.downloaded(app) != nil {
			DeleteButton { _library.askToDelete(app) }
		}
	}
}

/// The main button of the page. Next to it are more actions, once the app is ready to be signed.
struct DownloadActionsView: View {
	let app: ASRepository.App
	@ObservedObject private var _library = StoreLibrary.shared
	
	var body: some View {
		let isDownloaded = _library.downloaded(app) != nil
		HStack(spacing: 10) {
			DownloadButtonView(app: app, place: .page)
			if isDownloaded {
				Menu {
					DeleteDownloadButton(app: app)
				} label: {
					Label(.localized("More"), systemImage: "ellipsis")
						.labelStyle(.iconOnly)
						.font(.body.weight(.semibold))
						.foregroundStyle(Color.primary)
						.frame(width: 50, height: 50)
						.contentShape(Circle())
				}
				.glassCapsule()
				.transition(.scale(scale: 0.5).combined(with: .opacity))
			}
		}
		.animation(.spring(response: 0.45, dampingFraction: 0.78), value: isDownloaded)
	}
}
