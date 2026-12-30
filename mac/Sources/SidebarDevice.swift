import SwiftUI

/// Number: updates. Symbol at the end: reachable for installing. Green dot: paired, syncs through Cloudflare.
struct SidebarDevice: View {
    @Environment(\.accent) private var accent
    let entry: DeviceEntry
    let updates: Int

    var body: some View {
        Label {
            HStack(spacing: 6) {
                Text(entry.name).lineLimit(1)
                Spacer(minLength: 4)
                if updates > 0 {
                    Text(updates, format: .number).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.white)
                        .padding(.horizontal, 6).padding(.vertical, 1)
                        .background(accent, in: .capsule)
                }
                if entry.isOnline {
                    Image(systemName: entry.device?.link == "USB" ? "cable.connector" : "wifi")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if entry.phone != nil { Circle().fill(.green).frame(width: 7, height: 7) }
            }
        } icon: { Image(systemName: entry.symbol).foregroundStyle(accent) }
            .foregroundStyle(entry.isOnline || entry.phone != nil ? .primary : .secondary)
            .help(entry.notes.joined(separator: " · "))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(([entry.name] + entry.notes + (updates > 0 ? ["\(updates) updates"] : [])).joined(separator: ", "))
    }
}
