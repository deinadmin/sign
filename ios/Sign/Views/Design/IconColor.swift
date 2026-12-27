//
//  IconColor.swift
//  Sign
//
//  The same colors as in the Mac app, see mac/Sources/IconColor.swift.
//

import SwiftUI
import simd

extension Color {
	/// The main color of an icon, as in the glow behind the page. Nil for icons without colors.
	init?(icon: UIImage) {
		let side = 32
		var pixels = [UInt8](repeating: 0, count: side * side * 4)
		guard
			let image = icon.cgImage,
			let context = CGContext(
				data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
				space: CGColorSpace(name: CGColorSpace.sRGB)!,
				bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
			)
		else {
			return nil
		}
		context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))

		// Colorful pixels count more, so white symbols and black backgrounds do not wash out the color.
		var samples: [(hue: Double, weight: Double, color: SIMD3<Double>)] = []
		for at in stride(from: 0, to: pixels.count, by: 4) where pixels[at + 3] > 200 {
			let color = SIMD3(Double(pixels[at]), Double(pixels[at + 1]), Double(pixels[at + 2])) / 255
			let high = color.max(), range = high - color.min()
			guard range > 0.12 else { continue }
			let hue: Double
			if high == color.x {
				hue = (color.y - color.z) / range
			} else if high == color.y {
				hue = 2 + (color.z - color.x) / range
			} else {
				hue = 4 + (color.x - color.y) / range
			}
			samples.append(((hue * 60 + 360).truncatingRemainder(dividingBy: 360), range * range, color))
		}
		guard samples.count > side * side / 50 else { return nil }

		// The strongest quarter of the color wheel. That keeps gradients whole and leaves out small details in other colors.
		var main: [(hue: Double, weight: Double, color: SIMD3<Double>)] = []
		var total = 0.0
		for center in stride(from: 0.0, to: 360, by: 10) {
			let group = samples.filter {
				abs(($0.hue - center + 540).truncatingRemainder(dividingBy: 360) - 180) <= 45
			}
			let weight = group.reduce(0) { $0 + $1.weight }
			if weight > total { main = group; total = weight }
		}
		let mean = main.reduce(SIMD3<Double>.zero) { $0 + $1.color * $1.weight } / total

		// Dark enough for white text on a button, bright enough for symbols on a dark page.
		var linear = SIMD3(pow(mean.x, 2.2), pow(mean.y, 2.2), pow(mean.z, 2.2))
		let luminance = (linear * SIMD3(0.2126, 0.7152, 0.0722)).sum()
		if luminance > 0.3 { linear *= 0.3 / luminance }
		if luminance < 0.16 { linear += (SIMD3(repeating: 1) - linear) * ((0.16 - luminance) / (1 - luminance)) }
		self.init(.sRGBLinear, red: linear.x, green: linear.y, blue: linear.z)
	}
}

// MARK: - Cache

/// Icons of apps in the library. Reading them from disk again for every row makes lists stutter.
enum AppIcons {
	private static let _images = NSCache<NSString, UIImage>()

	static func image(for app: AppInfoPresentable) -> UIImage? {
		guard let uuid = app.uuid else { return nil }
		let key = "\(app.isSigned)-\(uuid)" as NSString
		if let image = _images.object(forKey: key) { return image }
		guard
			let icon = app.icon,
			let url = Storage.shared.getAppDirectory(for: app)?.appendingPathComponent(icon),
			let image = UIImage(contentsOfFile: url.path)
		else {
			return nil
		}
		_images.setObject(image, forKey: key)
		return image
	}
}
