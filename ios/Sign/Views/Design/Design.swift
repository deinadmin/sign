//
//  Design.swift
//  Sign
//
//  The look of the Mac app (mac/Sources/Components.swift) for iPhone and iPad.
//

import SwiftUI
import NimbleViews

// MARK: - Accent

private struct AccentKey: EnvironmentKey {
	static var defaultValue: Color { AccentColorManager.shared.currentAccentColor }
}

extension EnvironmentValues {
	/// The color of main buttons, switches and symbols: the one from the settings, or on the pages of an app the color of its icon.
	var accent: Color {
		get { self[AccentKey.self] }
		set { self[AccentKey.self] = newValue }
	}
}

extension View {
	/// Colors a page and everything in it. Nil keeps the color from around it.
	func accent(_ color: Color?) -> some View { modifier(Accented(color: color)) }
}

/// Without an `if`, because a page would be built anew and fade over itself once its color is known.
private struct Accented: ViewModifier {
	@Environment(\.accent) private var inherited

	let color: Color?

	func body(content: Content) -> some View {
		content.environment(\.accent, color ?? inherited).tint(color ?? inherited)
	}
}

// MARK: - Glow

/// The colors of the icon as a faint glow behind the content.
struct Ambience: View {
	let image: UIImage?

	var body: some View {
		GeometryReader { space in
			if let image {
				Image(uiImage: image)
					.resizable()
					.frame(width: space.size.width * 0.9, height: 260)
					.blur(radius: 80)
					.saturation(1.4)
					.opacity(0.36)
					.position(x: space.size.width / 2, y: 70)
					.transition(.opacity)
			}
		}
		.background(Color(uiColor: .systemGroupedBackground))
		.ignoresSafeArea()
		.allowsHitTesting(false)
		.accessibilityHidden(true)
	}
}

// MARK: - Tiles

/// A white symbol on a colored tile, like the certificate seal of the Mac app.
struct SymbolTile: View {
	@Environment(\.accent) private var accent

	let symbol: String
	var color: Color?
	var size: CGFloat = 44

	var body: some View {
		Image(systemName: symbol)
			.font(.system(size: size * 0.48, weight: .medium))
			.foregroundStyle(.white)
			.frame(width: size, height: size)
			.background((color ?? accent).gradient, in: RoundedRectangle(cornerRadius: size * 0.25, style: .continuous))
			.accessibilityHidden(true)
	}
}

/// Rows with a colored icon, like in the Settings app.
struct TileLabelStyle: LabelStyle {
	@ScaledMetric(relativeTo: .body) private var _size: CGFloat = 30

	let color: Color

	func makeBody(configuration: Configuration) -> some View {
		HStack(spacing: 14) {
			configuration.icon
				.font(.system(size: _size * 0.52, weight: .medium))
				.foregroundStyle(.white)
				.frame(width: _size, height: _size)
				.background(color.gradient, in: RoundedRectangle(cornerRadius: _size * 0.25, style: .continuous))
				.accessibilityHidden(true)
			configuration.title
		}
	}
}

extension LabelStyle where Self == TileLabelStyle {
	static func tile(_ color: Color) -> TileLabelStyle { TileLabelStyle(color: color) }
}

// MARK: - Empty

/// Lists with nothing in them.
struct EmptyState<Actions: View>: View {
	let title: String
	let symbol: String
	let text: String
	@ViewBuilder var actions: Actions

	var body: some View {
		VStack(spacing: 0) {
			Image(systemName: symbol)
				.font(.system(size: 46, weight: .light))
				.foregroundStyle(.secondary)
				.accessibilityHidden(true)
			Text(title)
				.font(.title2.weight(.semibold))
				.multilineTextAlignment(.center)
				.padding(.top, 16)
			Text(text)
				.font(.callout)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.padding(.top, 6)
			actions
				.padding(.top, 22)
		}
		.frame(maxWidth: 320)
		.padding(24)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
	}
}

extension EmptyState where Actions == EmptyView {
	init(title: String, symbol: String, text: String) {
		self.init(title: title, symbol: symbol, text: text) { EmptyView() }
	}
}

/// Puts an empty state in the middle of the page. It can still be scrolled, for large text and small screens,
/// and so that the title bar behaves the same as above a list.
struct CenteredPage<Content: View>: View {
	@ViewBuilder let content: Content

