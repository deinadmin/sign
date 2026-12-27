import AppKit
import SwiftUI

extension EnvironmentValues {
    /// The color of main buttons, switches and the sidebar: blue, or on the pages of an app the color of its icon.
    @Entry var accent: Color = .brand
}

extension Color {
    /// The main color of an icon, as in the glow behind the page. Nil for icons without colors.
    init?(icon: NSImage) {
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let image = icon.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let context = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

        // Colorful pixels count more, so white symbols and black backgrounds do not wash out the color.
        var samples: [(hue: Double, weight: Double, color: SIMD3<Double>)] = []
        for at in stride(from: 0, to: pixels.count, by: 4) where pixels[at + 3] > 200 {
            let color = SIMD3(Double(pixels[at]), Double(pixels[at + 1]), Double(pixels[at + 2])) / 255
            let high = color.max(), range = high - color.min()
            guard range > 0.12 else { continue }
            let hue = high == color.x ? (color.y - color.z) / range : high == color.y ? 2 + (color.z - color.x) / range : 4 + (color.x - color.y) / range
            samples.append(((hue * 60 + 360).truncatingRemainder(dividingBy: 360), range * range, color))
        }
        guard samples.count > side * side / 50 else { return nil }

        // The strongest quarter of the color wheel. That keeps gradients whole and leaves out small details in other colors.
        let groups = stride(from: 0.0, to: 360, by: 10).map { center in
            samples.filter { abs(($0.hue - center + 540).truncatingRemainder(dividingBy: 360) - 180) <= 45 }
        }
        let main = groups.max { $0.reduce(0) { $0 + $1.weight } < $1.reduce(0) { $0 + $1.weight } }!
        let total = main.reduce(0) { $0 + $1.weight }
        let mean = main.reduce(SIMD3<Double>.zero) { $0 + $1.color * $1.weight } / total

        // Dark enough for white text on a button, bright enough for symbols on a dark sidebar.
        var linear = SIMD3(pow(mean.x, 2.2), pow(mean.y, 2.2), pow(mean.z, 2.2))
        let luminance = (linear * SIMD3(0.2126, 0.7152, 0.0722)).sum()
        if luminance > 0.3 { linear *= 0.3 / luminance }
        if luminance < 0.16 { linear += (SIMD3(repeating: 1) - linear) * ((0.16 - luminance) / (1 - luminance)) }
        self.init(.sRGBLinear, red: linear.x, green: linear.y, blue: linear.z)
    }
}
