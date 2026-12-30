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
    @State private var _jobs: [InstallJob] = []
    
    var body: some View {
        NBNavigationView(.localized("Install"), displayMode: .inline) {
            List {
                ForEach(_jobs) { BulkInstallProgressView(job: $0) }
            }
            .toolbar { NBToolbarButton(role: .close) }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        // All of them start here, because the list only creates the rows that are visible.
        .onAppear {
            if _jobs.isEmpty { _jobs = apps.map { InstallJob.of($0) } }
            _jobs.forEach { $0.appear() }
        }
        .onDisappear { _jobs.forEach { $0.disappear() } }
    }
}
