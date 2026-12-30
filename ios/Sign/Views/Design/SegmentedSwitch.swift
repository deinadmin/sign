//
//  SegmentedSwitch.swift
//  Sign
//

import SwiftUI

/// The segmented control of the system, but as tall as the other large controls. The one of SwiftUI has a fixed height.
struct SegmentedSwitch<Value: Hashable>: UIViewRepresentable {
	struct Option {
		let value: Value
		let title: String
	}

	let title: String
	let options: [Option]
	@Binding var selection: Value
	var height: CGFloat = 48
	/// Moves the selection along with the pages below.
	var swipe: PageSwipe?

	func makeUIView(context: Context) -> UISegmentedControl {
		let control = Control(items: options.map(\.title))
		control.accessibilityLabel = title
		control.apportionsSegmentWidthsByContent = false
		if #available(iOS 26.0, *) {
			// White on glass shows no selection. This is the one of the tab bar.
			control.selectedSegmentTintColor = .tertiarySystemFill
		}
		swipe?.follower = control
		control.addTarget(context.coordinator, action: #selector(Coordinator.change), for: .valueChanged)
		return control
	}

	func updateUIView(_ control: UISegmentedControl, context: Context) {
		context.coordinator.parent = self
		control.isEnabled = context.environment.isEnabled

		let font = UIFontMetrics(forTextStyle: .subheadline)
			.scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 20)
		if control.titleTextAttributes(for: .normal)?[.font] as? UIFont != font {
			control.setTitleTextAttributes([.font: font], for: .normal)
		}

		for (index, option) in options.enumerated() where control.titleForSegment(at: index) != option.title {
			control.setTitle(option.title, forSegmentAt: index)
		}
		// Only what was changed elsewhere. The control moves before it reports a tap, and an update in between
		// would put it back.
		guard context.coordinator.shown != selection else { return }
		context.coordinator.shown = selection
		control.selectedSegmentIndex = options.firstIndex { $0.value == selection } ?? UISegmentedControl.noSegment
		swipe?.didSelect(control.selectedSegmentIndex)
	}

	func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
		CGSize(width: proposal.replacingUnspecifiedDimensions(by: uiView.intrinsicContentSize).width, height: height)
	}

	/// It lies on a capsule, like the search field above. Its own gray track would cover that.
	private final class Control: UISegmentedControl, PageSwipe.Follower {
		override func layoutSubviews() {
			super.layoutSubviews()
			guard #available(iOS 26.0, *) else { return }
			for case let track as UIImageView in subviews { track.alpha = 0 }
		}

		func hold(at offset: CGFloat) { _lens?.layer.hold(at: _points(offset)) }

		func settle(from start: CGFloat, to end: CGFloat, with release: PageSwipe.Release) {
			guard let lens = _lens else { return }
			lens.layer.letGo()
			guard start != end else {
				lens.layer.removeAnimation(forKey: "slide.x")
				return
			}
			// The system would also move it there.
			UIView.performWithoutAnimation { layoutIfNeeded() }
			lens.layer.slide(
				from: _points(start),
				to: _points(end),
				velocity: _points(release.velocity),
				since: release.time,
				staysAtEnd: end != 0
			)
		}

		private func _points(_ segments: CGFloat) -> CGFloat {
			guard numberOfSegments > 0 else { return 0 }
			let width = segments * bounds.width / CGFloat(numberOfSegments)
			return effectiveUserInterfaceLayoutDirection == .leftToRight ? width : -width
		}

		/// The glass behind the selected segment. Before iOS 26 there is none, and the selection changes at the end.
		private var _lens: UIView? { Self._lens(in: self) }

		private static func _lens(in view: UIView) -> UIView? {
			for child in view.subviews {
				if String(describing: type(of: child)).contains("LiquidLens") { return child }
				if let lens = _lens(in: child) { return lens }
			}
			return nil
		}
	}

	func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

	@MainActor
	final class Coordinator: NSObject {
		var parent: SegmentedSwitch
		/// What the control shows, or will show at the end of its animation.
		var shown: Value?

		init(parent: SegmentedSwitch) { self.parent = parent }

		@objc func change(_ control: UISegmentedControl) {
			guard parent.options.indices.contains(control.selectedSegmentIndex) else { return }
			let value = parent.options[control.selectedSegmentIndex].value
			shown = value
			// The control moves by itself.
			parent.swipe?.didSelect(control.selectedSegmentIndex)
			parent.selection = value
		}
	}
}
