//
//  BulkInstallPreviewView.swift
//  Ksign
//
//  Created by Nagata Asami on 27/1/26.
//

import SwiftUI
import NimbleViews

struct BulkInstallPreviewView: View {
    var apps: [AppInfoPresentable]
    
    var body: some View {
        NBNavigationView(.localized("Install"), displayMode: .inline) {
            List {
                ForEach(apps, id: \.uuid) { app in
                    BulkInstallProgressView(app: app)
                }
            }
            .toolbar { NBToolbarButton(role: .close) }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
