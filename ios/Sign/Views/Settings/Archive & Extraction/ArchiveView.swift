//
//  ArchiveView.swift
//  Feather
//
//  Created by samara on 6.05.2025.
//

import SwiftUI
import Zip
import NimbleViews

struct ArchiveView: View {
	@AppStorage("sign.compressionLevel") private var _compressionLevel: Int = ZipCompression.DefaultCompression.rawValue
	@AppStorage("sign.useShareSheetForArchiving") private var _useShareSheet: Bool = true
	@AppStorage("sign.useLastExportLocation") private var _useLastExportLocation: Bool = false
	@AppStorage(DownloadsFolder.deletesImportedKey) private var _deletesImported: Bool = true
	@AppStorage("sign.extractionLibrary") private var _extractionLibrary: String = "Zip"
    
    var body: some View {
		NBList(.localized("Archive & Extraction")) {
			Section {
				Toggle(isOn: $_deletesImported) { Label(.localized("Delete IPA Files After Import"), systemImage: "trash.fill").labelStyle(.tile(.red)) }
			} footer: {
				Text(.localized("Once an app is in the library, its IPA file is deleted from the Downloads folder. This includes apps from the store."))
			}
			
			Section {
				Picker(selection: $_compressionLevel) {
					ForEach(ZipCompression.allCases, id: \.rawValue) { level in
						Text(level.label).tag(level)
					}
				} label: {
					Label(.localized("Compression Level"), systemImage: "archivebox.fill").labelStyle(.tile(.orange))
				}
			}
			
			Section {
				Toggle(isOn: $_useShareSheet) { Label(.localized("Show Sheet when Exporting"), systemImage: "square.and.arrow.up").labelStyle(.tile(.blue)) }
			} footer: {
				Text(.localized("Toggling show sheet will present a share sheet after exporting to your files."))
			}
            
            Section {
                Toggle(isOn: $_useLastExportLocation) { Label(.localized("Use last copied location"), systemImage: "clock.arrow.circlepath").labelStyle(.tile(.cyan)) }
            } footer: {
                Text(.localized("Whether to remember the last location where a file was copied/moved to or use Sign's documents folder as default."))
            }

            Section {
                Picker(selection: $_extractionLibrary) {
                    ForEach(Options.extractionLibraryValues, id: \.self) { value in
                        Text(value).tag(value)
                    }
                } label: {
                    Label(.localized("Extraction Library"), systemImage: "shippingbox.fill").labelStyle(.tile(.brown))
                }
            } footer: {
                Text(.localized("Choose which library to use for extracting archives. ZIPFoundation is recommended for large files or when Zip is not working."))
            }
		}
    }
}
