//
//  InstallPrompt.swift
//  Sign
//

import NimbleExtensions
import SafariServices
import UIKit

/// Makes iOS ask whether to install an app, without a browser if possible.
///
/// Since iOS 18 an app may need entitlements to open the link itself, and some certificates do not have them. Safari
/// may always open it, so if iOS does not ask, a page that leads to the link is shown. That page cannot be hidden,
/// because Safari can ask a question of its own in it. It opens above whatever is there, because the page of the
/// installation can be closed by then.
@MainActor
final class InstallPrompt {
	/// Several apps can need a page. They come one after the other.
	private static weak var _shown: SFSafariViewController?

	private var _task: Task<Void, Never>?
	private weak var _page: SFSafariViewController?
	private var _isTrying = false

	/// Whether the question may still come or be open.
	var isAsking: Bool { _isTrying || _page?.presentingViewController != nil }

	func ask(_ installer: ServerInstaller) {
		stop()
		_isTrying = true
		_task = Task {
			// Only the app in front may open a link.
			while UIApplication.shared.applicationState != .active, !Task.isCancelled { await Self._wait() }
			guard !Task.isCancelled else { return }
			let isAsking = await _open(installer.installLink)
			// The page only knows the link with the manifest from the internet.
			if !isAsking, !Task.isCancelled, ServerInstaller.getServerMethod() == 1 { await _show(installer.pageEndpoint) }
			if !Task.isCancelled { _isTrying = false }
		}
	}

	/// The app is on its way, or nobody waits for it anymore.
	func stop() {
		_task?.cancel()
		(_task, _isTrying) = (nil, false)
		_page?.presentingViewController?.dismiss(animated: true)
		_page = nil
	}

	/// The page on top, as soon as it can show something.
	static func presenter() async -> UIViewController? {
		while !Task.isCancelled {
			if let page = UIApplication.topViewController(), !(page is UIAlertController), !page.isBeingDismissed, !page.isBeingPresented {
				return page
			}
			await _wait()
		}
		return nil
	}

	private static func _wait() async { try? await Task.sleep(nanoseconds: 250_000_000) }

	private func _show(_ url: URL) async {
		while Self._shown?.presentingViewController != nil, !Task.isCancelled { await Self._wait() }
		guard let presenter = await Self.presenter(), !Task.isCancelled else { return }
		// Another app can have been faster.
		if Self._shown?.presentingViewController != nil { return await _show(url) }
		let page = SFSafariViewController(url: url)
		page.modalPresentationStyle = .pageSheet
		(_page, Self._shown) = (page, page)
		presenter.present(page, animated: true)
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
		for _ in 0..<40 where !isInactive && !Task.isCancelled { await Self._wait() }
		return isInactive
	}
}
