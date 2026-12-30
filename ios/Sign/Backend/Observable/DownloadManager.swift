//
//  enum.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import Foundation
import AltSourceKit
import SignSync
import Combine
import UIKit.UIImpactFeedbackGenerator
import SwiftUI // For ByteCountFormatter
import UserNotifications

// Import the error handlers module
@_exported import class UIKit.UIImpactFeedbackGenerator

class Download: Identifiable, @unchecked Sendable, ObservableObject {
	@Published var progress: Double = 0.0
	@Published var bytesDownloaded: Int64 = 0
	@Published var totalBytes: Int64 = 0
	@Published var unpackageProgress: Double = 0.0
	/// The file is complete, and goes into the library now.
	@Published var isLoaded = false

	var isImporting: Bool { onlyArchiving || isLoaded || unpackageProgress > 0 }
	
	var overallProgress: Double {
		onlyArchiving
		? unpackageProgress
		: (0.3 * unpackageProgress) + (0.7 * progress)
	}

	var formattedFileSize: String {
		return totalBytes.formattedByteCount
	}
	
	var progressText: String {
		if unpackageProgress > 0 {
			return "\(Int(unpackageProgress * 100))%"
		}
		let downloadedStr = bytesDownloaded.formattedByteCount
		let totalStr = totalBytes.formattedByteCount
		return "\(downloadedStr) / \(totalStr) (\(Int(progress * 100))%)"
	}
    var task: URLSessionDownloadTask?
    var resumeData: Data?
	
	let id: String
	let url: URL
	let fileName: String
	let onlyArchiving: Bool
	/// Where the app is in the store, if it comes from there.
	let origin: URL?
	/// The name in the store, if it comes from there.
	let name: String?
	let iconURL: URL?
	/// Goes with the app, to find updates later.
	var mark: AppMark?
    
    init(
		id: String,
		url: URL,
		onlyArchiving: Bool = false,
		origin: URL? = nil,
		name: String? = nil,
		iconURL: URL? = nil
	) {
		self.id = id
		self.iconURL = iconURL
		self.origin = origin
		self.name = name
        self.url = url
		self.onlyArchiving = onlyArchiving
        self.fileName = url.lastPathComponent
    }
}

class DownloadManager: NSObject, ObservableObject {
	static let shared = DownloadManager()
	
    @Published var downloads: [Download] = []
	
    private var _session: URLSession!
    
    private func _updateBackgroundAudioState() {
        let isNeeded: Bool
        if #available(iOS 26.0, *) {
            // The other downloads are background tasks, which iOS keeps running.
            isNeeded = !DownloadActivities.shared.isEmpty
        } else {
            isNeeded = !downloads.isEmpty
        }
        if isNeeded {
            BackgroundAudioManager.shared.start(for: .download)
        } else {
            BackgroundAudioManager.shared.stop(for: .download)
        }
    }
    
    override init() {
        super.init()
        let configuration = URLSessionConfiguration.default
        _session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
    }
    
    func startDownload(
		from url: URL,
		id: String = UUID().uuidString,
		origin: URL? = nil,
		name: String? = nil,
		iconURL: URL? = nil
	) -> Download {
        if let existingDownload = downloads.first(where: { $0.url == url }) {
            resumeDownload(existingDownload)
            return existingDownload
        }
        print(id)
		let download = Download(id: id, url: url, origin: origin, name: name, iconURL: iconURL)
        
        let task = _session.downloadTask(with: url)
        download.task = task
        task.resume()
        
        downloads.append(download)
		if #available(iOS 26.0, *) {
			// Only apps from the store have a name.
			if name.map({ DownloadActivities.shared.start(for: id, name: $0, iconURL: iconURL) }) != true {
				BackgroundTaskManager.shared.startTask(for: id, title: name ?? url.lastPathComponent)
			}
		}
		_updateBackgroundAudioState()
        return download
    }
	
	/// Downloads an app from the store. Without `version` it is the current one.
	func startDownload(_ app: ASRepository.App, version: ASRepository.App.Version? = nil) {
		guard let url = app.downloadURL(of: version) else { return }
		let mark = MainActor.assumeIsolated { SourcesViewModel.shared.mark(for: app, version: version) }
		let download = startDownload(
			from: url,
			id: app.currentUniqueId,
			origin: app.origin(of: version),
			name: app.currentName,
			iconURL: app.iconURL
		)
		download.mark = mark
	}
	
	func startArchive(
		from url: URL,
		id: String = UUID().uuidString
	) -> Download {
		let download = Download(id: id, url: url, onlyArchiving: true)
		downloads.append(download)
		_updateBackgroundAudioState()
		return download
	}
    
    func resumeDownload(_ download: Download) {
        if let resumeData = download.resumeData {
            let task = _session.downloadTask(withResumeData: resumeData)
            download.task = task
            task.resume()
            _updateBackgroundAudioState()
        } else if let url = download.task?.originalRequest?.url {
            let task = _session.downloadTask(with: url)
            download.task = task
            task.resume()
            _updateBackgroundAudioState()
        }
    }
    
    /// Asks first. An app that is already being imported cannot be stopped.
    @MainActor
    func askToCancel(_ download: Download) {
        guard !download.isImporting else { return }
        StopDownloadAlert.show(for: download.id, name: download.name ?? download.fileName) {
            if !download.isImporting { self.cancelDownload(download) }
        }
    }
    
    /// Without a question. For buttons there is `askToCancel`.
    func cancelDownload(_ download: Download) {
        download.task?.cancel()
        
        _remove(download, success: false)
    }
    
    private func _remove(_ download: Download, success: Bool) {
        guard let index = getDownloadIndex(by: download.id) else { return }
        downloads.remove(at: index)
        MainActor.assumeIsolated { StopDownloadAlert.close(for: download.id) }
        if #available(iOS 26.0, *) {
            DownloadActivities.shared.stop(download.id, success: success)
            BackgroundTaskManager.shared.stopTask(for: download.id, success: success)
        }
        _updateBackgroundAudioState()
    }
    
    /// Shows the progress outside of the app.
    func showProgress(of download: Download) {
        guard #available(iOS 26.0, *) else { return }
        let progress = download.overallProgress
        if !DownloadActivities.shared.update(download.id, progress: progress, isExtracting: download.unpackageProgress > 0) {
            BackgroundTaskManager.shared.updateProgress(for: download.id, progress: progress)
        }
    }
    
	func getDownload(by id: String) -> Download? {
		return downloads.first(where: { $0.id == id })
	}
	
	func getDownloadIndex(by id: String) -> Int? {
		return downloads.firstIndex(where: { $0.id == id })
	}
	
	func getDownloadTask(by task: URLSessionDownloadTask) -> Download? {
		return downloads.first(where: { $0.task == task })
	}
}

