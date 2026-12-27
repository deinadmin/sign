//
//  VersionHistoryView.swift
//  Feather
//
//  Created by Nagata Asami on 27/7/25.
//

import SwiftUI
import AltSourceKit

// MARK: - VersionHistoryView
struct VersionHistoryView: View {
	@Environment(\.dismiss) var dismiss
	
    let app: ASRepository.App
    let versions: [ASRepository.App.Version]
    
    var body: some View {
        List {
            ForEach(versions) { version in
                Section {
                    AppVersionInfo(
                        version: version.version,
                        date: version.date?.date,
                        description: version.localizedDescription ?? .localized("No release notes available")
                    )
                    .actionMenu {
                        if let downloadURL = version.downloadURL {
                            Button {
                                DownloadManager.shared.startDownload(app, version: version)
								dismiss()
                            } label: {
                                Label(version.version, systemImage: "arrow.down")
                            }
                            
                            Button {
                                UIPasteboard.general.string = downloadURL.absoluteString
                            } label: {
                                Label(.localized("Copy Download URL"), systemImage: "doc.on.clipboard")
                            }
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }
}

