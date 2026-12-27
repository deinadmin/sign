//
//  FRIconCellView.swift
//  NimbleKit
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import NukeUI

// MARK: - View
/// A row with an icon from the internet.
struct FRIconCellView: View {
	var title: String
	var subtitle: String
	var iconUrl: URL?
	/// A second, small icon in the corner.
	var badgeUrl: URL?
	
	// MARK: Body
	var body: some View {
		HStack(spacing: 14) {
			LazyImage(url: iconUrl) { state in
				if let image = state.image {
					image.appIconStyle()
				} else {
					Image("App_Unknown").appIconStyle()
				}
			}
			.overlay(alignment: .bottomTrailing) {
				if let badgeUrl {
					LazyImage(url: badgeUrl) { state in
						if let image = state.image {
							image
								.appIconStyle(size: 18, isCircle: true, background: Color(uiColor: .secondarySystemBackground))
								.offset(x: 5, y: 5)
						}
					}
				}
			}
			
			VStack(alignment: .leading, spacing: 2) {
				Text(title)
					.fontWeight(.medium)
					.lineLimit(1)
				if !subtitle.isEmpty {
					Text(subtitle)
						.font(.subheadline)
						.foregroundStyle(.secondary)
						.lineLimit(1)
				}
			}
			.frame(maxWidth: .infinity, alignment: .leading)
		}
	}
}
