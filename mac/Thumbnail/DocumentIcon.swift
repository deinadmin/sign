import CoreGraphics
import Foundation

/// Draws the standard document icon of macOS and iOS with another app's icon on the page.
///
/// There is no public way to do this, so it asks the system's own renderer (IconServices).
/// Every call is checked first: if a system update changes something, there is no image.
enum DocumentIcon {
    static func image(appIcon: CGImage, label: String, side: CGFloat, scale: CGFloat) -> CGImage? {
        dlopen("/System/Library/PrivateFrameworks/IconServices.framework/IconServices", RTLD_LAZY)
        // On tiny pages the system leaves out the margin around the app icon.
        let shape = side < 22 ? "ISiOSAppRecipe" : "ISiOSMacAppRecipe"
        guard let icon = allocate("IFImage")?.initWith?(image: appIcon, scale: 1)?.takeRetainedValue(),
              let badge = compose(shape, ["kISPrimaryResourceKey": icon]),
              let page = compose("ISDocumentRecipe", ["kISBadgeResourceKey": badge, "kISTextResourceKey": label as NSString]),
              let result = page.image?(size: CGSize(width: side, height: side), scale: scale) else { return nil }
        return result.cgImage?()
    }

    private static func compose(_ recipe: String, _ resources: [String: AnyObject]) -> AnyObject? {
        guard let recipe = (NSClassFromString(recipe) as? NSObject.Type)?.init(),
              let compositor = allocate("ISCompositor")?.initWith?(recipe: recipe)?.takeRetainedValue() else { return nil }
        for (name, resource) in resources {
            guard compositor.set?(resource, named: name) != nil else { return nil }
        }
        return compositor
    }

    /// The initialisers take over the object returned here, so it is not released on purpose.
    private static func allocate(_ name: String) -> AnyObject? {
        (NSClassFromString(name) as? NSObject.Type)?.perform(NSSelectorFromString("alloc"))?.takeUnretainedValue()
    }
}

extension CGImage {
    /// Cuts off everything around the opaque part, including its shadow.
    func withoutMargin() -> CGImage? {
        var alpha = [UInt8](repeating: 0, count: width * height)
        let drawn = alpha.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            context.draw(self, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        let opaque = alpha.indices.filter { alpha[$0] > 242 }
        let columns = opaque.map { $0 % width }
        guard let top = opaque.first, let bottom = opaque.last, let left = columns.min(), let right = columns.max() else { return nil }
        return cropping(to: CGRect(x: left, y: top / width, width: right - left + 1, height: bottom / width - top / width + 1))
    }
}

/// The parts of IconServices used above.
@objc private protocol IconServices {
    @objc(initWithCGImage:scale:) func initWith(image: CGImage, scale: CGFloat) -> Unmanaged<AnyObject>?
    @objc(initWithRecipe:) func initWith(recipe: AnyObject) -> Unmanaged<AnyObject>?
    @objc(setResource:named:) func set(_ resource: AnyObject, named name: String)
    @objc(imageForSize:scale:) func image(size: CGSize, scale: CGFloat) -> AnyObject?
    @objc(CGImage) func cgImage() -> CGImage?
}
