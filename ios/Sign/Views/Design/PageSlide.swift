//
//  PageSlide.swift
//  Sign
//

import SwiftUI

/// Slides from one list to another when `page` changes, as if they were next to each other. The space at their sides
/// is then twice as wide between them. Belongs in the background of the lists, which are swapped without a transition.
/// The finger can also pull the next list in.
///
/// The large title is a part of the list, so the list stays where it is. Only its rows move, together with a picture of
/// the old ones, or with a preview of the next ones while the finger moves them.
struct PageSlide<Preview: View>: UIViewRepresentable {
	@Environment(\.accessibilityReduceMotion) private var _reduceMotion

	@Binding var page: Int
	let count: Int
	var isSwipeable = true
	let swipe: PageSwipe
	/// The list of another page, for as long as the finger moves. Without anything for the title bar.
	@ViewBuilder let preview: (Int) -> Preview

	func makeUIView(context: Context) -> PageSlider { PageSlider(page: page, swipe: swipe) }

	/// SwiftUI calls this before it swaps the lists.
	func updateUIView(_ view: PageSlider, context: Context) {
		view.count = count
		view.isSwipeable = isSwipeable
		view.select = { page = $0 }
		view.preview = { [environment = context.environment] in
			AnyView(preview($0).environment(\.self, environment))
		}
		view.show(page, isAnimated: !_reduceMotion)
	}

	static func dismantleUIView(_ view: PageSlider, coordinator: ()) { view.stop() }
}

final class PageSlider: UIView, UIGestureRecognizerDelegate {
	/// The old list, and where the rows of the new one start.
	private struct Old {
		let list: UIScrollView
		let picture: UIView
		/// Where the picture was, from the left edge of the list.
		let left: CGFloat
		let start: CGFloat
		/// Where the rows of the preview began, from the top edge of the list.
		var top: CGFloat?
		var velocity: CGFloat = 0
		var bounce: CGFloat = 0
		var time: CFTimeInterval?
	}

	private struct Drag {
		let list: UIScrollView
		let rows: [UIView]
		let width: CGFloat
		/// The space above the rows. The title may be collapsed.
		let top: CGFloat
		/// Where the finger began, if it caught the pages while they were still moving.
		let base: CGFloat
		var pages: Set<Int> = []
		/// How far the next page is in, from -1 to 1.
		var offset: CGFloat = 0
		/// Set once the finger is up and the next page will be selected.
		var old: Old?
		var target: Int?
	}

	var count = 1
	var isSwipeable = true
	var select: (Int) -> Void = { _ in }
	var preview: ((Int) -> AnyView)? {
		didSet {
			_outdated = Set(_previews.keys)
			_prepare()
		}
	}

