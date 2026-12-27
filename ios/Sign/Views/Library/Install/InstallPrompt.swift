//
//  InstallPrompt.swift
//  Sign
//

import NimbleViews
import SwiftUI

/// Makes iOS ask whether to install an app, without a browser if possible.
///
/// Since iOS 18 an app may need entitlements to open the link itself, and some certificates do not have them. Safari
/// may always open it, so if iOS does not ask, a page that leads to the link is shown. That page cannot be hidden,
/// because Safari can ask a question of its own in it.
@MainActor
final class InstallPrompt: ObservableObject {
	@Published var needsPage = false
	private var _task: Task<Void, Never>?

	func ask(_ installer: ServerInstaller) {
		stop()
		_task = Task {
			let isAsking = await _open(installer.installLink)
			// The page only knows the link with the manifest from the internet.
			if !isAsking, !Task.isCancelled, ServerInstaller.getServerMethod() == 1 { needsPage = true }
		}
	}

	/// The app is on its way, or nobody waits for it anymore.
	func stop() {
		_task?.cancel()
		(_task, needsPage) = (nil, false)
	}

	/// The question of iOS covers the app, so the app becomes inactive. There is no other sign of it.
	private func _open(_ link: URL?) async -> Bool {
		var isInactive = false
		let observer = NotificationCenter.default.addObserver(
			forName: UIApplication.willResignActiveNotification, object: nil, queue: .main
		) { _ in isInactive = true }
		defer { NotificationCenter.default.removeObserver(observer) }

		guard let link, await UIApplication.shared.open(link) else { return false }
		// iOS loads the manifest before it asks.
		for _ in 0..<40 where !isInactive && !Task.isCancelled {
			try? await Task.sleep(nanoseconds: 250_000_000)
		}
		return isInactive
	}
}

extension View {
	func installPrompt(_ prompt: InstallPrompt, page: URL) -> some View {
		modifier(InstallPromptPage(prompt: prompt, url: page))
	}
}

private struct InstallPromptPage: ViewModifier {
	@ObservedObject var prompt: InstallPrompt
	let url: URL

	func body(content: Content) -> some View {
		content.sheet(isPresented: $prompt.needsPage) {
			SafariRepresentableView(url: url).ignoresSafeArea()
		}
	}
}
