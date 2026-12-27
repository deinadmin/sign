import QuickLookThumbnailing
import SwiftUI

/// The icon the Files app shows for a document. For an IPA the Thumbnail extension puts the icon of its app on the page.
struct DocumentIconRow: View {
    let file: FileItem

    @Environment(\.displayScale) private var scale
    @State private var icon: UIImage?
    @State private var isPage = false

    var body: some View {
        ZStack {
            if let icon {
                Image(uiImage: icon).resizable().scaledToFit().overlay {
                    // The extension leaves the outline of the page to the app, as in the Files app.
                    if isPage { RoundedRectangle(cornerRadius: 2).strokeBorder(.quaternary, lineWidth: 1 / scale) }
                }
            }
        }
        .frame(width: 40, height: 40)
        .task(id: file.url) {
            let request = QLThumbnailGenerator.Request(
                fileAt: file.url, size: CGSize(width: 40, height: 40), scale: scale, representationTypes: .all)
            guard let result = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else { return }
            icon = result.uiImage
            isPage = result.type != .icon
        }
    }
}
