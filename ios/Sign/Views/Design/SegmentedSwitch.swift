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
		let control = UISegmentedControl(items: options.map(\.title))
		control.accessibilityLabel = title
		control.apportionsSegmentWidthsByContent = false
		control.addTarget(context.coordinator, action: #selector(Coordinator.change), for: .valueChanged)
		return control
	}

	func updateUIView(_ control: UISegmentedControl, context: Context) {
		context.coordinator.parent = self
		control.isEnabled = context.environment.isEnabled

		let font = UIFontMetrics(forTextStyle: .subheadline)
			.scaledFont(for: .systemFont(ofSize: 15, weight: .semibold), maximumPointSize: 20)
		control.setTitleTextAttributes([.font: font], for: .normal)

		for (index, option) in options.enumerated() where control.titleForSegment(at: index) != option.title {
			control.setTitle(option.title, forSegmentAt: index)
		}
		let index = options.firstIndex { $0.value == selection } ?? UISegmentedControl.noSegment
		if control.selectedSegmentIndex != index {
			control.selectedSegmentIndex = index
		}
	}

	func sizeThatFits(_ proposal: ProposedViewSize, uiView: UISegmentedControl, context: Context) -> CGSize? {
		CGSize(width: proposal.replacingUnspecifiedDimensions(by: uiView.intrinsicContentSize).width, height: height)
	}

	func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

	final class Coordinator: NSObject {
		var parent: SegmentedSwitch

		init(parent: SegmentedSwitch) { self.parent = parent }

		@objc func change(_ control: UISegmentedControl) {
			guard parent.options.indices.contains(control.selectedSegmentIndex) else { return }
			parent.selection = parent.options[control.selectedSegmentIndex].value
		}
	}
}