extension DownloadManager: URLSessionDownloadDelegate {
	
	func handlePachageFile(
		url: URL,
		dl: Download?,
		completion: @escaping (Error?) -> Void
	) {
		FR.handlePackageFile(url, download: dl) { err in
			if let error = err {
				let generator = UINotificationFeedbackGenerator()
				generator.notificationOccurred(.error)
				print("Package handling error: \(error.localizedDescription)")
				if let nsError = error as? NSError {
					if nsError.domain == NSPOSIXErrorDomain && nsError.code == 28 {
						print("No space left on device")
					} else if nsError.domain == NSCocoaErrorDomain {
						print("Cocoa error: \(nsError.localizedDescription)")
					}
				}
				let errorString = String(describing: error)
				if errorString.contains("notEnoughDiskSpace") {
					print("Not enough disk space for extraction")
				} else if errorString.contains("payloadNotFound") {
					print("Payload folder not found in archive")
				}
			}
			DispatchQueue.main.async {
				if let dl = dl { self._remove(dl, success: err == nil) }
				if err == nil {
					self._notifyDownloadCompleted(fileName: dl?.name ?? url.lastPathComponent)
				}
				completion(err)
			}
		}
	}

	func handlePachageFile(url: URL, dl: Download?) async throws {
		try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
			self.handlePachageFile(url: url, dl: dl) { err in
				if let error = err {
					continuation.resume(throwing: error)
				} else {
					continuation.resume()
				}
			}
		}
	}
	
	func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
		guard let download = getDownloadTask(by: downloadTask) else { return }
		DispatchQueue.main.async {
			download.isLoaded = true
			StopDownloadAlert.close(for: download.id)
		}
		
		let downloadDir = DownloadsFolder.url
		
		do {
			try FileManager.default.createDirectoryIfNeeded(at: downloadDir)
			let suggestedFileName = downloadTask.response?.suggestedFilename ?? download.fileName
			var destinationURL = downloadDir.appendingPathComponent(suggestedFileName)
			if DownloadsFolder.deletesImported {
				// It is deleted soon, and must not take the place of a file that was there before.
				destinationURL = DownloadsFolder.unused(destinationURL)
			}
			try FileManager.default.removeFileIfNeeded(at: destinationURL)
			try FileManager.default.moveItem(at: location, to: destinationURL)
			self.handlePachageFile(url: destinationURL, dl: download) { err in
				if let error = err {
					print("Error handling downloaded file: \(error.localizedDescription)")
				}
			}
		} catch {
			print("Error handling downloaded file: \(error.localizedDescription)")
			DispatchQueue.main.async { self._remove(download, success: false) }
		}
	}
    
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard let download = getDownloadTask(by: downloadTask) else { return }
        
        DispatchQueue.main.async {
            download.progress = totalBytesExpectedToWrite > 0
			? Double(totalBytesWritten) / Double(totalBytesExpectedToWrite)
			: 0
            download.bytesDownloaded = totalBytesWritten
            download.totalBytes = totalBytesExpectedToWrite
            self.showProgress(of: download)
        }
    }
    
    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard
			let _ = error,
			let downloadTask = task as? URLSessionDownloadTask,
			let download = getDownloadTask(by: downloadTask)
		else {
			return
		}
		
		DispatchQueue.main.async {
			self._remove(download, success: false)
		}
    }
    
    
    private func _notifyDownloadCompleted(fileName: String) {
        guard OptionsManager.shared.options.notifications else { return }
        let content = UNMutableNotificationContent()
        content.title = String.localized("Download Completed")
        content.body = fileName
        content.sound = .default
        
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 0.1, repeats: false)
        let request = UNNotificationRequest(
            identifier: "download.\(fileName)",
            content: content,
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error { print("Failed to schedule notification: \(error.localizedDescription)") }
        }
    }
}
