//
//  PageSwipe.swift
//  Sign
//

import UIKit

/// Connects the finger on a `PageSlide` with the `SegmentedSwitch` above it.
@MainActor
final class PageSwipe {
	/// What moves along with the pages.
	protocol Follower: AnyObject {
		/// `offset` is the distance to the selected page, 1 is the next one.
		func hold(at offset: CGFloat)
		/// Lets go, and moves between two distances to the selected page.
		func settle(from start: CGFloat, to end: CGFloat, with release: Release)
	}

	/// The moment when the finger was lifted. Whatever starts to move later catches up.
	struct Release {
		/// In pages per second.
		var velocity: CGFloat = 0
		var time = CACurrentMediaTime()
	}

	weak var follower: Follower?
	/// The page that was just swiped to, until the follower selects it. The offset is the distance to that page.
	private var _next: (page: Int, offset: CGFloat, release: Release)?

	func move(to offset: CGFloat) { follower?.hold(at: offset) }

	func cancel(from offset: CGFloat, with release: Release) { follower?.settle(from: offset, to: 0, with: release) }

	/// Moves on to the next page (`step` is 1) or the one before it, which will only be selected in a moment.
	func turn(to page: Int, step: CGFloat, from offset: CGFloat, with release: Release) {
		_next = (page, offset - step, release)
		follower?.settle(from: offset, to: step, with: release)
	}

	/// The follower has selected a page, for any reason.
	func didSelect(_ page: Int) {
		if let next = _next, next.page == page {
			follower?.settle(from: next.offset, to: 0, with: next.release)
		} else {
			follower?.settle(from: 0, to: 0, with: Release())
		}
		_next = nil
	}
}

/// Movements on top of the layout. Lists and controls can lay out their views at any time without disturbing them.
extension CALayer {
	private static let _held = "swipe"
	private static let _smooth = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)

	func hold(at offset: CGFloat) {
		let hold = CABasicAnimation(keyPath: "transform.translation.x")
		hold.fromValue = offset
		hold.toValue = offset
		hold.duration = 3600
		hold.isAdditive = true
		hold.preferredFrameRateRange = Self._smooth
		add(hold, forKey: Self._held)
		removeAnimation(forKey: "slide.x")
	}

	func letGo() { removeAnimation(forKey: Self._held) }

	/// The velocity is in points per second.
	func slide(
		_ axis: String = "x",
		from start: CGFloat,
		to end: CGFloat = 0,
		velocity: CGFloat = 0,
		bounce: CGFloat = 0,
		since time: CFTimeInterval? = nil,
		staysAtEnd: Bool = false
	) {
		/// As long as the glass of a segmented control takes to get to the other side.
		let duration = 0.3
		let slide = CASpringAnimation(keyPath: "transform.translation.\(axis)")
		slide.mass = 1
		slide.stiffness = pow(2 * .pi / duration, 2)
		slide.damping = 4 * .pi * (1 - bounce) / duration
		// Faster than that, it would shoot beyond the end.
		if abs(end - start) > 1 { slide.initialVelocity = min(15, max(-15, velocity / (end - start))) }
		slide.duration = slide.settlingDuration
		slide.isAdditive = true
		slide.preferredFrameRateRange = Self._smooth
		if let time { slide.beginTime = convertTime(time, from: nil) }
		slide.fromValue = start
		slide.toValue = end
		if staysAtEnd {
			slide.fillMode = .forwards
			slide.isRemovedOnCompletion = false
		}
		add(slide, forKey: "slide.\(axis)")
	}
}

/// Begins earlier than the scroll views, and only for movements to the side.
final class SidewaysPan: UIPanGestureRecognizer {
	private var _start: CGPoint?

	override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
		super.touchesBegan(touches, with: event)
		if _start == nil { _start = touches.first?.location(in: nil) }
	}

	override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
		if state == .possible, let start = _start, let point = touches.first?.location(in: nil) {
			switch Self.decide(x: point.x - start.x, y: point.y - start.y) {
			case true?: state = .began
			case false?:
				state = .failed
				return
			case nil: break
			}
		}
		super.touchesMoved(touches, with: event)
	}

	override func reset() {
		super.reset()
		_start = nil
	}

	/// Nil while the finger could still be tapping.
	static func decide(x: CGFloat, y: CGFloat) -> Bool? {
		hypot(x, y) < 5 ? nil : abs(x) > abs(y)
	}
}
