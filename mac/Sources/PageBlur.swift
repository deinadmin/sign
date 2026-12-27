import SwiftUI

extension EnvironmentValues {
    /// The screen in the detail column. One that is fading out sees here that it is no longer its turn.
    @Entry var page = ""
}

extension View {
    /// A screen of the detail column. It fades in and out, and keeps its color until it is gone.
    func page() -> some View { modifier(PageAccent()).transition(.opacity) }
}

private struct PageAccent: ViewModifier {
    @Environment(\.accent) private var accent
    @Environment(\.page) private var page
    /// The page this is, and its last color.
    @State private var own: String?
    @State private var color: Color?

    private var isCurrent: Bool { own == nil || own == page }

    func body(content: Content) -> some View {
        content
            .environment(\.accent, isCurrent ? accent : color ?? accent)
            .onChange(of: accent, initial: true) {
                if own == nil { own = page }
                if own == page { color = accent }
            }
    }
}

/// Blurs the column it is in for a moment while one page fades into the next. Together they look like `.blurReplace`.
/// That transition also scales the pages, so SwiftUI lays out both of them for every frame. A page with a form
/// needs longer for that than a frame lasts. The fade alone is cheap, and Core Animation blurs outside of the app.
struct PageBlur: NSViewRepresentable {
    /// For the fade.
    static let animation = Animation.smooth(duration: duration)
    private static let duration = 0.38

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let page: String

    func makeCoordinator() -> Coordinator { Coordinator(page) }
    func makeNSView(context: Context) -> NSView { Anchor() }

    /// SwiftUI calls this in the same update that swaps the pages, so that both start together.
    func updateNSView(_ view: NSView, context: Context) {
        let state = context.coordinator
        guard state.page != page else { return }
        state.page = page
        var column = view.superview
        while let current = column, !String(describing: type(of: current)).contains("HostingView") { column = current.superview }
        guard context.transaction.animation != nil, !reduceMotion, let layer = column?.layer, let blur = Self.blur?.copy() as? NSObject else { return }

        let radius = "filters.pageBlur.inputRadius"
        let soften = CAKeyframeAnimation(keyPath: radius)
        // A page that is still blurred goes on from there.
        soften.values = [layer.presentation()?.value(forKeyPath: radius) as? CGFloat ?? 0, 7, 0]
        soften.keyTimes = [0, 0.35, 1]
        soften.timingFunctions = [CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut)]
        soften.duration = Self.duration
        blur.setValue("pageBlur", forKey: "name")
        blur.setValue(0, forKey: "inputRadius")
        layer.filters = [blur]
        layer.add(soften, forKey: "pageBlur")
        state.end?.cancel()
        state.end = Task { [weak layer] in
            try? await Task.sleep(for: .seconds(Self.duration + 0.1))
            if !Task.isCancelled { layer?.filters = nil }
        }
    }

    final class Coordinator {
        var page: String
        var end: Task<Void, Never>?
        init(_ page: String) { self.page = page }
    }

    private final class Anchor: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    /// Not documented, like the filter of `ProgressiveBlur`. Without it the pages only fade.
    private static let blur: NSObject? = {
        let make = Selector(("filterWithType:"))
        guard let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: make) else { return nil }
        return type.perform(make, with: "gaussianBlur")?.takeUnretainedValue() as? NSObject
    }()
}