	var body: some View {
		GeometryReader { page in
			ScrollView {
				content
					// The title takes more space than the tabs below, but the middle is the one of the screen.
					.padding(.bottom, max(0, page.safeAreaInsets.top - page.safeAreaInsets.bottom))
					.frame(maxWidth: .infinity, minHeight: page.size.height)
			}
		}
	}
}

// MARK: - Buttons

extension View {
	/// The main button of a screen.
	func prominent() -> some View { modifier(ProminentButton()) }

	/// The second choice next to a prominent button.
	func glassButton() -> some View { modifier(GlassButton()) }

	/// Glass that can change its size and color, for buttons that turn into something else.
	/// Behind a control in a `topBar`: flat like the search field below a large title, and glass once the page scrolls.
	func barCapsule() -> some View { modifier(BarCapsule()) }

	func glassCapsule(tint: Color? = nil) -> some View { modifier(GlassCapsule(tint: tint)) }

	/// The floating capsule at the bottom edge. The lower the opacity, the more of the content behind it is visible.
	func floatingCapsule(opacity: Double = 0.7) -> some View { modifier(FloatingCapsule(opacity: opacity)) }

	/// Content that floats below the title bar, over the top edge of a scroll view.
	/// It moves down together with the title when the page is pulled beyond its top.
	func topBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
		modifier(TopBar(bar: bar()))
	}

	/// Content that floats over the bottom edge of a scroll view.
	@ViewBuilder
	func bottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
		if #available(iOS 26.0, *) {
			safeAreaBar(edge: .bottom, spacing: 0, content: bar)
		} else {
			safeAreaInset(edge: .bottom, spacing: 0, content: bar)
		}
	}
}

/// Not a `safeAreaBar`: with one, the list stops halfway below the large title when it is flung to the top.
private struct TopBar<Bar: View>: ViewModifier {
	/// Only the bar follows it, so that the page is not built again with every frame.
	private final class Position: ObservableObject {
		/// How much of the content is below the bar. Negative while the page is pulled beyond its top.
		@Published var overlap: CGFloat = 0
		/// The large title is gone, and what is in the bar floats above the page.
		@Published var isFloating = false
		private var _expanded = Page()

		func follow(_ page: Page) {
			if overlap != page.overlap { overlap = page.overlap }
			// After the device was turned, the title has another height.
			if page.width != _expanded.width || page.inset > _expanded.inset { _expanded = page }
			// The title shrinks before the content moves below the bar.
			let floats = page.overlap > 0.5 || _expanded.inset - page.inset > Self._titleHeight - 0.5
			if isFloating != floats { isFloating = floats }
		}

		/// Of a large title, in every text size.
		private static var _titleHeight: CGFloat { 52 }
	}

	private struct Page: Equatable {
		var overlap: CGFloat = 0
		var inset: CGFloat = 0
		var width: CGFloat = 0
	}

	private struct Following: View {
		@ObservedObject var position: Position
		let bar: Bar

		var body: some View {
			if #available(iOS 26.0, *) {
				bar
					.frame(maxWidth: .infinity)
					.environment(\.isBarFloating, position.isFloating)
					.background { EdgeBlur() }
					.offset(y: max(0, -position.overlap))
			} else {
				_solid
			}
		}

		private var _solid: some View {
			bar
				.frame(maxWidth: .infinity)
				.offset(y: max(0, -position.overlap))
				.background {
					// Also behind the title, so that there is no edge between them.
					Rectangle()
						.fill(.bar)
						.ignoresSafeArea(edges: [.top, .horizontal])
						.opacity(min(1, max(0, position.overlap / 12)))
				}
		}
	}

	let bar: Bar
	@State private var _position = Position()

	func body(content: Content) -> some View {
		if #available(iOS 18.0, *) {
			content
				.safeAreaInset(edge: .top, spacing: 0) { Following(position: _position, bar: bar) }
				.onScrollGeometryChange(for: Page.self) { page in
					// Further down nothing changes anymore.
					Page(
						overlap: min(12, page.contentOffset.y + page.contentInsets.top),
						inset: page.contentInsets.top,
						width: page.containerSize.width
					)
				} action: { _, page in
					_position.follow(page)
				}
		} else {
			content.safeAreaInset(edge: .top, spacing: 0) {
				bar.frame(maxWidth: .infinity).background(.bar)
			}
		}
	}
}

