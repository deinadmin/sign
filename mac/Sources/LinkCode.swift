import SwiftUI

/// The QR code of a temporary link, what happens with it, and buttons to share or replace it.
struct LinkCode: View {
    @Environment(\.accent) private var accent
    let link: LinkState?
    let label: String
    let renew: () -> Void
    @State private var copied = false

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white)
                if let code = link?.code {
                    QRCode(rows: code, label: label).padding(18).transition(.blurReplace)
                } else if link?.status == "failed" {
                    VStack(spacing: 10) {
                        Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                        Text(link?.error ?? "No connection").font(.callout).multilineTextAlignment(.center)
                    }
                    .foregroundStyle(.black.opacity(0.6)).padding(20)
                } else {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.small).environment(\.colorScheme, .light)
                        Text("Creating a secure link").font(.callout).foregroundStyle(.black.opacity(0.5))
                    }
                }
            }
            .aspectRatio(1, contentMode: .fit)
            status.font(.callout).frame(height: 18)
            HStack(spacing: 8) {
                if let text = link?.url, let url = URL(string: text) {
                    Button(copied ? "Copied" : "Copy Link", systemImage: copied ? "checkmark" : "link") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(text, forType: .string)
                        withAnimation(.snappy) { copied = true }
                        Task {
                            try? await Task.sleep(for: .seconds(1.6))
                            withAnimation(.snappy) { copied = false }
                        }
                    }
                    .contentTransition(.symbolEffect(.replace))
                    ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up").frame(width: 16, height: 16) }
                        .labelStyle(.iconOnly).buttonBorderShape(.circle).help("Share the link")
                }
                if link?.status != "starting", link != nil {
                    Button { renew() } label: { Label("New Link", systemImage: "arrow.clockwise").frame(width: 16, height: 16) }
                        .labelStyle(.iconOnly).buttonBorderShape(.circle).help("Replace the link with a new one")
                }
            }
            .buttonStyle(.glass)
            .pill()
            .frame(height: 32)
        }
    }

    @ViewBuilder private var status: some View {
        switch link?.activity {
        case "opened": Label("Link opened", systemImage: "eye").foregroundStyle(.secondary)
        case "downloading": ProgressView(value: link?.progress ?? 0).tint(accent)
        case "downloaded": Label("Downloaded", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        default:
            Text(link?.url == nil ? " " : "Works anywhere while this is open").foregroundStyle(.secondary)
        }
    }
}
