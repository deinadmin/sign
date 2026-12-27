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
	@ViewBuilder
	func accent(_ color: Color?) -> some View {
		if let color {
			environment(\.accent, color).tint(color)
		} else {
			self
		}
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

/// The big glass tile on start screens.
struct GlassTile: View {
	let symbol: String
	var size: CGFloat = 132

	private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: size * 0.23, style: .continuous) }

	var body: some View {
		let image = Image(systemName: symbol)
			.font(.system(size: size * 0.46, weight: .ultraLight))
			.foregroundStyle(.tint)
			.frame(width: size, height: size)
			.contentShape(shape)

		if #available(iOS 26.0, *) {
			image.glassEffect(.regular.interactive(), in: .capsule)
		} else {
			image
				.background(.regularMaterial, in: shape)
				.overlay { shape.strokeBorder(.primary.opacity(0.08)) }
				.shadow(color: .black.opacity(0.08), radius: 14, y: 6)
		}
	}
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

// MARK: - Buttons

extension View {
	/// The main button of a screen.
	func prominent() -> some View { modifier(ProminentButton()) }

	/// The second choice next to a prominent button.
	func glassButton() -> some View { modifier(GlassButton()) }

	/// Glass that can change its size and color, for buttons that turn into something else.
	func glassCapsule(tint: Color? = nil) -> some View { modifier(GlassCapsule(tint: tint)) }

	/// The floating capsule at the bottom edge. The lower the opacity, the more of the content behind it is visible.
	func floatingCapsule(opacity: Double = 0.7) -> some View { modifier(FloatingCapsule(opacity: opacity)) }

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

/// Delete in menus and toolbars. The role alone only colors the text, the symbol would keep the accent color.
struct DeleteButton: View {
	var title: String = .localized("Delete")
	let action: () -> Void

	var body: some View {
		Button(title, systemImage: "trash", role: .destructive, action: action).tint(.red)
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
	@State private var _margin: CGFloat = 0

	func body(content: Content) -> some View {
		if #available(iOS 18.0, *) {
			content
				.contentMargins(.horizontal, _margin > 24 ? _margin : nil, for: .scrollContent)
				.onGeometryChange(for: CGFloat.self) { max(0, ($0.size.width - width) / 2) } action: { _margin = $0 }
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