extension UIView {
	/// The list or scroll view somewhere inside of this view.
	var topmostList: UIScrollView? {
		for child in subviews.reversed() where !child.isHidden {
			if let list = child as? UIScrollView ?? child.topmostList { return list }
		}
		return nil
	}
}

/// Lets the progressive blur of the title bar reach down behind the view it is in, as `safeAreaBar` does.
@available(iOS 26.0, *)
private struct EdgeBlur: UIViewRepresentable {
	func makeUIView(context: Context) -> Container { Container() }
	func updateUIView(_ view: Container, context: Context) { view.setNeedsLayout() }

	final class Container: UIView {
		private let _edge = UIScrollEdgeElementContainerInteraction()

		init() {
			super.init(frame: .zero)
			isUserInteractionEnabled = false
			_edge.edge = .top
			addInteraction(_edge)
		}

		required init?(coder: NSCoder) { nil }

		override func layoutSubviews() {
			super.layoutSubviews()
			// The list may be replaced in the same update.
			DispatchQueue.main.async { [weak self] in self?._find() }
		}

		/// The list of the page, which is next to the bar somewhere further up.
		private func _find() {
			var parent = superview
			while let view = parent {
				if let list = view.topmostList {
					if _edge.scrollView !== list {
						_edge.scrollView = list
						_showLargeTitle(of: list)
					}
					return
				}
				parent = view.superview
			}
		}

		/// With a search field that always stays, a new list starts with the small title, although it is at its top.
		private func _showLargeTitle(of list: UIScrollView) {
			guard list.contentOffset.y <= -list.adjustedContentInset.top else { return }
			var responder: UIResponder? = self
			while let current = responder {
				if let bar = (current as? UINavigationController)?.navigationBar ?? (current as? UIViewController)?.navigationController?.navigationBar {
					return bar.sizeToFit()
				}
				responder = current.next
			}
		}
	}
}

private struct ProminentButton: ViewModifier {
	@Environment(\.accent) private var accent

	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			content.buttonStyle(.glassProminent).buttonBorderShape(.capsule).tint(accent)
		} else {
			content.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).tint(accent)
		}
	}
}

private struct GlassButton: ViewModifier {
	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			content.buttonStyle(.glass).buttonBorderShape(.capsule)
		} else {
			content.buttonStyle(.bordered).buttonBorderShape(.capsule)
		}
	}
}

private struct BarFloatingKey: EnvironmentKey {
	static let defaultValue = false
}

private extension EnvironmentValues {
	/// The page is scrolled, and what is in its `topBar` floats above it.
	var isBarFloating: Bool {
		get { self[BarFloatingKey.self] }
		set { self[BarFloatingKey.self] = newValue }
	}
}

private struct BarCapsule: ViewModifier {
	@Environment(\.isBarFloating) private var isFloating

	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			content
				.background {
					Capsule()
						.fill(Color(uiColor: .tertiarySystemFill))
						.opacity(isFloating ? 0 : 1)
				}
				.glassEffect(isFloating ? .regular.interactive() : .identity, in: .capsule)
				.animation(.smooth(duration: 0.3), value: isFloating)
		} else {
			content.background(Color(uiColor: .tertiarySystemFill), in: Capsule())
		}
	}
}

private struct GlassCapsule: ViewModifier {
	let tint: Color?

	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			content.glassEffect(.regular.tint(tint).interactive(), in: .capsule)
		} else {
			content.background(tint ?? Color(uiColor: .tertiarySystemFill), in: Capsule())
		}
	}
}

/// Glass around a button that can shrink to a circle with progress, in the middle or at the trailing edge.
/// While it shrinks, its color drains into the border, and the border becomes the progress ring.
///
/// The size is computed for every frame of the animation. If only the start and the end were known, what is inside
/// would move along with the leading edge.
struct ShrinkingGlass: ViewModifier, Animatable {
	/// 0 is the whole button, 1 the circle.
	var shrinking: CGFloat
	var progress: Double
	let alignment: Alignment
	let tint: Color?

	var animatableData: AnimatablePair<CGFloat, Double> {
		get { AnimatablePair(shrinking, progress) }
		set { (shrinking, progress) = (newValue.first, newValue.second) }
	}

