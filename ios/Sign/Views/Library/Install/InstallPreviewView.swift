//
//  InstallPreview.swift
//  Feather
//
//  Created by samara on 22.04.2025.
//

import SwiftUI
import NimbleViews
import IDeviceSwift

// MARK: - View
/// Shows an installation. It goes on when this is closed, only the button stops it.
struct InstallPreviewView: View {
	@Environment(\.dismiss) var dismiss
	@StateObject private var _job: InstallJob

	init(app: AppInfoPresentable, isSharing: Bool = false) {
		__job = StateObject(wrappedValue: InstallJob.of(app, isSharing: isSharing))
	}

	private var _viewModel: InstallerStatusViewModel { _job.viewModel }
	private var _image: UIImage? { AppIcons.image(for: _job.app) }

	// MARK: Body
	var body: some View {
		VStack(spacing: 0) {
			Spacer(minLength: 0)
			InstallProgressView(app: _job.app, viewModel: _viewModel)
			Text(_job.app.name ?? .localized("Unknown"))
				.font(.title2.weight(.semibold))
				.lineLimit(1)
				.padding(.top, 22)
			_status()
			Spacer(minLength: 0)
			_buttons()
				.controlSize(.large)
				.frame(maxWidth: 420)
		}
		.padding(24)
		.frame(maxWidth: .infinity, maxHeight: .infinity)
		.background { Ambience(image: _image) }
		.accent(_image.flatMap { Color(icon: $0) })
		.animation(.smooth, value: _viewModel.isCompleted)
		.animation(.smooth, value: _job.canCancel)
		.presentationDetents([.height(340)])
		.presentationDragIndicator(.visible)
		.onAppear {
			_job.close = { dismiss() }
			_job.appear()
		}
		.onDisappear { _job.disappear() }
	}

	@ViewBuilder
	private func _buttons() -> some View {
		HStack(spacing: 10) {
			if _viewModel.isCompleted, let id = _job.app.identifier {
				Button {
					UIApplication.openApp(with: id)
				} label: {
					Text(.localized("Open")).fontWeight(.semibold).frame(maxWidth: .infinity)
				}
				.prominent()
			}
			if _job.canCancel {
				Button {
					_job.cancel()
					dismiss()
				} label: {
					Text(.localized("Cancel")).frame(maxWidth: .infinity)
				}
				.glassButton()
			}
			// An export ends with its page.
			if !_job.isSharing || !_job.canCancel {
				Button { dismiss() } label: {
					Text(_job.isRunning ? .localized("Hide") : .localized("Done")).frame(maxWidth: .infinity)
				}
				.glassButton()
			}
		}
	}

	@ViewBuilder
	private func _status() -> some View {
		Text(_viewModel.statusLabel)
			.foregroundStyle(.secondary)
			.contentTransition(.opacity)
			.animation(.smooth, value: _viewModel.statusLabel)
			.padding(.top, 4)
		if let note = _viewModel.note, !_viewModel.isCompleted {
			Text(verbatim: note)
				.font(.footnote)
				.foregroundStyle(.secondary)
				.multilineTextAlignment(.center)
				.lineLimit(3)
				.padding(.top, 6)
		}
	}
}
