//
//  AccentColorManager.swift
//  Ksign
//
//  Created by Nagata Asami on 6/30/25.
//

import SwiftUI
import UIKit

// MARK: - Accent Color Manager
class AccentColorManager: ObservableObject {
	static let shared = AccentColorManager()
	
	struct Item {
		let name: String
		let color: Color
		let uiColor: UIColor
	}
	
	/// The setting is a position in this list, so new colors belong at the end.
	static let colors: [Item] = [
		// The middle of the gradient in the app icon, the same as in the Mac app.
		Item(name: .localized("Default"), color: Color(.displayP3, red: 0.245, green: 0.440, blue: 0.975), uiColor: UIColor(displayP3Red: 0.245, green: 0.440, blue: 0.975, alpha: 1)),
		Item(name: .localized("Cherry"), color: Color(red: 1, green: 0x8B/255, blue: 0x92/255), uiColor: UIColor(red: 1, green: 0x8B/255, blue: 0x92/255, alpha: 1)),
		Item(name: .localized("Red"), color: .red, uiColor: .systemRed),
		Item(name: .localized("Orange"), color: .orange, uiColor: .systemOrange),
		Item(name: .localized("Yellow"), color: .yellow, uiColor: .systemYellow),
		Item(name: .localized("Green"), color: .green, uiColor: .systemGreen),
		Item(name: .localized("Blue"), color: .blue, uiColor: .systemBlue),
		Item(name: .localized("Purple"), color: .purple, uiColor: .systemPurple),
		Item(name: .localized("Pink"), color: .pink, uiColor: .systemPink),
		Item(name: .localized("Indigo"), color: .indigo, uiColor: .systemIndigo),
		Item(name: .localized("Mint"), color: .mint, uiColor: .systemMint),
		Item(name: .localized("Cyan"), color: .cyan, uiColor: .systemCyan),
		Item(name: .localized("Teal"), color: .teal, uiColor: .systemTeal)
	]
	
	@Published private var _selected = UserDefaults.standard.integer(forKey: "sign.accentColor")
	
	private init() {}
	
	private var _current: Item {
		Self.colors.indices.contains(_selected) ? Self.colors[_selected] : Self.colors[0]
	}
	
	var currentAccentColor: Color { _current.color }
	var currentUIColor: UIColor { _current.uiColor }
	
	func select(_ index: Int) {
		UserDefaults.standard.set(index, forKey: "sign.accentColor")
		_selected = index
	}
	
	/// Updates the global app tint color
	func updateGlobalTintColor() {
		DispatchQueue.main.async {
			UIApplication.shared.connectedScenes
				.compactMap { $0 as? UIWindowScene }
				.flatMap { $0.windows }
				.forEach { window in
					window.tintColor = self.currentUIColor
				}
		}
	}
}
