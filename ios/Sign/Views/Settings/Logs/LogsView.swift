//
//  LogsView.swift
//  Ksign
//
//  Created by Nagata Asami on 7/10/25.
//

import SwiftUI

struct LogsView: View {
	@ObservedObject var manager: LogsManager
	@State private var _isClearing = false

	private var _lastId: LogEntry.ID? { manager.entries.last?.id }

	var body: some View {
		Group {
			ScrollViewReader { proxy in
				ScrollView {
					LazyVStack(alignment: .leading, spacing: 0) {
						ForEach(manager.entries) { entry in
							Text(entry.message)
								.font(.system(size: 12, weight: .regular, design: .monospaced))
								.textSelection(.enabled)
								.frame(maxWidth: .infinity, alignment: .leading)
								.padding(.horizontal)
								.padding(.vertical, 1)
								.id(entry.id)
						}
					}
				}
				.onAppear { if let id = _lastId { proxy.scrollTo(id, anchor: .bottom) } }
				.onChange(of: manager.entries.count) { _ in
					if let id = _lastId { proxy.scrollTo(id, anchor: .bottom) }
				}
			}
			.overlay {
				if manager.entries.isEmpty {
					EmptyState(
						title: .localized("No Logs"),
						symbol: "text.alignleft",
						text: .localized("What Sign does while it signs and installs apps appears here.")
					)
				}
			}
			.navigationTitle(.localized("Logs"))
			.navigationBarTitleDisplayMode(.inline)
			.toolbar {
				BarItemGroup(placement: .topBarTrailing) {
					Button {
						if manager.isCapturing { manager.stopCapture() } else { manager.startCapture() }
					} label: {
						Label(
							manager.isCapturing ? .localized("Pause") : .localized("Record"),
							systemImage: manager.isCapturing ? "pause" : "record.circle"
						)
					}
					Button(.localized("Share"), systemImage: "square.and.arrow.up", action: exportLogs)
						.disabled(manager.entries.isEmpty)
					Button(.localized("Clear"), systemImage: "trash") { _isClearing = true }
						.disabled(manager.entries.isEmpty)
						.confirmationDialog(String.localized("Clear"), isPresented: $_isClearing) {
							Button(.localized("Clear"), role: .destructive) { manager.clear() }
						}
				}
			}
		}
	}

	private func exportLogs() {
		let logText = manager.exportToText()

		let dateFormatter = DateFormatter()
		dateFormatter.dateFormat = "yyyy-MM-dd-HHmmss"
		let timestamp = dateFormatter.string(from: Date())
		let fileName = "Sign-Logs-\(timestamp).txt"

		let tempDir = FileManager.default.temporaryDirectory
		let fileURL = tempDir.appendingPathComponent(fileName)

		do {
			try logText.write(to: fileURL, atomically: true, encoding: .utf8)
			UIActivityViewController.show(activityItems: [fileURL])
		} catch {
			print("Error exporting logs: \(error.localizedDescription)")
		}
	}
}