	private let _swipe: PageSwipe
	private var _page: Int
	private var _old: Old?
	private var _drag: Drag?
	/// Made while nothing moves, and kept, because a new list takes too long for a finger that already moves.
	private var _previews: [Int: UIHostingController<AnyView>] = [:]
	private var _outdated: Set<Int> = []
	private var _isPreparing = false
	/// The picture that still moves out.
	private weak var _picture: UIView?
	private var _movement = 0
	private lazy var _pan: UIPanGestureRecognizer = {
		let pan = SidewaysPan(target: self, action: #selector(_move))
		pan.maximumNumberOfTouches = 1
		pan.delegate = self
		return pan
	}()

	init(page: Int, swipe: PageSwipe) {
		_page = page
		_swipe = swipe
		super.init(frame: .zero)
		isUserInteractionEnabled = false
	}

	required init?(coder: NSCoder) { nil }

	/// 1 if the next page is on the right.
	private var _direction: CGFloat { effectiveUserInterfaceLayoutDirection == .leftToRight ? 1 : -1 }

	// MARK: Slide

	func show(_ page: Int, isAnimated: Bool) {
		guard page != _page else { return }
		let isForward = page > _page
		_page = page

		let drag = _drag
		_drag = nil
		let isSwiped = drag?.target == page
		if let drag, !isSwiped {
			// Something else has changed the page below the finger.
			_pan.isEnabled = false
			_pan.isEnabled = true
			_settle(drag)
		}
		guard isAnimated || isSwiped, window != nil, let list = _list else { return }

		if let drag, isSwiped {
			guard let old = drag.old else { return }
			_old = old
		} else {
			guard let picture = Self._picture(of: list) else { return }
			let start = (isForward ? 1 : -1) * _direction * list.bounds.width
			_old = Old(list: list, picture: picture, left: 0, start: start, bounce: 0.15)
		}
		setNeedsLayout()
	}

	override func layoutSubviews() {
		super.layoutSubviews()
		_prepare()
		guard let old = _old else { return }
		if !_slide(from: old) {
			DispatchQueue.main.async { [weak self] in
				_ = self?._slide(from: old)
				self?._old = nil
			}
		}
	}

	/// False if the new list is not there yet.
	private func _slide(from old: Old) -> Bool {
		guard _old != nil else { return true }
		guard let list = _list, list !== old.list else { return false }
		_old = nil
		list.layoutIfNeeded()

		let rows = _rows(of: list)
		_picture = old.picture
		old.picture.frame.origin = CGPoint(x: old.left - old.start, y: list.bounds.maxY - old.picture.frame.height)
		old.picture.isUserInteractionEnabled = false
		list.insertSubview(old.picture, at: 0)

		CATransaction.begin()
		CATransaction.setCompletionBlock { old.picture.removeFromSuperview() }
		for view in rows + [old.picture] {
			view.layer.slide(from: old.start, velocity: old.velocity, bounce: old.bounce, since: old.time)
		}
		// The title of the new list is expanded, but the one above the preview may have been collapsed.
		if let top = old.top, abs(top + list.contentOffset.y) > 0.5 {
			for view in rows { view.layer.slide("y", from: top + list.contentOffset.y) }
		}
		CATransaction.commit()
		return true
	}

	/// What is visible of the list, without the large title above the rows and the given space at the sides.
	private static func _picture(of list: UIScrollView, left: CGFloat = 0, right: CGFloat = 0) -> UIView? {
		var area = list.bounds
		let title = list.subviews.filter { _isTitle($0) && !$0.isHidden }.map(\.frame.maxY).max() ?? area.minY
		let top = min(area.maxY, max(area.minY, title))
		area.size.height -= top - area.minY
		area.origin.y = top
		area.origin.x += left
		area.size.width = max(0, area.width - left - right)
		// All of it has already moved out.
		if area.width < 1 { return UIView(frame: CGRect(x: 0, y: 0, width: 0, height: area.height)) }
		return list.resizableSnapshotView(from: area, afterScreenUpdates: false, withCapInsets: .zero)
	}

	private func _rows(of list: UIScrollView) -> [UIView] {
		let previews = _previews.values.map(\.view)
		return list.subviews.filter { !$0.isHidden && !Self._isFixed($0) && !previews.contains($0) }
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

	// MARK: Swipe

	override func didMoveToWindow() {
		super.didMoveToWindow()
		_pan.view?.removeGestureRecognizer(_pan)
		guard window != nil else { return }
		_prepare()
		// The page around the lists, which stays when they are swapped.
		var responder: UIResponder? = self
		while let current = responder {
			if let page = current as? UIViewController {
				page.view.addGestureRecognizer(_pan)
				return
			}
			responder = current.next
		}
	}

	func stop() {
		_pan.view?.removeGestureRecognizer(_pan)
		if let drag = _drag { _settle(drag) }
		_drag = nil
	}

	func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
		guard isSwipeable, _drag == nil, _old == nil, let list = _list, let view = touch.view else { return false }
		return view.isDescendant(of: list)
	}

	override func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
		guard gesture === _pan else { return super.gestureRecognizerShouldBegin(gesture) }
		return isSwipeable && _drag == nil
	}

