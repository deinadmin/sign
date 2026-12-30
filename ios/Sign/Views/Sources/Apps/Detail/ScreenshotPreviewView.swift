//
//  ScreenshotPreviewView.swift
//  Feather
//
//  Created by Nagata Asami on 2/8/25.
//

import SwiftUI
import NukeUI

/// The screenshots over the whole screen. Pulling one down closes them.
struct ScreenshotPreviewView: View {
	@Environment(\.dismiss) private var dismiss
	@State private var currentIndex: Int
	/// Only the views that move observe it, so that the page is not built again with every frame.
	@State private var _pull = Pull()
	
	let screenshotURLs: [URL]
	
	init(
		screenshotURLs: [URL],
		initialIndex: Int = 0
	) {
		self.screenshotURLs = screenshotURLs
		self._currentIndex = State(initialValue: initialIndex)
	}
	
	var body: some View {
		GeometryReader { space in
			ZStack(alignment: .top) {
				Color(uiColor: .systemBackground).modifier(Fading(pull: _pull, distance: 320))
				_pages(insets: space.safeAreaInsets)
				_bar
					.padding(.top, space.safeAreaInsets.top + 4)
					.modifier(Fading(pull: _pull, distance: 90))
			}
			.ignoresSafeArea()
			.background { PullGesture(moved: _move, ended: _end) }
		}
		.modifier(ClearCover())
		.accessibilityAction(.escape) { dismiss() }
	}
	
	private var _bar: some View {
		HStack {
			Button { dismiss() } label: {
				Image(systemName: "xmark")
					.font(.body.weight(.semibold))
					.foregroundStyle(Color.primary)
					.frame(width: 44, height: 44)
					.contentShape(Circle())
			}
			.glassCapsule()
			.accessibilityLabel(Text(verbatim: .localized("Close")))
			Spacer()
			Text(verbatim: "\(currentIndex + 1) / \(screenshotURLs.count)")
				.font(.subheadline)
				.monospacedDigit()
				.padding(.horizontal, 14)
				.frame(height: 44)
				.glassCapsule()
		}
		.padding(.horizontal, 16)
	}
	
	private func _pages(insets: EdgeInsets) -> some View {
		TabView(selection: $currentIndex) {
			ForEach(screenshotURLs.indices, id: \.self) { index in
				LazyImage(url: screenshotURLs[index]) { state in
					if let image = state.image {
						image
							.resizable()
							.aspectRatio(contentMode: .fit)
							.clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
							.overlay {
								RoundedRectangle(cornerRadius: 32, style: .continuous)
									.strokeBorder(.gray.opacity(0.3), lineWidth: 1)
							}
					}
				}
				.frame(maxWidth: .infinity, maxHeight: .infinity)
				// Fixed, so that the picture keeps its size wherever it is moved.
				.padding(.top, insets.top + 60)
				.padding(.bottom, insets.bottom + 8)
				.padding(.horizontal)
				.modifier(Moving(pull: _pull))
				.ignoresSafeArea()
				.tag(index)
			}
		}
		.tabViewStyle(PageTabViewStyle(indexDisplayMode: .never))
	}
	
	// MARK: Pull
	
	private func _move(_ distance: CGSize) {
		// Not further up than where it was.
		_pull.offset = CGSize(width: distance.width, height: max(0, distance.height))
	}
	
	/// The picture goes on as fast as the finger was.
	private func _end(_ speed: CGFloat, _ height: CGFloat) {
		let distance = _pull.offset.height
		guard speed > -100, distance > 100 || distance + speed * 0.15 > 160 else {
			withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { _pull.offset = .zero }
			return
		}
		let duration = min(0.24, max(0.12, (height - distance) / max(speed, 1)))
		withAnimation(.easeOut(duration: duration)) {
			_pull.offset.height = height
			_pull.isClosing = true
		}
		DispatchQueue.main.asyncAfter(deadline: .now() + duration) {
			// Nothing is left on the screen that could slide out.
			var transaction = Transaction()
			transaction.disablesAnimations = true
			withTransaction(transaction) { dismiss() }
		}
	}
}

// MARK: - Pull

private final class Pull: ObservableObject {
	/// How far the picture is away from its place.
	@Published var offset = CGSize.zero
	@Published var isClosing = false
}

private struct Moving: ViewModifier {
	@ObservedObject var pull: Pull
	
	func body(content: Content) -> some View { content.offset(pull.offset) }
}

/// Disappears while the picture is pulled down.
private struct Fading: ViewModifier {
	@ObservedObject var pull: Pull
	let distance: CGFloat
	
	func body(content: Content) -> some View {
		content.opacity(pull.isClosing ? 0 : 1 - min(1, pull.offset.height / distance))
	}
}

/// Shows the page below while the picture is pulled down.
private struct ClearCover: ViewModifier {
	func body(content: Content) -> some View {
		if #available(iOS 16.4, *) {
			content.presentationBackground(.clear)
		} else {
			content
		}
	}
}

/// A pull down anywhere on the cover. From UIKit, because a gesture of SwiftUI cannot tell the pages to stay
/// where they are, and starts with a jump.
private struct PullGesture: UIViewRepresentable {
	let moved: (CGSize) -> Void
	/// The speed in points per second, and the height of the screen.
	let ended: (CGFloat, CGFloat) -> Void
	
	func makeUIView(context: Context) -> Anchor { Anchor() }
	
	func updateUIView(_ view: Anchor, context: Context) { view.gesture = self }
	
	static func dismantleUIView(_ view: Anchor, coordinator: ()) { view.detach() }
	
	final class Anchor: UIView, UIGestureRecognizerDelegate {
		var gesture: PullGesture?
		private lazy var _pan: UIPanGestureRecognizer = {
			let pan = UIPanGestureRecognizer(target: self, action: #selector(_panned))
			pan.maximumNumberOfTouches = 1
			pan.delegate = self
			return pan
		}()
		
		override func didMoveToWindow() {
			super.didMoveToWindow()
			detach()
			// The cover is not complete yet at this moment.
			DispatchQueue.main.async { [weak self] in self?._attach() }
		}
		
		private func _attach() {
			guard window != nil else { return }
			// The outermost view of the presentation. It goes away with the cover, and the page below is not in it.
			var cover = superview
			while let next = cover?.superview, !(next is UIWindow) { cover = next }
			cover?.addGestureRecognizer(_pan)
		}
		
		func detach() { _pan.view?.removeGestureRecognizer(_pan) }
		
		override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
			let speed = _pan.velocity(in: nil)
			return speed.y > abs(speed.x)
		}
		
		/// The pages wait until it is clear that the finger moves to the side.
		func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
			other.view is UIScrollView && other is UIPanGestureRecognizer
		}
		
		@objc private func _panned() {
			let distance = _pan.translation(in: nil)
			switch _pan.state {
			case .began:
				// Starts at the finger instead of jumping to it.
				_pan.setTranslation(.zero, in: nil)
			case .changed:
				gesture?.moved(CGSize(width: distance.x, height: distance.y))
			case .ended:
				gesture?.ended(_pan.velocity(in: nil).y, window?.bounds.height ?? 1000)
			case .cancelled, .failed:
				gesture?.ended(-.infinity, 0)
			default:
				break
			}
		}
	}
}
