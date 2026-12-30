import AltSourceKit
import SwiftUI

/// Get, then the progress, then Sign. The button shrinks to a circle whose border is the progress,
/// the same as on the iPhone (ios/Sign/Views/Design/Design.swift).
struct GetButton: View {
    enum Place {
        case row
        /// The main button of the page.
        case page
        /// In the toolbar, as big as the other buttons there.
        case bar
    }

    @Environment(\.accent) private var accent
    @Environment(Store.self) private var store
    let catalog: Catalog
    let app: ASRepository.App
    var version: ASRepository.App.Version?
    var place = Place.row
    var isProminent = true
    /// It stays when the download ends, while the ring turns into the button again.
    @State private var progress = 0.0
    @State private var isAskingToStop = false

    private var url: URL? { app.downloadURL(of: version) }
    /// Like other glass buttons in the content and in the toolbar.
    private var height: CGFloat { place == .bar ? 36 : 28 }

    var body: some View {
        let download = catalog.download(of: app, version)
        let (isLoading, current, file): (Bool, Double?, URL?) = switch download {
        case .running(let progress): (true, progress, nil)
        case .done(let file): (false, nil, file)
        case nil: (false, nil, nil)
        }
        let title = file == nil ? "Get" : "Sign"
        let isAvailable = isLoading || file != nil || url != nil
        let isColored = isProminent || file != nil
        // In a row the button shrinks towards the edge, in line with the buttons above and below.
        let alignment: Alignment = place == .page ? .center : .trailing

        Button { tapped(isLoading, file) } label: {
            // The label keeps the space, so nothing around the button moves. The text is inside of the glass,
            // which stretches it along, and it always exists: a view that gets removed would move with the edge.
            label(title).hidden().overlay {
                label(title)
                    .foregroundStyle(isColored ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                    .opacity(isLoading ? 0 : isAvailable ? 1 : 0.5)
                    .blur(radius: isLoading ? 6 : 0)
                    .modifier(ShrinkingGlass(shrinking: isLoading ? 1 : 0, progress: progress, isSpinning: isLoading && current == nil,
                                             alignment: alignment, tint: isLoading || !isColored ? nil : isAvailable ? accent : .gray))
            }
        }
        .buttonStyle(StillButtonStyle())
        .disabled(!isAvailable)
        .help(isLoading ? "Stop the download" : "")
        .accessibilityLabel(isLoading ? "Stop downloading \(app.currentName)" : "\(title) \(app.currentName)")
        .accessibilityValue(current.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "")
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: isLoading)
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: title)
        .onChange(of: isLoading) { if isLoading { progress = current ?? 0 } else { isAskingToStop = false } }
        .alert("Stop Download?", isPresented: $isAskingToStop) {
            Button("Stop", role: .destructive) { if let url { catalog.cancel(url) } }
            Button("Keep Downloading", role: .cancel) {}
        } message: {
            Text("“\(app.currentName)” has to be downloaded from the beginning after that.")
        }
        .onChange(of: current, initial: true) { if let current { withAnimation(.smooth) { progress = current } } }
    }

    private func label(_ title: String) -> some View {
        Text(title)
            .fontWeight(.medium)
            .fixedSize()
            .padding(.horizontal, place == .bar ? 14 : 13)
            .frame(minWidth: place == .page ? 136 : height, minHeight: height)
    }

    private func tapped(_ isLoading: Bool, _ file: URL?) {
        if isLoading {
            isAskingToStop = true
        } else if let file {
            catalog.findDownloads()
            if case .done = catalog.download(of: app, version) { store.openIPA(file) }
        } else {
            // Not right in the action of the button: changes made there do not animate, and it would jump to the circle.
            Task { catalog.download(app, version: version) }
        }
    }
}

/// Deletes the downloaded file of an app. Only there while the app is ready to be signed.
struct DeleteDownloadButton: View {
    let catalog: Catalog
    let app: ASRepository.App
    /// Asks before `Store.deleteDownload`.
    let delete: (Downloaded) -> Void

    struct Downloaded { let name: String, file: URL }

    var body: some View {
        if case .done(let file) = catalog.download(of: app, nil) {
            Button("Move to Trash", systemImage: "trash", role: .destructive) { delete(Downloaded(name: app.currentName, file: file)) }
        }
    }
}

/// The main button of the page. Next to it are more actions, once the app is ready to be signed.
struct GetActions: View {
    let catalog: Catalog
    let app: ASRepository.App
    let delete: (DeleteDownloadButton.Downloaded) -> Void

