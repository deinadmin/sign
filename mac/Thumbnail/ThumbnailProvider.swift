import ImageIO
import QuickLookThumbnailing

/// Shows IPA files as a normal document with the icon of the app inside, in the Finder, the Files app and open dialogs.
/// Used by the Mac app and the iPhone app.
final class ThumbnailProvider: QLThumbnailProvider {
    override func provideThumbnail(for request: QLFileThumbnailRequest, _ handler: @escaping (QLThumbnailReply?, Error?) -> Void) {
        let side = min(request.maximumSize.width, request.maximumSize.height)
        // Without a reply the system keeps the standard file icon, which has Sign's icon on the page.
        // The undocumented setting stops the Finder and the Files app from putting the document on a white card.
        guard QLThumbnailReply.instancesRespond(to: Selector(("setIconFlavor:"))),
              let data = try? IPAIcon.read(request.fileURL),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let appIcon = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let document = DocumentIcon.image(appIcon: appIcon, label: request.fileURL.pathExtension.uppercased(),
                                                side: side, scale: request.scale)
        else { return handler(nil, CocoaError(.fileReadCorruptFile)) }
        let reply = QLThumbnailReply(contextSize: CGSize(width: side, height: side)) { context in
            // The context counts in pixels, not in the points of the request.
            context.draw(document, in: context.boundingBoxOfClipPath)
            return true
        }
        reply.setValue(0, forKey: "iconFlavor")
        handler(reply, nil)
    }
}
