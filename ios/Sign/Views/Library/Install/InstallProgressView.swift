//
//  InstallProgressView.swift
//  Feather
//
//  Created by samara on 23.04.2025.
//

import SwiftUI
import IDeviceSwift

/// The icon with a ring around it that fills up during the installation.
struct InstallProgressView: View {
	var app: AppInfoPresentable
	@ObservedObject var viewModel: InstallerStatusViewModel
	var size: CGFloat = 88
	
	private var _isBroken: Bool {
		if case .broken = viewModel.status { true } else { false }
	}
	
	var body: some View {
		FRAppIconView(app: app, size: size)
			.overlay {
				ProgressOutline(
					progress: viewModel.isCompleted ? 1 : viewModel.overallProgress,
					size: size * 1.18,
					lineWidth: max(2, size * 0.035)
				)
				.opacity(viewModel.isCompleted || _isBroken ? 0 : 1)
			}
			.overlay(alignment: .bottomTrailing) {
				if viewModel.isCompleted || _isBroken {
					Image(systemName: _isBroken ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
						.font(.system(size: size * 0.32))
						.symbolRenderingMode(.palette)
						.foregroundStyle(.white, _isBroken ? .red : .green)
						.offset(x: size * 0.1, y: size * 0.1)
						.transition(.scale.combined(with: .opacity))
				}
			}
			.animation(.smooth, value: viewModel.isCompleted)
			.animation(.smooth, value: _isBroken)
	}
}
