import ImageIO
import QuickLookThumbnailing

/// Shows IPA files as a normal document with the icon of the app inside, in the Finder, the Files app and open dialogs.
/// Used by the Mac app and the iPhone app.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let side = min(request.maximumSize.width, request.maximumSize.height)
        // Without a reply the system keeps the standard file icon, which has Sign's icon on the page.
        // The undocumented setting stops the Finder from putting the document on a white card.
        guard QLThumbnailReply.instancesRespond(to: Selector(("setIconFlavor:"))),
              let data = try? IPAIcon.read(request.fileURL),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let appIcon = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let document = document(appIcon, label: request.fileURL.pathExtension.uppercased(), side: side, scale: request.scale)
        else { return handler(nil, CocoaError(.fileReadCorruptFile)) }
        let size = CGSize(width: CGFloat(document.width) / request.scale, height: CGFloat(document.height) / request.scale)
        let reply = QLThumbnailReply(contextSize: size) { context in
            // The context counts in pixels, not in the points of the request.
            context.draw(document, in: context.boundingBoxOfClipPath)
            return true
        }
        reply.setValue(0, forKey: "iconFlavor")
        handler(reply, nil)
    }

    private func document(_ appIcon: CGImage, label: String, side: CGFloat, scale: CGFloat) -> CGImage? {
        #if os(iOS)
        // The Files app always draws a frame around the edge of a thumbnail. Without the margin around
        // the page, that frame is the outline of the page. The page is at most 86 % as high as the icon.
        DocumentIcon.image(appIcon: appIcon, label: label, side: (side / 0.86).rounded(.down), scale: scale)?.withoutMargin()
        #else
        DocumentIcon.image(appIcon: appIcon, label: label, side: side, scale: scale)
        #endif
    }
}