	private func _hasPage(_ page: Int) -> Bool { (0..<count).contains(page) }

	@objc private func _move() {
		switch _pan.state {
		case .began:
			_pan.setTranslation(.zero, in: self)
			begin()
		case .changed:
			move(by: _pan.translation(in: self).x)
		case .ended:
			end(velocity: _pan.velocity(in: self).x)
		case .cancelled, .failed:
			end(velocity: 0, isCancelled: true)
		default:
			break
		}
	}

	func begin() {
		guard let list = _list, list.bounds.width > 0 else { return }
		let width = list.bounds.width
		let rows = _rows(of: list)
		_movement += 1

		// They may still be moving. Then the finger takes them from where they are.
		let row = rows.first { $0 !== _picture && $0.layer.animation(forKey: "slide.x") != nil }
		let shift = row?.layer.presentation()?.value(forKeyPath: "transform.translation.x") as? CGFloat ?? 0
		let offset = min(0.99, max(-0.99, -shift * _direction / width))
		let isBeyond = !_hasPage(offset > 0 ? _page + 1 : _page - 1)
		let base = -(isBeyond ? Self._unstretch(offset) : offset) * _direction * width
		if row != nil { _picture?.removeFromSuperview() }

		_drag = Drag(
			list: list,
			rows: rows.filter { $0 !== _picture },
			width: width,
			top: list.adjustedContentInset.top,
			base: base
		)
		move(by: 0)
	}

	/// The distance is in points, and negative to the left.
	func move(by distance: CGFloat) {
		guard var drag = _drag, drag.target == nil else { return }
		var offset = min(1, max(-1, -(drag.base + distance) * _direction / drag.width))
		let next = offset > 0 ? _page + 1 : _page - 1
		if !_hasPage(next) {
			offset = Self._stretch(offset)
		} else if offset != 0, !drag.pages.contains(next) {
			_place(next, in: drag.list, top: drag.top)
			_previews[next]?.view.isHidden = false
			drag.pages.insert(next)
		}
		drag.offset = offset
		_drag = drag

		for row in drag.rows { row.layer.hold(at: -offset * _direction * drag.width) }
		for page in drag.pages {
			_previews[page]?.view.layer.hold(at: (CGFloat(page - _page) - offset) * _direction * drag.width)
		}
		_swipe.move(to: offset)
	}

	/// The velocity is in points per second, and negative to the left.
	func end(velocity: CGFloat, isCancelled: Bool = false) {
		guard var drag = _drag, drag.target == nil else { return }
		let speed = -velocity * _direction / drag.width
		let step = drag.offset > 0 ? 1 : -1
		let isFarEnough = (drag.offset + speed * 0.35) * CGFloat(step) > 0.5
		let target = _page + step
		let release = PageSwipe.Release(velocity: speed)

		guard !isCancelled, isFarEnough, _hasPage(target) else {
			_drag = nil
			_swipe.cancel(from: drag.offset, with: release)
			_settle(drag, velocity: velocity, time: release.time)
			return
		}

		let shift = -drag.offset * _direction * drag.width
		// The rest is the preview, which the new list replaces.
		let left = max(0, shift), right = max(0, -shift)
		if let picture = Self._picture(of: drag.list, left: left, right: right) {
			drag.old = Old(
				list: drag.list,
				picture: picture,
				left: left,
				start: shift + CGFloat(step) * _direction * drag.width,
				top: drag.top,
				velocity: velocity,
				time: release.time
			)
		}
		drag.target = target
		_drag = drag

		// Everything moves on at once. The new list takes a moment, and then joins at the place where the preview is.
		_swipe.turn(to: target, step: CGFloat(step), from: drag.offset, with: release)
		_settle(drag, step: CGFloat(step), velocity: velocity, time: release.time)
		CATransaction.flush()
		DispatchQueue.main.async { [weak self] in
			guard let self, _drag?.target == target else { return }
			select(target)
		}
	}

