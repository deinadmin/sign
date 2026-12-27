import QuickLookThumbnailing
import SwiftUI

/// The icon the Files app shows for a document. For an IPA the Thumbnail extension puts the icon of its app on the page.
struct DocumentIconRow: View {
    let file: FileItem

    @Environment(\.displayScale) private var scale
    @State private var icon: UIImage?

    var body: some View {
        ZStack {
            if let icon {
                Image(uiImage: icon).resizable().scaledToFit()
            }
        }
        .frame(width: 40, height: 40)
        .task(id: file.url) {
            let request = QLThumbnailGenerator.Request(
                fileAt: file.url, size: CGSize(width: 40, height: 40), scale: scale, representationTypes: .all)
            request.iconMode = true
            icon = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).uiImage
        }
    }
}
