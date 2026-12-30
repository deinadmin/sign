//
//  AboutView.swift
//  Feather
//
//  Created by samara on 30.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
struct AboutView: View {
	private let _credits: [CreditsModel] = [
		.init(name: "Ksign", desc: "Nyasami", github: "Nyasami/Ksign"),
		.init(name: "Feather", desc: "claration", github: "claration/Feather"),
		.init(name: "LocalDevVPN (StosVPN)", desc: "SideStore Team", github: "jkcoxson/LocalDevVPN"),
		.init(name: "idevice", desc: "Jackson Coxson", github: "jkcoxson/idevice"),
		.init(name: "AltStore Repositories", desc: "Lakhan Lothiyi", github: "llsc12"),
	]
	
	// MARK: Body
	var body: some View {
		NBList(.localized("About")) {
			Section {
				VStack(spacing: 4) {
					if let name = Bundle.main.iconFileName, let icon = UIImage(named: name) {
						Image(uiImage: icon).appIconStyle(size: 96).padding(.bottom, 10)
					}
					
					Text(Bundle.main.name)
						.font(.title.weight(.semibold))
					
					Text(verbatim: .localized("Version %@", arguments: Bundle.main.version))
						.foregroundStyle(.secondary)
				}
			}
			.frame(maxWidth: .infinity)
			.listRowBackground(Color.clear)
			
			NBSection(.localized("Credits")) {
				ForEach(_credits, id: \.self) { credit in
					_credit(credit)
				}
			} footer: {
				Text(.localized("Sign is a modified version of Ksign, which is based on Feather."))
			}
			
			Section {
				Button(.localized("GNU General Public License v3"), systemImage: "doc.text") {
					UIApplication.open("https://www.gnu.org/licenses/gpl-3.0.html")
				}
			} footer: {
				Text(.localized("Free software under the GPLv3, without any warranty."))
			}
		}
	}
}

// MARK: - Extension: view
extension AboutView {
	@ViewBuilder
	private func _credit(_ credit: CreditsModel) -> some View {
		let owner = credit.github.split(separator: "/").first.map(String.init) ?? credit.github
		Button {
			UIApplication.open("https://github.com/\(credit.github)")
		} label: {
			HStack {
				FRIconCellView(
					title: credit.name ?? credit.github,
					subtitle: credit.desc ?? "",
					iconUrl: URL(string: "https://github.com/\(owner).png")
				)
				Image(systemName: "arrow.up.forward")
					.font(.footnote.weight(.semibold))
					.foregroundStyle(.tertiary)
			}
			.contentShape(Rectangle())
		}
		.buttonStyle(.plain)
	}
}
