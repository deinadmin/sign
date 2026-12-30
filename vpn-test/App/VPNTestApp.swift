import SwiftUI
import UniformTypeIdentifiers

@main
struct VPNTestApp: App {
	var body: some Scene {
		WindowGroup { ContentView() }
	}
}

struct ContentView: View {
	@StateObject private var test = TestRun()
	@State private var isImporting = false
	@Environment(\.scenePhase) private var phase

	var body: some View {
		NavigationStack {
			List {
				Section {
					Button(test.isRunning ? "Running…" : "Run Test") { Task { await test.run() } }
						.disabled(test.isRunning)
					Button("Import Pairing File…") { isImporting = true }
						.disabled(test.isRunning)
				} footer: {
					Text(test.hasPairing
						? "Turns the VPN on, reads the installed apps and turns it off again."
						: "Without a pairing file, only the VPN and the connection are tested.")
				}
				if !test.lines.isEmpty {
					Section("Result") {
						ForEach(test.lines) { line in
							Label { Text(line.text).textSelection(.enabled) } icon: {
								Image(systemName: line.state.symbol).foregroundStyle(line.state.color)
							}
						}
						ShareLink("Share Result", item: test.report)
					}
				}
				if !test.apps.isEmpty {
					Section("\(test.apps.count) Apps") {
						ForEach(test.apps) { app in
							VStack(alignment: .leading) {
								Text(app.name)
								Text("\(app.id) · \(app.version)").font(.caption).foregroundStyle(.secondary)
							}
						}
					}
				}
				Section {
					Button("Remove Pairing File and VPN", role: .destructive) { Task { await test.reset() } }
						.disabled(test.isRunning)
				}
			}
			.navigationTitle("VPN Test")
			.sheet(isPresented: $isImporting) {
				FilePicker { test.importPairing($0) }.ignoresSafeArea()
			}
			.onChange(of: phase) { test.refresh() }
		}
	}
}

/// Asks for a copy of the file. `fileImporter` opens the original, and then nothing happens in apps that are
/// signed with a profile for another app ID.
struct FilePicker: UIViewControllerRepresentable {
	let onPick: (URL) -> Void

	func makeCoordinator() -> Coordinator { Coordinator(onPick) }

	func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
		let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
		picker.delegate = context.coordinator
		return picker
	}

	func updateUIViewController(_ picker: UIDocumentPickerViewController, context: Context) {}

	final class Coordinator: NSObject, UIDocumentPickerDelegate {
		private let onPick: (URL) -> Void
		init(_ onPick: @escaping (URL) -> Void) { self.onPick = onPick }
		func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
			if let url = urls.first { onPick(url) }
		}
	}
}