	func body(content: Content) -> some View {
		GeometryReader { space in
			let size = space.size
			let circle = min(size.width, size.height)
			// The animation goes a bit too far before it settles, but the circle must not get cut off.
			let width = max(circle, size.width - (size.width - circle) * shrinking)
			let part = min(1, max(0, shrinking))
			Color.clear
				.frame(width: width, height: size.height)
				.overlay(alignment: alignment) { content.frame(width: size.width, height: size.height) }
				.overlay {
					ProgressBorder(progress: progress, line: ProgressRing.line(for: circle), track: 1 - (1 - ProgressBorder.track) * part)
						.opacity(min(1, part * 5))
				}
				.overlay(alignment: alignment) {
					// Comes after most of the text is gone.
					let visible = max(0, part - 0.4) / 0.6
					ProgressSymbol(progress: progress, size: circle).opacity(visible).blur(radius: (1 - visible) * 6)
				}
				.contentShape(Capsule())
				.glassCapsule(tint: tint)
				.frame(width: size.width, height: size.height, alignment: alignment)
		}
	}
}

private struct FloatingCapsule: ViewModifier {
	let opacity: Double

	func body(content: Content) -> some View {
		if #available(iOS 26.0, *) {
			content.glassEffect(.regular.tint(Color(uiColor: .systemBackground).opacity(opacity)), in: .capsule)
		} else {
			content
				.background(.regularMaterial, in: Capsule())
				.overlay { Capsule().strokeBorder(.primary.opacity(0.08)) }
				.shadow(color: .black.opacity(0.12), radius: 14, y: 5)
		}
	}
}

/// Delete in lists, menus and toolbars. The role alone only colors the text, the symbol would keep the accent color.
struct DeleteButton: View {
	var title: String = .localized("Delete")
	let action: () -> Void

	var body: some View {
		Button(title, systemImage: "trash", role: .destructive, action: action).tint(.red).listItemTint(.red)
	}
}

// MARK: - Bars and menus

/// Buttons in the title bar and symbols in menus are neutral. The accent color is for the content and main buttons.
struct BarItem<Content: View>: ToolbarContent {
	let placement: ToolbarItemPlacement
	@ViewBuilder let content: Content

	var body: some ToolbarContent {
		ToolbarItem(placement: placement) { content.tint(.primary) }
	}
}

struct BarItemGroup<Content: View>: ToolbarContent {
	let placement: ToolbarItemPlacement
	@ViewBuilder let content: Content

	var body: some ToolbarContent {
		ToolbarItemGroup(placement: placement) { content.tint(.primary) }
	}
}

/// Icon, name and detail of an app in the title bar, once the page is scrolled past them.
struct BarTitle: View {
	let icon: UIImage?
	let title: String
	let detail: String
	let maxWidth: CGFloat

	var body: some View {
		AtMost(width: maxWidth) { _content }
	}

	private var _content: some View {
		HStack(spacing: 10) {
			(icon.map(Image.init(uiImage:)) ?? Image("App_Unknown")).appIconStyle(size: 32)
			VStack(alignment: .leading, spacing: 0) {
				Text(title).font(.subheadline.weight(.semibold))
				if !detail.isEmpty {
					Text(detail).font(.caption).foregroundStyle(.secondary)
				}
			}
			.lineLimit(1)
		}
		.accessibilityElement(children: .combine)
	}
}

/// As wide as the content, up to a limit. Bars shrink everything that can get smaller, and texts would disappear.
private struct AtMost: Layout {
	let width: CGFloat

	func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
		let size = subviews[0].sizeThatFits(.unspecified)
		return CGSize(width: min(size.width, width), height: size.height)
	}

	func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
		subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
	}
}

extension View {
	/// Fades in and moves up a bit, like the content that scrolls below the title bar.
	func appearing(_ isVisible: Bool) -> some View {
		self
			.opacity(isVisible ? 1 : 0)
			.blur(radius: isVisible ? 0 : 5)
			.offset(y: isVisible ? 0 : 10)
			.animation(.smooth(duration: 0.3), value: isVisible)
			.allowsHitTesting(isVisible)
			.accessibilityHidden(!isVisible)
	}

	/// A context menu with neutral symbols.
	func actionMenu<Items: View>(@ViewBuilder _ items: () -> Items) -> some View {
		let items = items()
		return contextMenu { items.tint(.primary) }
	}

