//
//  SourceAppsCellView.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import Combine
import NukeUI

// thats a whole pharaghraph of codes
struct SourceAppsCellView: View {
    @AppStorage("sign.storeCellAppearance") private var _storeCellAppearance: Int = 0
    
    var source: ASRepository
    var app: ASRepository.App
    /// Shows the icon of the source, if there is more than one.
    var showsSource = true
    
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                FRIconCellView(
                    title: app.currentName,
                    subtitle: Self.appDescription(app: app),
                    iconUrl: app.iconURL,
                    badgeUrl: showsSource ? source.currentIconURL : nil
                )
                DownloadButtonView(app: app)
            }
            
            if
                _storeCellAppearance != 0,
                let desc = app.localizedDescription
            {
                Text(desc)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .padding(.top, 8)
            }
        }
        .padding(.vertical, 4)
    }
    
    static func appDescription(app: ASRepository.App) -> String {
        let optionalComponents: [String?] = [
            app.currentVersion,
            app.currentDescription ?? app.developer
        ]
        
        let components: [String] = optionalComponents.compactMap { value in
            guard
                let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                !trimmed.isEmpty
            else {
                return nil
            }
            
            return trimmed
        }
        
        return components.joined(separator: " · ")
    }
}
