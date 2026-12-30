//
//  DownloaderView.swift
//  Ksign
//
//  Created by Nagata Asami on 5/24/25.
//

import SwiftUI
import UniformTypeIdentifiers
import NimbleViews
import UIKit

struct DownloaderView: View {
    @ObservedObject private var downloadManager = IPADownloadManager.shared
    @StateObject private var libraryManager = DownloadManager.shared
    
    @State private var webViewURL: URL?
    @State private var shareItems: [Any] = []
    @State private var showDocumentPicker = false
    @State private var fileToExport: URL?
    @State private var _searchText = ""
    
    private var filteredDownloadItems: [DownloadItem] {
        let items = downloadManager.finishedItems
        if _searchText.isEmpty {
            return items
        } else {
            return items.filter { $0.title.localizedCaseInsensitiveContains(_searchText) }
        }
    }

    var body: some View {
        Group {
            List {
                if !libraryManager.downloads.isEmpty || !downloadManager.activeItems.isEmpty {
                    NBSection(.localized("Downloading")) {
                        ForEach(libraryManager.downloads) { download in
                            AppStoreDownloadItemRow(download: download)
                        }
                        ForEach(downloadManager.activeItems) { item in
                            DownloadItemRow(
                                item: item,
                                shareItems: $shareItems,
                                importIpaToLibrary: { item in importIpaToLibrary(item) },
                                exportToFiles: { item in exportToFiles(item) },
                                deleteItem: { item in deleteItem(item) }
                            )
                        }
                    }
                }
                
                if !filteredDownloadItems.isEmpty {
                    NBSection(.localized("Downloaded")) {
                        ForEach(filteredDownloadItems) { item in
                            DownloadItemRow(
                                item: item,
                                shareItems: $shareItems,
                                importIpaToLibrary: { item in importIpaToLibrary(item) },
                                exportToFiles: { item in exportToFiles(item) },
                                deleteItem: { item in deleteItem(item) }
                            )
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(Color(uiColor: .systemGroupedBackground))
            .column()
            .navigationTitle(.localized("Downloads"))
            .overlay {
                if downloadManager.finishedItems.isEmpty && downloadManager.activeItems.isEmpty && libraryManager.downloads.isEmpty {
                    EmptyState(
                        title: .localized("No Downloads"),
                        symbol: "arrow.down.circle",
                        text: .localized("Enter a link to an IPA file, or to a website that offers one.")
                    ) {
                        Button(.localized("Add Download…")) { _addDownload() }
                            .prominent()
                            .controlSize(.large)
                    }
                } else if !_searchText.isEmpty, filteredDownloadItems.isEmpty {
                    EmptyState(title: .localized("No Results"), symbol: "magnifyingglass", text: _searchText)
                }
            }
            .searchable(text: $_searchText)
            .toolbar {
                BarItem(placement: .topBarTrailing) {
                    Button(.localized("Add Download"), systemImage: "plus") { _addDownload() }
                }
            }
            .onAppear { downloadManager.loadDownloadedIPAs() }
            .onChange(of: libraryManager.downloads.count) { _ in
                downloadManager.loadDownloadedIPAs()
            }
            .onChange(of: downloadManager.activeItems.count) { _ in
                downloadManager.loadDownloadedIPAs()
            }
            .fullScreenCover(item: $webViewURL) { url in
                webViewSheet(url: url)
            }
            .sheet(isPresented: $showDocumentPicker) {
                documentPickerSheet
            }
        }
    }
}


// MARK: - Alert & Sheet Content
private extension DownloaderView {
    
    func webViewSheet(url: URL) -> some View {
        WebViewSheet(
            downloadManager: downloadManager,
            url: url,
        )
    }
    
    @ViewBuilder
    var documentPickerSheet: some View {
        if let fileURL = fileToExport {
            FileExporterRepresentableView(
                urlsToExport: [fileURL],
                asCopy: true,
                useLastLocation: false,
                onCompletion: { _ in
                    showDocumentPicker = false
                }
            )
        }
    }

}

// MARK: - Action Handlers
private extension DownloaderView {
    func _addDownload() {
        UIAlertController.showAlertWithTextBox(
            title: .localized("Add Download"),
            message: .localized("Enter a link to an IPA file, or to a website that offers one."),
            textFieldPlaceholder: .localized("https://example.com"),
            submit: .localized("Open"),
            cancel: .localized("Cancel"),
            onSubmit: { url in
                handleURLInput(url: url)
            }
        )
    }

    func handleURLInput(url: String) {
        guard !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        
        var finalUrl = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if !finalUrl.lowercased().hasPrefix("http://") && !finalUrl.lowercased().hasPrefix("https://") {
            finalUrl = "https://" + finalUrl
        }
        
        guard let validUrl = URL(string: finalUrl) else {
            UIAlertController.showAlertWithOk(title: .localized("Error"), message: .localized("Invalid URL format"))
            return
        }
        
        print(validUrl)
        
        if downloadManager.isIPAFile(validUrl) {
            downloadManager.checkFileTypeAndDownload(url: validUrl) { result in
                switch result {
                case .success:
                    UIAlertController.showAlertWithOk(title: .localized("Success"), message: .localized("The IPA file is being downloaded!\nYou can close this window or download more!"))
                case .failure(let error):
                    UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
                }
            }
        } else {
            print("validUrl: \(validUrl)")
            webViewURL = validUrl
        }
    }
    
    func shareItem(_ item: DownloadItem) {
        shareItems = [item.localPath]
        UIActivityViewController.show(activityItems: shareItems)
    }
    
    private func importIpaToLibrary(_ file: DownloadItem) {
        let id = "SignManualDownload_\(UUID().uuidString)"
        let download = self.libraryManager.startArchive(from: file.url, id: id)
        libraryManager.handlePachageFile(url: file.url, dl: download) { err in
            DispatchQueue.main.async {
                if (err != nil) {
                    UIAlertController.showAlertWithOk(
                        title: .localized("Error"),
                        message: .localized("Whoops!, something went wrong when extracting the file. \nMaybe try switching the extraction library in the settings?"),
                    )
                }
                if let index = libraryManager.getDownloadIndex(by: download.id) {
                    libraryManager.downloads.remove(at: index)
                }
            }
        }
    }
    
    func exportToFiles(_ item: DownloadItem) {
        fileToExport = item.localPath
        showDocumentPicker = true
    }
    
    func deleteItem(_ item: DownloadItem) {
        if !item.isFinished {
            downloadManager.askToCancel(item)
            return
        }
        
        do {
            try FileManager.default.removeItem(at: item.localPath)
            
            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                if let index = downloadManager.downloadItems.firstIndex(where: { $0.id == item.id }) {
                    downloadManager.downloadItems.remove(at: index)
                }
            }
        } catch {
            UIAlertController.showAlertWithOk(title: .localized("Error"), message: error.localizedDescription)
        }
    }
} 
