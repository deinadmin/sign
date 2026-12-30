//
//  StopDownloadAlert.swift
//  Sign
//

import UIKit

/// The question before a download is stopped, the same everywhere in the app.
@MainActor
enum StopDownloadAlert {
	private static weak var _alert: UIAlertController?
	private static var _id: String?

	static func show(for id: String, name: String, stop: @escaping () -> Void) {
		guard _alert == nil, let presenter = UIApplication.topViewController() else { return }
		let alert = UIAlertController(
			title: .localized("Stop Download?"),
			message: .localized("“%@” has to be downloaded from the beginning after that.", arguments: name),
			preferredStyle: .alert
		)
		alert.addAction(UIAlertAction(title: .localized("Stop"), style: .destructive) { _ in stop() })
		alert.addAction(UIAlertAction(title: .localized("Keep Downloading"), style: .cancel))
		(_alert, _id) = (alert, id)
		presenter.present(alert, animated: true)
	}

	/// The download came to its end while the question was open. Without an animation, so that the next screen can open.
	static func close(for id: String) {
		guard _id == id else { return }
		_alert?.dismiss(animated: false)
		(_alert, _id) = (nil, nil)
	}
}
