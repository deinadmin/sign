import SwiftUI

/// Blurs what is behind it, the most at the top and not at all at the bottom.
/// `scrollEdgeEffectStyle(.soft)` should do this, but macOS shows a hard bar or nothing instead, depending on the window.
struct ProgressiveBlur: View {
    var radius: CGFloat = 14

    var body: some View {
        Group {
            if BlurView.isAvailable {
                BlurView(radius: radius)
            } else {
                Rectangle().fill(.ultraThinMaterial).mask { LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom) }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// The filter that the system uses for this. It is not documented, so the view above has a fallback.
private struct BlurView: NSViewRepresentable {
    let radius: CGFloat

    private static let layerType = NSClassFromString("CABackdropLayer") as? CALayer.Type
    private static let filter: NSObject? = {
        let make = Selector(("filterWithType:"))
        guard let type = NSClassFromString("CAFilter") as? NSObject.Type, type.responds(to: make) else { return nil }
        return type.perform(make, with: "variableBlur")?.takeUnretainedValue() as? NSObject
    }()
    static let isAvailable = layerType != nil && filter != nil && mask != nil

    /// How strong the blur is from the top to the bottom, in the alpha channel. It ends smoothly.
    private static let mask: CGImage? = {
        let height = 128
        guard let context = CGContext(data: nil, width: 1, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        for y in 0..<height {  // from the bottom
            let part = CGFloat(y) / CGFloat(height - 1)
            context.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: part * part * (3 - 2 * part)))
            context.fill(CGRect(x: 0, y: y, width: 1, height: 1))
        }
        return context.makeImage()
    }()

    func makeNSView(context: Context) -> Backdrop {
        let view = Backdrop()
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: Backdrop, context: Context) {
        guard let filter = Self.filter?.copy() as? NSObject else { return }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(Self.mask, forKey: "inputMaskImage")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        view.layer?.filters = [filter]
    }

    final class Backdrop: NSView {
        override func makeBackingLayer() -> CALayer { BlurView.layerType?.init() ?? CALayer() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        /// The part without blur is only sharp in the resolution of the screen.
        override func viewDidChangeBackingProperties() {
            super.viewDidChangeBackingProperties()
            if let scale = window?.backingScaleFactor { layer?.setValue(scale, forKey: "scale") }
        }
    }
}
