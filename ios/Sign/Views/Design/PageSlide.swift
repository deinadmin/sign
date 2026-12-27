//
//  PageSlide.swift
//  Sign
//

import SwiftUI

/// Slides from one list to another when `page` changes, as if they were next to each other. The space at their sides
/// is then twice as wide between them. Belongs in the background of the lists, which are swapped without a transition.
///
/// The large title is a part of the list, so the list stays where it is. Only its rows move, together with a picture of the old ones.
struct PageSlide: UIViewRepresentable {
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion

	let page: Int

	func makeUIView(context: Context) -> Slider { Slider(page: page) }

	/// SwiftUI calls this before it swaps the lists.
	func updateUIView(_ view: Slider, context: Context) { view.show(page, isAnimated: !_reduceMotion) }

	final class Slider: UIView {
		/// As long as the glass of a segmented control takes to get to the other side.
		private static let _duration = 0.3
		private static let _bounce = 0.15

		private var _page: Int
		private var _old: (list: UIScrollView, picture: UIView, isForward: Bool)?

		init(page: Int) {
			_page = page
			super.init(frame: .zero)
			isUserInteractionEnabled = false
		}

		required init?(coder: NSCoder) { nil }

		func show(_ page: Int, isAnimated: Bool) {
			guard page != _page else { return }
			let isForward = page > _page
			_page = page
			guard isAnimated, window != nil, let list = _list, let picture = Self._picture(of: list) else { return }
			_old = (list, picture, isForward)
			setNeedsLayout()
		}

		override func layoutSubviews() {
			super.layoutSubviews()
			guard let old = _old else { return }
			if !_slide(from: old) {
				DispatchQueue.main.async { [weak self] in
					_ = self?._slide(from: old)
					self?._old = nil
				}
			}
		}

		/// False if the new list is not there yet.
		private func _slide(from old: (list: UIScrollView, picture: UIView, isForward: Bool)) -> Bool {
			guard _old != nil else { return true }
			guard let list = _list, list !== old.list else { return false }
			_old = nil
			list.layoutIfNeeded()

			let isRight = old.isForward == (effectiveUserInterfaceLayoutDirection == .leftToRight)
			let distance = isRight ? list.bounds.width : -list.bounds.width
			let rows = list.subviews.filter { !Self._isFixed($0) }
			old.picture.frame.origin = CGPoint(x: -distance, y: list.bounds.maxY - old.picture.frame.height)
			old.picture.isUserInteractionEnabled = false
			list.insertSubview(old.picture, at: 0)

			CATransaction.begin()
			CATransaction.setCompletionBlock { old.picture.removeFromSuperview() }
			for view in rows + [old.picture] {
				let slide = CASpringAnimation(keyPath: "transform.translation.x")
				slide.mass = 1
				slide.stiffness = pow(2 * .pi / Self._duration, 2)
				slide.damping = 4 * .pi * (1 - Self._bounce) / Self._duration
				slide.duration = slide.settlingDuration
				slide.isAdditive = true
				slide.fromValue = distance
				slide.toValue = 0
				view.layer.add(slide, forKey: "slide")
			}
			CATransaction.commit()
			return true
		}

		/// What is visible of the list, without the large title above the rows.
		private static func _picture(of list: UIScrollView) -> UIView? {
			var area = list.bounds
			let title = list.subviews.filter { _isTitle($0) && !$0.isHidden }.map(\.frame.maxY).max() ?? area.minY
			let top = min(area.maxY, max(area.minY, title))
			area.size.height -= top - area.minY
			area.origin.y = top
			return list.resizableSnapshotView(from: area, afterScreenUpdates: false, withCapInsets: .zero)
		}

		private static func _isTitle(_ view: UIView) -> Bool { String(describing: type(of: view)).contains("LargeTitle") }

		/// The title, the blur at the edges and the scroll bars.
		private static func _isFixed(_ view: UIView) -> Bool {
			let name = String(describing: type(of: view))
			return _isTitle(view) || name.contains("Pocket") || name.contains("Indicator")
		}

		/// The list next to this view, somewhere further up.
		private var _list: UIScrollView? {
			var parent = superview
			while let view = parent {
				if let list = view.topmostList { return list }
				parent = view.superview
			}
			return nil
		}
	}
}