	/// Moves everything back to where it was, or by one page.
	private func _settle(_ drag: Drag, step: CGFloat = 0, velocity: CGFloat = 0, time: CFTimeInterval? = nil) {
		let shift = -drag.offset * _direction * drag.width
		let end = -step * _direction * drag.width
		_movement += 1
		CATransaction.begin()
		CATransaction.setCompletionBlock { [weak self, movement = _movement] in
			guard let self, _movement == movement, step == 0 else { return }
			for page in drag.pages { _hide(page) }
		}
		for row in drag.rows {
			row.layer.letGo()
			row.layer.slide(from: shift, to: end, velocity: velocity, since: time, staysAtEnd: step != 0)
		}
		for page in drag.pages {
			guard let layer = _previews[page]?.view.layer else { continue }
			let side = CGFloat(page - _page) * _direction * drag.width
			layer.letGo()
			layer.slide(from: side + shift, to: side + end, velocity: velocity, since: time, staysAtEnd: true)
		}
		CATransaction.commit()
	}

	/// Beyond the first and the last page, the finger pulls harder and harder.
	private static func _stretch(_ offset: CGFloat) -> CGFloat {
		(1 - 1 / (abs(offset) * 0.55 + 1)) * (offset < 0 ? -1 : 1)
	}

	private static func _unstretch(_ offset: CGFloat) -> CGFloat {
		(1 / (1 - abs(offset)) - 1) / 0.55 * (offset < 0 ? -1 : 1)
	}

	// MARK: Previews

	/// Gets the lists next to this one ready as soon as nothing moves, one after the other.
	private func _prepare() {
		guard !_isPreparing else { return }
		_isPreparing = true
		DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
			// Not while a finger scrolls.
			RunLoop.main.perform(inModes: [.default]) {
				MainActor.assumeIsolated { self?._prepareNext() }
			}
		}
	}

	private func _prepareNext() {
		_isPreparing = false
		guard window != nil, isSwipeable, let list = _list else { return }
		guard _drag == nil, _old == nil, !list.isTracking, !list.isDecelerating else { return _prepare() }
		let next = [_page + 1, _page - 1].first {
			_hasPage($0) && (_previews[$0]?.view.superview !== list || _outdated.contains($0))
		}
		guard let next else { return }
		_place(next, in: list, top: list.adjustedContentInset.top)
		_hide(next)
		_prepare()
	}

	private func _hide(_ page: Int) {
		guard let view = _previews[page]?.view else { return }
		view.isHidden = true
		view.layer.removeAllAnimations()
	}

	/// Lies exactly above the list, so that it has the same space at the edges. Only its layer is moved aside.
	private func _place(_ page: Int, in list: UIScrollView, top: CGFloat) {
		guard let content = preview?(page) else { return }
		let controller = _previews[page] ?? UIHostingController(rootView: content)
		guard let view = controller.view else { return }
		if _previews[page] == nil {
			_previews[page] = controller
			view.backgroundColor = .clear
			view.isUserInteractionEnabled = false
			view.accessibilityElementsHidden = true
		} else if _outdated.remove(page) != nil {
			controller.rootView = content
		}
		if view.superview !== list {
			view.layer.removeAllAnimations()
			list.insertSubview(view, at: 0)
		}
		if view.frame != list.bounds { view.frame = list.bounds }
		view.layoutIfNeeded()

		var space = controller.additionalSafeAreaInsets
		space.top = max(0, top - (view.safeAreaInsets.top - space.top))
		space.bottom = max(0, list.adjustedContentInset.bottom - (view.safeAreaInsets.bottom - space.bottom))
		if space != controller.additionalSafeAreaInsets {
			controller.additionalSafeAreaInsets = space
			view.layoutIfNeeded()
		}
		if #available(iOS 26.0, *), let list = view.topmostList {
			// The one of the real list is already there.
			list.topEdgeEffect.isHidden = true
			list.bottomEdgeEffect.isHidden = true
		}
	}
}
