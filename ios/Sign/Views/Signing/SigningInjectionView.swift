//
//  SigningInjectionView.swift
//  Feather
//
//  Created by samara on 20.04.2025.
//

import SwiftUI
import NimbleViews

// MARK: - View
/// How tweaks are put into the app.
struct SigningInjectionView: View {
	@Binding var options: Options

	// MARK: Body
	var body: some View {
		NBList(.localized("Injection")) {
			Section {
				Picker(.localized("Injection Path"), selection: $options.injectPath) {
					ForEach(Options.InjectPath.allCases, id: \.self) { Text($0.localizedDescription).tag($0) }
				}
				Picker(.localized("Injection Folder"), selection: $options.injectFolder) {
					ForEach(Options.InjectFolder.allCases, id: \.self) { Text($0.localizedDescription).tag($0) }
				}
				Toggle(.localized("Inject into Extensions"), isOn: $options.injectIntoExtensions)
			}
		}
	}
}
