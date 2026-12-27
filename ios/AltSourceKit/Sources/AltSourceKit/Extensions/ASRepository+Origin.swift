//
//  ASRepository+Origin.swift
//  Sign
//

import Foundation

public extension ASRepository.App {
	/// The file of a version, or of the current one.
	func downloadURL(of version: Version? = nil) -> URL? {
		if let version { version.downloadURL } else { currentDownloadUrl }
	}

	/// Names one version of an app in the store, to find it again among the downloaded apps: the address of its
	/// file, with version, build and date after the #. Some sources use one address for every new version.
	func origin(of version: Version? = nil) -> URL? {
		let version = version ?? currentAppVersion
		guard
			let url = version == nil ? currentDownloadUrl : version?.downloadURL ?? currentDownloadUrl,
			var parts = URLComponents(url: url, resolvingAgainstBaseURL: true)
		else {
			return nil
		}
		let date = (version == nil ? currentDate : version?.date)?.date.timeIntervalSince1970
		parts.fragment = [version?.version ?? currentVersion, version?.build, date.map { String(Int($0)) }]
			.map { $0 ?? "" }
			.joined(separator: ";")
		return parts.url
	}
}
