//
//  TabBarTint.swift
//  Sign
//

import SwiftUI

extension View {
	/// Colors a pushed page like `accent`, and the tab bar below it for as long as the page is open.
	func pageAccent(_ color: Color?) -> some View {
		accent(color).background { PageTint(color: color.map { UIColor($0) }).accessibilityHidden(true) }
	}

	/// Around the tabs: gives the tab bar the color of the page that is open.
	func tabBarTint() -> some View { modifier(TabBarTinted()) }

	/// For what floats above the tab bar: always has the same color as the bar, also while that changes.
	func tabBarAccent() -> some View { modifier(TabBarAccent()) }

	/// Around the content of a tab, which keeps the color from the settings.
	func ownTint() -> some View { modifier(OwnTint()) }
}

private struct TabBarTinted: ViewModifier {
	@ObservedObject private var _tint = TabBarTint.shared
	@ObservedObject private var _accent = AccentColorManager.shared

	func body(content: Content) -> some View { content.tint(_tint.color.map { Color(uiColor: $0) } ?? _accent.currentAccentColor) }
}

private struct TabBarAccent: ViewModifier {
	@ObservedObject private var _tint = TabBarTint.shared
	@ObservedObject private var _accent = AccentColorManager.shared

	func body(content: Content) -> some View { content.accent(_tint.color.map { Color(uiColor: $0) } ?? _accent.currentAccentColor) }
}

private struct OwnTint: ViewModifier {
	@ObservedObject private var _accent = AccentColorManager.shared

	func body(content: Content) -> some View { content.tint(_accent.currentAccentColor) }
}

/// The color of the tab bar. It blends from one to the other, because the bar shows a new color at once,
/// even inside of an animation.
@MainActor
private final class TabBarTint: NSObject, ObservableObject {
	static let shared = TabBarTint()
	private static let _duration: CFTimeInterval = 0.35

	/// Nil is the color from the settings.
	@Published private(set) var color: UIColor?
	private var _target: UIColor?
	private var _from: [CGFloat] = []
	private var _to: [CGFloat] = []
	private var _start: CFTimeInterval?
	private var _link: CADisplayLink?

	func fade(to target: UIColor?) {
		guard target != _target else { return }
		_target = target
		_link?.invalidate()
		// Starts from what is visible, also in the middle of another fade.
		let own = AccentColorManager.shared.currentUIColor
		(_from, _to, _start) = (Self._parts(color ?? own), Self._parts(target ?? own), nil)
		let link = CADisplayLink(target: self, selector: #selector(_step))
		link.add(to: .main, forMode: .common)
		_link = link
	}

	@objc private func _step(_ link: CADisplayLink) {
		let start = _start ?? link.timestamp
		_start = start
		let time = (link.timestamp - start) / Self._duration
		guard time < 1 else {
			color = _target
			_link?.invalidate()
			_link = nil
			return
		}
		let part = CGFloat(time * time * (3 - 2 * time))
		let mixed = zip(_from, _to).map { $0 + ($1 - $0) * part }
		color = UIColor(red: mixed[0], green: mixed[1], blue: mixed[2], alpha: mixed[3])
	}

	private static func _parts(_ color: UIColor) -> [CGFloat] {
		var (red, green, blue, alpha) = (CGFloat(0), CGFloat(0), CGFloat(0), CGFloat(0))
		color.resolvedColor(with: .current).getRed(&red, green: &green, blue: &blue, alpha: &alpha)
		return [red, green, blue, alpha]
	}
}

/// Tells when the page comes and goes. Unlike `onAppear` right at the start of the transition, also for a swipe back.
private struct PageTint: UIViewControllerRepresentable {
	let color: UIColor?

	func makeUIViewController(context: Context) -> Controller { Controller() }

	func updateUIViewController(_ controller: Controller, context: Context) {
		guard controller.color != color else { return }
		controller.color = color
		controller.apply()
	}

	final class Controller: UIViewController {
		/// The page that colored the tab bar last. A page that leaves must not take the color of the next one.
		private static weak var _current: Controller?

		var color: UIColor?
		private var _isShown = false

		override func loadView() {
			view = UIView()
			view.isUserInteractionEnabled = false
		}

		override func viewWillAppear(_ animated: Bool) {
			super.viewWillAppear(animated)
			_isShown = true
			apply()
		}

		override func viewWillDisappear(_ animated: Bool) {
			super.viewWillDisappear(animated)
			_isShown = false
			// If a swipe back is canceled, the page appears again.
			if Self._current === self { TabBarTint.shared.fade(to: nil) }
		}

		func apply() {
			guard _isShown else { return }
			Self._current = self
			TabBarTint.shared.fade(to: color)
		}
	}
}
