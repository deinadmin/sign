//
//  BulkInstallProgressView.swift
//  Ksign
//
//  Created by Nagata Asami on 27/1/26.
//

import SwiftUI
import NimbleViews
import IDeviceSwift

struct BulkInstallProgressView: View {
    @ObservedObject var job: InstallJob
    
    var body: some View {
        HStack(spacing: 18) {
            InstallProgressView(app: job.app, viewModel: job.viewModel, size: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.app.name ?? .localized("Unknown"))
                    .fontWeight(.medium)
                    .lineLimit(1)
                Text(job.viewModel.statusLabel)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let note = job.viewModel.note, !job.viewModel.isCompleted {
                    Text(verbatim: note).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer(minLength: 0)
            if job.viewModel.isCompleted, let id = job.app.identifier {
                Button(.localized("Open")) { UIApplication.openApp(with: id) }.prominent()
            }
        }
        .padding(.vertical, 6)
        .padding(.leading, 4)
    }
}
