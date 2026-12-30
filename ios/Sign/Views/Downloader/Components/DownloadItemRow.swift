//
//  DownloadItemRow.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI
import AltSourceKit

// Download Item Row
struct DownloadItemRow: View {
    let item: DownloadItem
    @Binding var shareItems: [Any]
    var importIpaToLibrary: (DownloadItem) -> Void
    var exportToFiles: (DownloadItem) -> Void
    var deleteItem: (DownloadItem) -> Void

    init(
        item: DownloadItem,
        shareItems: Binding<[Any]>,
        importIpaToLibrary: @escaping (DownloadItem) -> Void,
        exportToFiles: @escaping (DownloadItem) -> Void,
        deleteItem: @escaping (DownloadItem) -> Void
    ) {
        self.item = item
        self._shareItems = shareItems
        self.importIpaToLibrary = importIpaToLibrary
        self.exportToFiles = exportToFiles
        self.deleteItem = deleteItem
    }
    
    var body: some View {
        SymbolRow(
            symbol: item.isFinished ? "doc.zipper" : "arrow.down",
            title: item.title,
            detail: item.isFinished ? item.formattedFileSize : item.progressText
        ) {
            if item.isFinished {
                Button(.localized("Import")) { importIpaToLibrary(item) }
                    .fontWeight(.medium)
                    .prominent()
            } else {
                ProgressCircle(progress: item.progress) { deleteItem(item) }
            }
        }
        .contentShape(Rectangle())
        .liftsWholeRow()
        .actionMenu {
            if item.isFinished { _actions() }
        }
        .swipeActions(edge: .trailing) {
            swipeActions()
        }
    }
    
    @ViewBuilder
    private func _actions() -> some View {
        Button {
            shareItems = [item.localPath]
            UIActivityViewController.show(activityItems: shareItems)
        } label: {
            Label(.localized("Share"), systemImage: "square.and.arrow.up")
        }
        
        Button {
            importIpaToLibrary(item)
        } label: {
            Label(.localized("Import to Library"), systemImage: "square.grid.2x2.fill")
        }
        
        Button {
            exportToFiles(item)
        } label: {
            Label(.localized("Export to Files App"), systemImage: "square.and.arrow.up.fill")
        }
        
        DeleteButton {
            deleteItem(item)
        }
    }

    @ViewBuilder
    private func swipeActions() -> some View {
        DeleteButton {
            withAnimation {
                deleteItem(item)
            }
        }

        Button(role: .cancel) {
            importIpaToLibrary(item)
        } label: {
            Label(.localized("Import"), systemImage: "square.grid.2x2.fill")
        }
    }
}


struct AppStoreDownloadItemRow: View {
    @ObservedObject var download: Download
    
    var body: some View {
        SymbolRow(
            symbol: download.unpackageProgress > 0 ? "doc.zipper" : "arrow.down",
            title: download.name ?? download.fileName,
            detail: download.progressText
        ) {
            ProgressCircle(progress: download.overallProgress) {
                DownloadManager.shared.askToCancel(download)
            }
        }
    }
}
