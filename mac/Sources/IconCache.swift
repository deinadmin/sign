import Accelerate
import AppKit
import ImageIO

/// Decoded icons. An icon has to be the same object every time a view asks for it: for SwiftUI another
/// object is another picture, and in an animation it draws the way from one to the other for every frame.
enum IconCache {
    /// Enough for the largest icon in the app on a Retina screen.
    private static let pixels = 256
    /// How far the glow reaches out of its frame.
    static let glowMargin: CGFloat = 180

    private static let icons = cache(NSData.self)
    private static let files = cache(NSString.self)
    private static let glows = cache(NSImage.self)

    private static func cache<Key: AnyObject>(_: Key.Type) -> NSCache<Key, NSImage> {
        let cache = NSCache<Key, NSImage>()
        cache.countLimit = 300
        return cache
    }

    static func image(_ data: Data) -> NSImage? {
        find(data as NSData, in: icons) { CGImageSourceCreateWithData(data as CFData, nil).flatMap(decode) ?? NSImage(data: data) }
    }

    /// A file that was changed is read again.
    static func image(at url: URL) -> NSImage? {
        let changed = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
        return find("\(changed?.timeIntervalSince1970 ?? 0) \(url.path)" as NSString, in: files) {
            CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(decode) ?? NSImage(contentsOf: url)
        }
    }

    /// The icon as a wide, blurred spot. It is blurred once and small; a live blur of this size costs time in every frame.
    static func glow(of icon: NSImage) -> NSImage? {
        find(icon, in: glows) {
            guard let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            // In tenths of the size on the screen, for a window of a usual width.
            let spot = CGSize(width: 86, height: 26), margin = glowMargin / 10
            let width = Int(spot.width + 2 * margin), height = Int(spot.height + 2 * margin)
            guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let pixels = context.data else { return nil }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: CGPoint(x: margin, y: margin), size: spot))
            // Two tents are as good as a Gaussian blur. Core Image would need longer to start than for the blur.
            var clear: [UInt8] = [0, 0, 0, 0]
            for _ in 0..<2 {
                var source = vImage_Buffer(data: pixels, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
                var copy = [UInt8](repeating: 0, count: width * height * 4)
                copy.withUnsafeMutableBytes { bytes in
                    var target = vImage_Buffer(data: bytes.baseAddress, height: source.height, width: source.width, rowBytes: width * 4)
                    vImageTentConvolve_ARGB8888(&source, &target, nil, 0, 0, 31, 31, &clear, vImage_Flags(kvImageBackgroundColorFill))
                    pixels.copyMemory(from: bytes.baseAddress!, byteCount: bytes.count)
                }
            }
            return context.makeImage().map { NSImage(cgImage: $0, size: .zero) }
        }
    }

    private static func find<Key: AnyObject>(_ key: Key, in cache: NSCache<Key, NSImage>, make: () -> NSImage?) -> NSImage? {
        if let known = cache.object(forKey: key) { return known }
        let image = make()
        if let image { cache.setObject(image, forKey: key) }
        return image
    }

    private static func decode(_ source: CGImageSource) -> NSImage? {
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceShouldCacheImmediately: true,
                                        kCGImageSourceThumbnailMaxPixelSize: pixels, kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary).map { NSImage(cgImage: $0, size: .zero) }
    }
}
