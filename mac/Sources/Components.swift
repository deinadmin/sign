import SwiftUI

nonisolated extension ShapeStyle where Self == Color {
    /// The middle of the gradient in the app icon, the same as AccentColor in the asset catalog.
    /// Glass and the sidebar need it by value: they turn the accent color into the system blue.
    static var brand: Color { Color(.displayP3, red: 0.245, green: 0.44, blue: 0.975) }
}

/// An app icon with the iOS shape and a soft shadow.
struct AppIcon: View {
    let image: NSImage?
    var size: CGFloat = 44

    private var shape: RoundedRectangle { .rect(cornerRadius: size * 0.2237, style: .continuous) }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).scaledToFill()
            } else {
                shape.fill(.quaternary)
                    .overlay {
                        Image(systemName: "app.dashed").font(.system(size: size * 0.45, weight: .light))
                            .foregroundStyle(.secondary)
                    }
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay { shape.strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
        .shadow(color: .black.opacity(0.16), radius: size * 0.12, y: size * 0.06)
        .accessibilityHidden(true)
    }
}

/// The colours of the icon as a faint glow behind the content.
/// Keep it outside of views with a scaling transition: they lay it out below the
/// toolbar while they animate, and it jumps up when they are done. It only fades.
struct Ambience: View {
    let image: NSImage?

    var body: some View {
        GeometryReader { space in
            if let image {
                Image(nsImage: image).resizable()
                    .frame(width: space.size.width * 0.9, height: 260)
                    .blur(radius: 90)
                    .saturation(1.4)
                    .opacity(0.32)
                    .position(x: space.size.width / 2, y: 40)
                    .transition(.opacity)
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct TrustLabel: View {
    let identity: Identity
    let trust: Trust?

    var body: some View {
        HStack(spacing: 5) {
            if trust == .checking, identity.problem == nil {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: symbol)
            }
            Text(text)
        }
        .font(.callout.weight(.medium))
        .foregroundStyle(color)
        .contentTransition(.opacity)
    }

    private var bad: Bool { identity.problem != nil || trust == .revoked || trust == .expired }
    private var symbol: String {
        bad ? "xmark.circle.fill" : trust == .valid ? "checkmark.circle.fill" : "questionmark.circle.fill"
    }
    private var color: Color {
        bad ? .red : trust == .valid ? .green : trust == .checking ? .secondary : .orange
    }
    private var text: String {
        if let problem = identity.problem { return problem.prefix(1).uppercased() + problem.dropFirst() }
        return switch trust {
        case .valid: "Valid"
        case .revoked: "Revoked"
        case .expired: "Expired"
        case .checking: "Checking"
        default: "Not verified"
        }
    }
}

/// QR code with round modules, always dark on white so that every camera reads it.
struct QRCode: View {
    let rows: [String]
    var label = "QR code to install the app"

    var body: some View {
        Canvas { context, size in
            let cells = rows.map { Array($0.utf8) }
            let n = cells.count, unit = size.width / CGFloat(n)
            let finders = [(0, 0), (n - 7, 0), (0, n - 7)]
            var dots = Path()
            for y in 0..<n {
                for x in 0..<n where cells[y][x] == 49 {
                    if finders.contains(where: { x >= $0.0 && x < $0.0 + 7 && y >= $0.1 && y < $0.1 + 7 }) { continue }
                    dots.addEllipse(in: CGRect(x: CGFloat(x) * unit, y: CGFloat(y) * unit, width: unit, height: unit)
                        .insetBy(dx: unit * 0.03, dy: unit * 0.03))
                }
            }
            for (x, y) in finders {
                let box = CGRect(x: CGFloat(x) * unit, y: CGFloat(y) * unit, width: unit * 7, height: unit * 7)
                context.stroke(Path(roundedRect: box.insetBy(dx: unit / 2, dy: unit / 2), cornerRadius: unit * 1.7, style: .continuous),
                               with: .color(.black), lineWidth: unit)
                dots.addRoundedRect(in: box.insetBy(dx: unit * 2, dy: unit * 2),
                                    cornerSize: CGSize(width: unit * 0.9, height: unit * 0.9), style: .continuous)
            }
            context.fill(dots, with: .color(.black))
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityLabel(label)
    }
}

/// Lists with nothing in them.
struct EmptyState: View {
    let title: String, symbol: String, text: String
    var button: (label: String, action: () -> Void)?

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: symbol)
        } description: { Text(text) } actions: {
            if let button { Button(button.label, action: button.action).prominent().pill() }
        }
    }
}

extension View {
    /// An even blur behind the whole toolbar. It stays where it is while pages move below it.
    func titleBar() -> some View {
        scrollEdgeEffectHidden(for: .top)
            .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
            .overlay(alignment: .top) {
                Color.clear.frame(height: 0)
                    .background(alignment: .bottom) { Divider().opacity(0.6) }
                    .background(.regularMaterial, ignoresSafeAreaEdges: .top)
                    .allowsHitTesting(false)
            }
    }

    /// The main button of a screen.
    func prominent() -> some View { modifier(Prominent()) }

    /// The rounded surface behind lists and cards.
    func surface() -> some View {
        background(.background.secondary.opacity(0.7), in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.primary.opacity(0.07)) }
    }

    /// Rounds glass buttons in the content like the ones in the toolbar. macOS gives them small corners by default.
    func pill() -> some View { buttonBorderShape(.capsule).controlSize(.large) }

    /// Grouped form in a readable column, with the scroll bar at the window edge.
    func column(_ width: CGFloat) -> some View { modifier(Column(width: width)) }
}

private struct Prominent: ViewModifier {
    @Environment(\.accent) private var accent

    func body(content: Content) -> some View { content.buttonStyle(.glassProminent).tint(accent) }
}

private struct Column: ViewModifier {
    let width: CGFloat
    @State private var margin: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.horizontal, margin, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { max(0, ($0.size.width - width) / 2) } action: { margin = $0 }
    }
}