    var body: some View {
        let isDone = if case .done = catalog.download(of: app, nil) { true } else { false }
        HStack(spacing: 8) {
            GetButton(catalog: catalog, app: app, place: .page)
            if isDone {
                Menu { DeleteDownloadButton(catalog: catalog, app: app, delete: delete) } label: {
                    Image(systemName: "ellipsis").fontWeight(.medium).frame(width: 28, height: 28).contentShape(.circle)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .glassEffect(.regular.interactive(), in: .circle)
                .accessibilityLabel("More")
                .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .animation(.spring(response: 0.45, dampingFraction: 0.78), value: isDone)
    }
}

/// Shows the label as it is. The plain style fades it while it is pressed or disabled, here the glass reacts.
private struct StillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

/// Glass around a button that can shrink to a circle with progress, in the middle or at the trailing edge.
/// While it shrinks, its color drains into the border, and the border becomes the progress ring.
///
/// The size is computed for every frame of the animation. If only the start and the end were known, what is inside
/// would move along with the leading edge.
private struct ShrinkingGlass: ViewModifier, Animatable {
    @Environment(\.accent) private var accent
    /// 0 is the whole button, 1 the circle.
    var shrinking: CGFloat
    var progress: Double
    /// The size of the download is not known.
    let isSpinning: Bool
    let alignment: Alignment
    let tint: Color?

    nonisolated var animatableData: AnimatablePair<CGFloat, Double> {
        get { AnimatablePair(shrinking, progress) }
        set { (shrinking, progress) = (newValue.first, newValue.second) }
    }

    func body(content: Content) -> some View {
        GeometryReader { space in
            let size = space.size
            let circle = min(size.width, size.height), line = circle / 10
            // The animation goes a bit too far before it settles, but the circle must not get cut off.
            let width = max(circle, size.width - (size.width - circle) * shrinking)
            let part = min(1, max(0, shrinking))
            // The symbol comes after most of the text is gone.
            let visible = max(0, part - 0.4) / 0.6
            Color.clear
                .frame(width: width, height: size.height)
                .overlay(alignment: alignment) { content.frame(width: size.width, height: size.height) }
                .overlay {
                    ProgressBorder(progress: isSpinning ? 0 : max(0.03, progress), line: line, track: 1 - 0.8 * part)
                        .opacity(min(1, part * 5))
                }
                .overlay(alignment: alignment) {
                    ZStack {
                        if isSpinning { Spinner(line: line).transition(.opacity) }
                        // Resizable, because the size of a font adds uneven space around symbols.
                        Image(systemName: "stop.fill").resizable().scaledToFit().foregroundStyle(accent)
                            .frame(width: circle * 0.3, height: circle * 0.3)
                    }
                    .frame(width: circle, height: circle)
                    .opacity(visible).blur(radius: (1 - visible) * 6)
                    .animation(.smooth, value: isSpinning)
                }
                .contentShape(.capsule)
                .glassEffect(.regular.tint(tint).interactive(), in: .capsule)
                .frame(width: size.width, height: size.height, alignment: alignment)
        }
    }
}

/// Progress along the inner edge of a capsule or circle, from the middle of the top.
private struct ProgressBorder: View {
    @Environment(\.accent) private var accent
    let progress: Double
    let line: CGFloat
    /// How visible the part is that is not done yet.
    let track: Double

    var body: some View {
        ZStack {
            Capsule().strokeBorder(accent.opacity(track), lineWidth: line)
            Edge().trim(from: 0, to: min(1, progress))
                .stroke(accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .padding(line / 2)
                .opacity(progress > 0 ? 1 : 0)
        }
        .clipShape(.capsule)
    }

    /// The edge of a capsule. The one from SwiftUI does not start at the top.
    private struct Edge: Shape {
        nonisolated func path(in rect: CGRect) -> Path {
            let radius = min(rect.width, rect.height) / 2
            var path = Path()
            path.move(to: CGPoint(x: rect.midX, y: rect.minY))
            path.addArc(center: CGPoint(x: rect.maxX - radius, y: rect.midY), radius: radius,
                        startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
            path.addArc(center: CGPoint(x: rect.minX + radius, y: rect.midY), radius: radius,
                        startAngle: .degrees(90), endAngle: .degrees(270), clockwise: false)
            path.closeSubpath()
            return path
        }
    }
}

/// A part of the ring that turns with the clock while the size of the download is unknown.
private struct Spinner: View {
    @Environment(\.accent) private var accent
    let line: CGFloat

    var body: some View {
        TimelineView(.animation) { timeline in
            Circle().trim(from: 0, to: 0.25)
                .stroke(accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .padding(line / 2)
                .rotationEffect(.degrees(timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360 - 90))
        }
        .transaction { $0.animation = nil }
    }
}
