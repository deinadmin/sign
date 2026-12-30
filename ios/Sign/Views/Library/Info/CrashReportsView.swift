//
//  CrashReportsView.swift
//  Sign
//

import IDeviceSwift
import NimbleExtensions
import SwiftUI

/// What iOS wrote down when an app crashed.
struct CrashReportsView: View {
	let program: String
	@StateObject private var _session = DeviceSession()

	struct Report: Identifiable, Hashable {
		let id: String
		/// The name contains the time: "App-2026-12-01-101010.ips".
		var date: Date? {
			guard let range = id.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return nil }
			let format = DateFormatter()
			format.locale = Locale(identifier: "en_US_POSIX")
			format.dateFormat = "yyyy-MM-dd-HHmmss"
			return format.date(from: String(id[range]))
		}
		/// Too much work or memory, which is not always a crash.
		var isResource: Bool { id.contains("_resource") }
	}

	@State private var _reports: [Report]?
	@State private var _problem: String?
	@State private var _isDeleting = false

	var body: some View {
		List {
			ForEach(_reports ?? []) { report in
				NavigationLink { CrashReportView(report: report) } label: {
					VStack(alignment: .leading, spacing: 2) {
						Text(verbatim: report.date?.formatted(date: .abbreviated, time: .standard) ?? report.id)
						Text(report.isResource ? .localized("Used Too Many Resources") : .localized("Crash"))
							.font(.subheadline)
							.foregroundStyle(.secondary)
					}
				}
				.swipeActions { DeleteButton { _delete([report]) } }
			}
		}
		.overlay {
			if let _problem, _reports == nil {
				EmptyState(title: .localized("Could Not Load the Reports"), symbol: "exclamationmark.triangle", text: _problem) {
					Button(.localized("Try Again")) { Task { await _load(again: true) } }.prominent()
				}
			} else if _reports == nil {
				ProgressView()
			} else if _reports?.isEmpty == true {
				EmptyState(
					title: .localized("No Crash Reports"), symbol: "checkmark.circle",
					text: .localized("iOS has no reports about this app. New ones can take a moment to appear.")
				)
			}
		}
		.refreshable { await _load(again: true) }
		.task { if _reports == nil { await _load() } }
		.navigationTitle(.localized("Crash Reports"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			BarItem(placement: .topBarTrailing) {
				DeleteButton(title: .localized("Delete All")) { _isDeleting = true }
					.disabled(_reports?.isEmpty != false)
					.confirmationDialog(
						String.localized("Delete all crash reports of this app?"), isPresented: $_isDeleting, titleVisibility: .visible
					) {
						Button(.localized("Delete All"), role: .destructive) { _delete(_reports ?? []) }
					}
			}
		}
	}

	private func _load(again: Bool = false) async {
		if again, _problem != nil { DeviceAccess.shared.reconnect() }
		_problem = nil
		let program = program
		// Pulling down ends its own task when the page is drawn again.
		await Task {
			do {
				let names = try await DeviceAccess.shared.perform { link, _ in try link.crashReports(of: program) }
				_reports = names.map(Report.init).sorted { ($0.date ?? .distantPast) > ($1.date ?? .distantPast) }
			} catch { _problem = DeviceAccess.explain(error) }
		}.value
	}

	private func _delete(_ reports: [Report]) {
		let names = reports.map(\.id)
		Task {
			do { try await DeviceAccess.shared.perform { link, _ in try link.deleteCrashReports(names) } } catch {
				UIAlertController.showAlertWithOk(title: .localized("Crash Reports"), message: DeviceAccess.explain(error))
			}
			await _load()
		}
	}
}

/// The reason for a crash, and the whole report.
private struct CrashReportView: View {
	let report: CrashReportsView.Report
	@State private var _text: String?
	@State private var _facts: [(title: String, value: String)] = []
	@State private var _problem: String?

	var body: some View {
		List {
			if !_facts.isEmpty {
				Section {
					ForEach(_facts, id: \.title) { fact in
						LabeledContent(fact.title) { Text(verbatim: fact.value).textSelection(.enabled) }
					}
				}
			}
			if let _text {
				Section {
					TextEditor(text: .constant(_text))
						.font(.system(size: 11, design: .monospaced))
						.frame(height: 460)
				} header: {
					Text(.localized("Report"))
				}
			}
		}
		.overlay {
			if let _problem {
				EmptyState(title: .localized("Could Not Load the Reports"), symbol: "exclamationmark.triangle", text: _problem)
			} else if _text == nil {
				ProgressView()
			}
		}
		.navigationTitle(report.date?.formatted(date: .abbreviated, time: .shortened) ?? .localized("Crash"))
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			BarItem(placement: .topBarTrailing) {
				Button(.localized("Share"), systemImage: "square.and.arrow.up", action: _share).disabled(_text == nil)
			}
		}
		.task { if _text == nil { await _load() } }
	}

	private func _load() async {
		let name = report.id
		do {
			let data = try await DeviceAccess.shared.perform { link, _ in try link.crashReport(name) }
			let text = String(decoding: data, as: UTF8.self)
			(_facts, _text) = (Self._read(text), text)
		} catch { _problem = DeviceAccess.explain(error) }
	}

	/// The first line describes the report, the rest is the report itself. Both are JSON.
	private static func _read(_ text: String) -> [(title: String, value: String)] {
		func object(_ part: Substring) -> [String: Any] {
			(try? JSONSerialization.jsonObject(with: Data(part.utf8))) as? [String: Any] ?? [:]
		}
		let end = text.firstIndex(of: "\n") ?? text.endIndex
		let head = object(text[..<end]), body = object(text[end...])
		let exception = body["exception"] as? [String: Any], termination = body["termination"] as? [String: Any]
		let messages = (body["asi"] as? [String: Any])?.values.compactMap { ($0 as? [String])?.joined(separator: "\n") }
		let facts: [(title: String, value: String?)] = [
			(.localized("Version"), head["app_version"] as? String),
			(.localized("System"), head["os_version"] as? String),
			(.localized("Exception"), [exception?["type"] as? String ?? "", exception?["signal"] as? String ?? ""].dotted),
			(.localized("Reason"), termination?["indicator"] as? String),
			(.localized("Message"), messages?.joined(separator: "\n"))
		]
		return facts.compactMap { fact in fact.value.flatMap { $0.isEmpty ? nil : (fact.title, $0) } }
	}

	private func _share() {
		let file = FileManager.default.temporaryDirectory.appendingPathComponent((report.id as NSString).lastPathComponent)
		guard let _text, (try? _text.write(to: file, atomically: true, encoding: .utf8)) != nil else { return }
		UIActivityViewController.show(activityItems: [file])
	}
}
