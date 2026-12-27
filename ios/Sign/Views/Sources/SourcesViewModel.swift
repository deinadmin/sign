//
//  SourcesViewModel.swift
//  Feather
//
//  Created by samara on 30.04.2025.
//

import Foundation
import AltSourceKit
import SwiftUI
import NimbleJSON

// MARK: - Class
final class SourcesViewModel: ObservableObject {
	static let shared = SourcesViewModel()
	
	typealias RepositoryDataHandler = Result<ASRepository, Error>
	
	private let _dataService = NBFetchService()
	
	@Published private(set) var isFinished = true
	@Published private(set) var sources: [AltSource: ASRepository] = [:]
	
	/// Loads the sources that are not loaded yet, or all of them again.
	@MainActor
	func fetchSources(_ sources: [AltSource], refresh: Bool = false, batchSize: Int = 4) async {
		// Only one at a time. Sources that were added in the meantime are loaded afterwards.
		while !isFinished {
			try? await Task.sleep(nanoseconds: 200_000_000)
			if Task.isCancelled { return }
		}
		
		let sourcesArray = refresh ? sources : sources.filter { self.sources[$0] == nil }
		guard !sourcesArray.isEmpty else { return }
		
		isFinished = false
		defer { isFinished = true }
		
		for startIndex in stride(from: 0, to: sourcesArray.count, by: batchSize) {
			let endIndex = min(startIndex + batchSize, sourcesArray.count)
			let batch = sourcesArray[startIndex..<endIndex]
			
			let batchResults = await withTaskGroup(of: (AltSource, ASRepository?).self, returning: [AltSource: ASRepository].self) { group in
				for source in batch {
					group.addTask {
						guard let url = source.sourceURL else {
							return (source, nil)
						}
						
						return await withCheckedContinuation { continuation in
							self._dataService.fetch(from: url) { (result: RepositoryDataHandler) in
								switch result {
								case .success(let repo):
									continuation.resume(returning: (source, repo))
								case .failure(_):
									continuation.resume(returning: (source, nil))
								}
							}
						}
					}
				}
				
				var results = [AltSource: ASRepository]()
				for await (source, repo) in group {
					if let repo {
						results[source] = repo
					}
				}
				return results
			}
			
			self.sources.merge(batchResults) { $1 }
		}
	}
}
