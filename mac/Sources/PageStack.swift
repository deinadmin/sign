import SwiftUI

/// A page that slides over a list and back, like on the iPhone. Two fingers on the trackpad move it away.
/// NavigationStack on the Mac just swaps the views and does not know the gesture.
struct PageStack<Item: Identifiable, List: View, Page: View>: View {
    @Binding var item: Item?
    @ViewBuilder let list: List
    @ViewBuilder let page: (Item) -> Page

    /// The page on the screen. It stays while it slides out.
    @State private var shown: Item?
    /// 0 is the list, 1 the page.
    @State private var position: CGFloat = 0
    /// The page is at rest above the list. The list is hidden then: the blur below the toolbar would show it instead of the page.
    @State private var isCovered = false
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var animation: Animation { reduceMotion ? .smooth(duration: 0.2) : .spring(response: 0.42, dampingFraction: 1) }

    var body: some View {
        ZStack {
            list
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background { Color(nsColor: .windowBackgroundColor).ignoresSafeArea(edges: .vertical) }  // covers the glow of the page
                .overlay { Color.black.opacity(0.18 * position).ignoresSafeArea().allowsHitTesting(false) }
                .offset(x: reduceMotion ? 0 : -0.3 * width * position)
                .opacity(isCovered ? 0 : 1)
                .allowsHitTesting(shown == nil)
                .accessibilityHidden(shown != nil)
            if let shown {
                page(shown)
                    .id(shown.id)
                    .clipShape(Column())
                    .background {
                        Color(nsColor: .windowBackgroundColor).ignoresSafeArea(edges: .vertical)
                            .shadow(color: .black.opacity(position < 1 ? 0.25 : 0), radius: 14)
                    }
                    .offset(x: reduceMotion ? 0 : width * (1 - position))
                    .opacity(reduceMotion ? position : 1)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(Column())
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background { BackSwipe(isEnabled: item != nil, move: move, end: end) }
        .onChange(of: item?.id) {
            if let item {
                shown = item
                withAnimation(animation) { position = 1 } completion: { settle() }
            } else if shown != nil, position > 0 {
                isCovered = false
                withAnimation(animation) { position = 0 } completion: { settle() }
            }
        }
    }

    /// The page follows the fingers.
    private func move(_ distance: CGFloat) {
        guard width > 0 else { return }
        isCovered = false
        position = min(1, max(0, position - distance / width))
    }

    /// The fingers are lifted. The page goes on as fast as they were, to the side where it would end up.
    private func end(_ speed: CGFloat) {
        guard width > 0 else { return }
        isCovered = false
        let speed = speed / width  // in pages per second
        let isBack = 1 - position + speed * 0.2 > 0.5
        let rest = isBack ? position : 1 - position
        let start = rest > 0.01 ? min(12, max(0, (isBack ? speed : -speed) / rest)) : 0
        withAnimation(reduceMotion ? animation : .interpolatingSpring(duration: 0.35, bounce: 0, initialVelocity: start)) {
            position = isBack ? 0 : 1
            if isBack { item = nil }
        } completion: { settle() }
    }

    private func settle() {
        if item == nil { shown = nil } else if position == 1 { isCovered = true }
    }

    /// Cuts off what is next to the column, but not what is below the toolbar.
    private struct Column: Shape {
        nonisolated func path(in rect: CGRect) -> Path { Path(rect.insetBy(dx: 0, dy: -200)) }
    }
}

/// The gesture that goes back in Safari and the Finder, if it is on in System Settings under Trackpad.
private struct BackSwipe: NSViewRepresentable {
    let isEnabled: Bool
    /// How far the fingers moved to the right since the last call.
    let move: (CGFloat) -> Void
    /// How fast they were at the end, in points per second.
    let end: (CGFloat) -> Void

    func makeNSView(context: Context) -> Tracker { Tracker() }

    func updateNSView(_ view: Tracker, context: Context) { view.swipe = self }

    final class Tracker: NSView {
        var swipe: BackSwipe?
        private var monitor: Any?
        private var isTracking = false
        private var speed: CGFloat = 0
        private var last: TimeInterval = 0

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe]) { [weak self] event in
                self?.handle(event) == true ? nil : event
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// True if the event is part of the gesture.
        private func handle(_ event: NSEvent) -> Bool {
            if isTracking, event.type == .scrollWheel { return follow(event) }
            guard let swipe, swipe.isEnabled, let window, event.window === window, window.attachedSheet == nil,
                  bounds.contains(convert(event.locationInWindow, from: nil)) else { return false }
            if event.type == .swipe {  // three fingers, all at once
                guard event.deltaX > 0 else { return false }
                swipe.end(3000)
                return true
            }
            guard NSEvent.isSwipeTrackingFromScrollEventsEnabled, event.phase == .began,
                  event.scrollingDeltaX > abs(event.scrollingDeltaY), !canScrollBack(at: event.locationInWindow) else { return false }
            (isTracking, speed, last) = (true, 0, event.timestamp)
            swipe.move(event.scrollingDeltaX)
            return true
        }

        private func follow(_ event: NSEvent) -> Bool {
            if event.phase == .changed {
                let time = event.timestamp - last
                if time > 0 { speed = 0.6 * speed + 0.4 * event.scrollingDeltaX / time }
                last = event.timestamp
                swipe?.move(event.scrollingDeltaX)
            } else {
                isTracking = false
                swipe?.end(event.phase == .ended && event.timestamp - last < 0.1 ? speed : 0)
            }
            return true
        }

        /// The screenshots scroll first, until they are at the start.
        private func canScrollBack(at point: CGPoint) -> Bool {
            guard let content = window?.contentView else { return false }
            // The list below the page has scroll views too, but it is moved to the side.
            let edge = convert(bounds, to: nil).maxX
            return scrollViews(in: content, at: point).contains { page in
                abs(page.convert(page.bounds, to: nil).maxX - edge) < 1 && scrollViews(in: page.contentView, at: point).contains { row in
                    guard let document = row.documentView, document.frame.width > row.contentView.bounds.width + 1 else { return false }
                    return row.contentView.bounds.minX > document.frame.minX + 1
                }
            }
        }

        /// The outermost ones. `hitTest` does not find those of SwiftUI.
        private func scrollViews(in view: NSView, at point: CGPoint) -> [NSScrollView] {
            view.subviews.flatMap { child in
                guard let scroll = child as? NSScrollView else { return scrollViews(in: child, at: point) }
                return scroll.bounds.contains(scroll.convert(point, from: nil)) ? [scroll] : []
            }
        }
    }
}
