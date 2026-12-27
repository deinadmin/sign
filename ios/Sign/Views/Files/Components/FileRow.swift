//
//  FileRow.swift
//  Ksign
//
//  Created by Nagata Asami on 5/22/25.
//

import SwiftUI

struct FileRow: View {
    let file: FileItem
    let isSelected: Bool
    @ObservedObject var viewModel: FilesViewModel
    @Binding var plistFileURL: URL?
    @Binding var hexEditorFileURL: URL?
    @Binding var quickLookFileURL: URL?
    @Binding var textEditorFileURL: URL?
    @Binding var shareItems: [Any]
    @Binding var moveFileItem: FileItem?
    
    let onExtractArchive: (FileItem) -> Void
    let onPackageApp: (FileItem) -> Void
    let onImportIpa: (FileItem) -> Void
    let onNavigateToDirectory: ((URL) -> Void)?
    
    init(
        file: FileItem, 
        isSelected: Bool, 
        viewModel: FilesViewModel,
        plistFileURL: Binding<URL?>,
        hexEditorFileURL: Binding<URL?>,
        textEditorFileURL: Binding<URL?>,
        quickLookFileURL: Binding<URL?>,
        shareItems: Binding<[Any]>,
        moveFileItem: Binding<FileItem?>,
        onExtractArchive: @escaping (FileItem) -> Void,
        onPackageApp: @escaping (FileItem) -> Void,
        onImportIpa: @escaping (FileItem) -> Void,
        onNavigateToDirectory: ((URL) -> Void)? = nil
    ) {
        self.file = file
        self.isSelected = isSelected
        self.viewModel = viewModel
        self._plistFileURL = plistFileURL
        self._hexEditorFileURL = hexEditorFileURL
        self._textEditorFileURL = textEditorFileURL
        self._quickLookFileURL = quickLookFileURL
        self._shareItems = shareItems
        self._moveFileItem = moveFileItem
        self.onExtractArchive = onExtractArchive
        self.onPackageApp = onPackageApp
        self.onImportIpa = onImportIpa
        self.onNavigateToDirectory = onNavigateToDirectory
    }
    
    @State private var showingConfirmationDialog = false
    
    private var _symbol: String {
        if file.isAppDirectory { "app" }
        else if file.isDirectory { "folder" }
        else if file.isArchive { "doc.zipper" }
        else if file.isPlistFile { "list.bullet.rectangle" }
        else if file.isP12Certificate { "checkmark.seal" }
        else { "doc" }
    }
    
    var body: some View {
        HStack(spacing: 14) {
            if viewModel.isEditMode == .active {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
            }
            Group {
                if file.isImageFile {
                    ImageRow(file: file)
                } else if file.isAppPackage {
                    DocumentIconRow(file: file)
                } else {
                    Image(systemName: _symbol).foregroundStyle(.tint)
                }
            }
            .font(.title3)
            .frame(width: 32, height: 32)
            
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name)
                    .fontWeight(.medium)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text([
                    file.isDirectory ? "" : file.formattedSize,
                    file.creationDate?.formatted(date: .abbreviated, time: .omitted) ?? ""
                ].dotted)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            
            if file.isDirectory, viewModel.isEditMode == .inactive {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            if viewModel.isEditMode == .active {
                if viewModel.selectedItems.contains(file) {
                    viewModel.selectedItems.remove(file)
                } else {
                    viewModel.selectedItems.insert(file)
                }
            } else if file.isDirectory {
                onNavigateToDirectory?(file.url)
            } else {
                showingConfirmationDialog = true
            }
        }
        .confirmationDialog(
            file.name,
            isPresented: $showingConfirmationDialog,
            titleVisibility: .visible
        ) {
            fileConfirmationDialogButtons()
        }
        .actionMenu {
            fileConfirmationDialogButtons()
        }
    }
    
    @ViewBuilder
    private func fileConfirmationDialogButtons() -> some View {
        if !file.isDirectory {
            Button {
                quickLookFileURL = file.url
            } label: {
                Label(.localized("Preview"), systemImage: "eye")
            }
        }
        
        if file.isTextFile {
            Button {
                textEditorFileURL = file.url
            } label: {
                Label(.localized("Text Editor"), systemImage: "doc.plaintext")
            }
        }
        
        if file.isPlistFile {
            Button {
                plistFileURL = file.url
            } label: {
                Label(.localized("Plist Editor"), systemImage: "list.bullet")
            }
        }
        
        if !file.isDirectory {
            Button {
                hexEditorFileURL = file.url
            } label: {
                Label(.localized("Hex Editor"), systemImage: "doc.text")
            }
        }
        
        if file.isP12Certificate {
            Button {
                viewModel.importCertificate(file)
            } label: {
                Label(.localized("Import Certificate"), systemImage: "key")
            }
        }
        
        if let ext = file.fileExtension?.lowercased(), ext == "ipa" {
            Button {
                onImportIpa(file)
            } label: {
                Text(.localized("Import to Library"))
                Image(systemName: "square.grid.2x2.fill")
            }
        }
        
        if let ext = file.fileExtension?.lowercased(), ext == "app" {
            Button {
                onPackageApp(file)
            } label: {
                Label(.localized("Package as IPA"), systemImage: "doc.zipper")
            }
        }
        
        if file.isArchive {
            Button {
                onExtractArchive(file)
            } label: {
                Label(.localized("Extract"), systemImage: "doc.zipper")
            }
        }

        Button {
            moveFileItem = file
        } label: {
            Label(.localized("Move"), systemImage: "folder")
        }
        
        Button {
            UIAlertController.showAlertWithTextBox(
                title: .localized("Rename"),
                message: .localized("Enter a new name"),
                textFieldPlaceholder: .localized("File name"),
                textFieldText: file.name,
                submit: .localized("Rename"),
                cancel: .localized("Cancel"),
                onSubmit: { name in
                    viewModel.renameFile(newName: name, item: file)
                }
            )
        } label: {
            Label(.localized("Rename"), systemImage: "pencil")
        }
        
        Button {
            shareItems = [file.url]
            UIActivityViewController.show(activityItems: shareItems)
        } label: {
            Label(.localized("Share"), systemImage: "square.and.arrow.up")
        }
        
        DeleteButton {
            viewModel.deleteFile(file)
        }
    }
}
