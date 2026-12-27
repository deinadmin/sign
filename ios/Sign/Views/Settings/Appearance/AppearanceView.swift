//
//  AppearanceView.swift
//  Feather
//
//  Created by samara on 7.05.2025.
//

import SwiftUI
import NimbleViews

struct AppearanceView: View {
	@AppStorage("sign.userInterfaceStyle") private var _style: Int = UIUserInterfaceStyle.unspecified.rawValue
	@AppStorage("sign.storeCellAppearance") private var _storeCell: Int = 0
	@AppStorage("sign.accentColor") private var _accent: Int = 0

	var body: some View {
		NBList(.localized("Appearance")) {
			Section {
				Picker(.localized("Appearance"), selection: $_style) {
					ForEach(UIUserInterfaceStyle.allCases.sorted { $0.rawValue < $1.rawValue }, id: \.rawValue) {
						Text($0.label).tag($0.rawValue)
					}
				}
				.pickerStyle(.segmented)
				.listRowInsets(EdgeInsets())
				.listRowBackground(Color.clear)
			}

			NBSection(.localized("Accent Color")) {
				LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 10)], spacing: 14) {
					ForEach(Array(AccentColorManager.colors.enumerated()), id: \.offset) { index, item in
						_swatch(item, index: index)
					}
				}
				.padding(.vertical, 8)
			} footer: {
				Text(.localized("The pages of an app use the color of its icon."))
			}

			NBSection(.localized("Store")) {
				Toggle(.localized("Show app descriptions"), isOn: Binding(
					get: { _storeCell != 0 },
					set: { _storeCell = $0 ? 1 : 0 }
				))
			}
		}
		.onChange(of: _style) { value in
			if let style = UIUserInterfaceStyle(rawValue: value) {
				UIApplication.topViewController()?.view.window?.overrideUserInterfaceStyle = style
			}
		}
	}

	private func _swatch(_ item: AccentColorManager.Item, index: Int) -> some View {
		Button {
			UISelectionFeedbackGenerator().selectionChanged()
			AccentColorManager.shared.select(index)
		} label: {
			Circle()
				.fill(item.color.gradient)
				.frame(width: 34, height: 34)
				.padding(5)
				.overlay {
					if _accent == index {
						Circle().strokeBorder(item.color, lineWidth: 2.5)
					}
				}
		}
		.buttonStyle(.plain)
		.accessibilityLabel(Text(item.name))
		.accessibilityAddTraits(_accent == index ? .isSelected : [])
	}
}