	/// For rows with a glass button and a context menu. Without it, iOS lifts only the button and leaves a hole for the row.
	@ViewBuilder
	func liftsWholeRow() -> some View {
		if #available(iOS 26.0, *) {
			contentShape(.contextMenuPreview, WholeRow())
		} else {
			self
		}
	}
}

/// The content of a row together with the space that lists put around it.
private struct WholeRow: Shape {
	func path(in rect: CGRect) -> Path {
		Path(roundedRect: rect.insetBy(dx: -16, dy: -15), cornerRadius: 14, style: .continuous)
	}
}

// MARK: - Surfaces

extension View {
	/// The rounded surface behind cards outside of lists.
	func surface() -> some View {
		self
			.padding(16)
			.frame(maxWidth: .infinity, alignment: .leading)
			.background(
				Color(uiColor: .secondarySystemGroupedBackground).opacity(0.75),
				in: RoundedRectangle(cornerRadius: 22, style: .continuous)
			)
			.overlay { RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.primary.opacity(0.06)) }
	}

	/// Keeps lists readable on wide screens.
	func column(_ width: CGFloat = 680) -> some View { modifier(Column(width: width)) }
}

private struct Column: ViewModifier {
	let width: CGFloat
	@State private var _space = Space()

	private struct Space: Equatable {
		var margin: CGFloat = 0
		/// The sidebar of the iPad covers a part of the list.
		var leading: CGFloat = 0
		var trailing: CGFloat = 0
	}

	func body(content: Content) -> some View {
		if #available(iOS 18.0, *) {
			content
				.contentMargins(.leading, _space.margin > 24 ? _space.margin + _space.leading : nil, for: .scrollContent)
				.contentMargins(.trailing, _space.margin > 24 ? _space.margin + _space.trailing : nil, for: .scrollContent)
				.onGeometryChange(for: Space.self) { page in
					Space(
						margin: max(0, (page.size.width - width) / 2),
						leading: page.safeAreaInsets.leading,
						trailing: page.safeAreaInsets.trailing
					)
				} action: { _space = $0 }
		} else {
			content
		}
	}
}

// MARK: - Progress

/// The ring around an icon while it is signed. It turns with the clock, like on the Mac.
struct SigningRing: View {
	@Environment(\.accessibilityReduceMotion) private var reduceMotion
	@Environment(\.accent) private var accent
	@State private var _start = Date.now

	var size: CGFloat = 132

	var body: some View {
		TimelineView(.animation) { timeline in
			let turns = timeline.date.timeIntervalSince(_start) / (reduceMotion ? 6 : 1.4)
			RoundedRectangle(cornerRadius: size * 0.26, style: .continuous)
				.strokeBorder(
					AngularGradient(
						stops: [
							.init(color: accent.opacity(0), location: 0),
							.init(color: accent, location: 0.94),
							.init(color: accent.opacity(0), location: 1)
						],
						center: .center,
						angle: .degrees(turns.truncatingRemainder(dividingBy: 1) * 360)
					),
					lineWidth: 3
				)
		}
		.frame(width: size, height: size)
		.transaction { $0.animation = nil }
		.accessibilityHidden(true)
	}
}

/// A ring that fills up around an icon.
struct ProgressOutline: View {
	@Environment(\.accent) private var accent

	let progress: Double
	var size: CGFloat = 112
	var lineWidth: CGFloat = 3

	private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: size * 0.26, style: .continuous) }

	var body: some View {
		ZStack {
			shape.stroke(.primary.opacity(0.1), lineWidth: lineWidth)
			shape
				.trim(from: 0, to: min(1, max(0, progress)))
				.stroke(accent, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
		}
		.frame(width: size, height: size)
		.animation(.smooth, value: progress)
		.accessibilityHidden(true)
	}
}

/// Shows the label as it is. The plain style fades it while the button is disabled, and progress should stay easy to read.
struct StillButtonStyle: ButtonStyle {
	func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Progress along the inner edge of a capsule or circle, from the middle of the top.
struct ProgressBorder: View {
	/// How visible the part is that is not done yet.
	static let track = 0.2

	@Environment(\.accent) private var accent

	let progress: Double
	let line: CGFloat
	var track = Self.track

