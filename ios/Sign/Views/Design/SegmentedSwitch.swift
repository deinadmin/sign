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

	func makeUIView(context: Context) -> UISegmentedControl {
		let control = Control(items: options.map(\.title))
		control.accessibilityLabel = title
		control.apportionsSegmentWidthsByContent = false
		if #available(iOS 26.0, *) {
			// White on glass shows no selection. This is the one of the tab bar.
			control.selectedSegmentTintColor = .tertiarySystemFill
		}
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
	}

	func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
		CGSize(width: proposal.replacingUnspecifiedDimensions(by: uiView.intrinsicContentSize).width, height: height)
	}

	/// It lies on a capsule, like the search field above. Its own gray track would cover that.
	private final class Control: UISegmentedControl {
		override func layoutSubviews() {
			super.layoutSubviews()
			guard #available(iOS 26.0, *) else { return }
			for case let track as UIImageView in subviews { track.alpha = 0 }
		}
	}

	func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

	final class Coordinator: NSObject {
		var parent: SegmentedSwitch
		/// What the control shows, or will show at the end of its animation.
		var shown: Value?

		init(parent: SegmentedSwitch) { self.parent = parent }

		@objc func change(_ control: UISegmentedControl) {
			guard parent.options.indices.contains(control.selectedSegmentIndex) else { return }
			let value = parent.options[control.selectedSegmentIndex].value
			shown = value
			parent.selection = value
		}
	}
}