	var body: some View {
		ZStack {
			Capsule().strokeBorder(accent.opacity(track), lineWidth: line)
			Edge()
				.trim(from: 0, to: min(1, max(0.03, progress)))
				.stroke(accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
				.padding(line / 2)
		}
		.clipShape(Capsule())
	}

	/// The edge of a capsule. The one from SwiftUI does not start at the top.
	private struct Edge: Shape {
		func path(in rect: CGRect) -> Path {
			let radius = min(rect.width, rect.height) / 2
			var path = Path()
			path.move(to: CGPoint(x: rect.midX, y: rect.minY))
			path.addArc(
				center: CGPoint(x: rect.maxX - radius, y: rect.midY), radius: radius,
				startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false
			)
			path.addArc(
				center: CGPoint(x: rect.minX + radius, y: rect.midY), radius: radius,
				startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false
			)
			path.closeSubpath()
			return path
		}
	}
}

/// What a tap on the progress does: stop, or nothing more while the app is unpacked.
struct ProgressSymbol: View {
	@Environment(\.accent) private var accent

	let progress: Double
	/// The size of the ring around it.
	let size: CGFloat

	var body: some View {
		let canCancel = ProgressRing.canCancel(progress)
		// Both always exist, so that they do not move apart when they are exchanged while the button changes its size.
		ZStack {
			_symbol("stop.fill").opacity(canCancel ? 1 : 0)
			_symbol("archivebox.fill").opacity(canCancel ? 0 : 1)
		}
		.foregroundStyle(accent)
		.frame(width: size, height: size)
	}

	private func _symbol(_ name: String) -> some View {
		// Resizable, because the size of a font adds uneven space around symbols.
		Image(systemName: name).resizable().scaledToFit().frame(width: size * 0.3, height: size * 0.3)
	}
}

/// It is as big as the glass behind it, so that the ring is the edge of the button.
struct ProgressRing: View {
	let progress: Double
	let size: CGFloat

	static func canCancel(_ progress: Double) -> Bool { progress <= 0.75 }
	static func line(for size: CGFloat) -> CGFloat { size / 10 }

	var body: some View {
		ZStack {
			ProgressBorder(progress: progress, line: Self.line(for: size))
			ProgressSymbol(progress: progress, size: size)
		}
		.frame(width: size, height: size)
		.animation(.smooth, value: progress)
	}
}

/// The small round progress in rows. A tap stops it as long as that is possible.
struct ProgressCircle: View {
	let progress: Double
	let cancel: () -> Void

	var body: some View {
		Button(action: cancel) {
			ProgressRing(progress: progress, size: 34)
				.glassCapsule()
				.contentShape(Circle())
		}
		.buttonStyle(StillButtonStyle())
		.disabled(!ProgressRing.canCancel(progress))
		.accessibilityLabel(Text(verbatim: .localized("Cancel")))
		.accessibilityValue(Text(progress, format: .percent.precision(.fractionLength(0))))
	}
}

// MARK: - Rows

/// Symbol, name and detail, for everything that is not an app.
struct SymbolRow<Trailing: View>: View {
	let symbol: String
	let title: String
	let detail: String
	@ViewBuilder var trailing: Trailing

	var body: some View {
		HStack(spacing: 14) {
			Image(systemName: symbol)
				.font(.title3)
				.foregroundStyle(.tint)
				.frame(width: 28)
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.fontWeight(.medium)
					.lineLimit(1)
					.truncationMode(.middle)
				if !detail.isEmpty {
					Text(detail)
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
			trailing
		}
		.padding(.vertical, 4)
	}
}

extension SymbolRow where Trailing == EmptyView {
	init(symbol: String, title: String, detail: String) {
		self.init(symbol: symbol, title: title, detail: detail) { EmptyView() }
	}
}

// MARK: - Helpers

extension Binding where Value == Bool {
	/// True while there is a value. Setting it to false clears the value.
	init<T>(presence value: Binding<T?>) {
		self.init(get: { value.wrappedValue != nil }, set: { if !$0 { value.wrappedValue = nil } })
	}
}

extension Collection where Element == String {
	/// "Version 1.2 · 3 days ago"
	var dotted: String { filter { !$0.isEmpty }.joined(separator: " · ") }
}

extension Date {
	var relativeText: String { formatted(.relative(presentation: .named, unitsStyle: .abbreviated)) }
}
