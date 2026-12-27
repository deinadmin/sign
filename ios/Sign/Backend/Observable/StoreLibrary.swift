//
//  StoreLibrary.swift
//  Sign
//

import CoreData

/// The unsigned apps that were downloaded from the store, by `ASRepository.App.origin(of:)`.
/// An app that is deleted from Sign disappears here too.
final class StoreLibrary: NSObject, ObservableObject, NSFetchedResultsControllerDelegate {
	static let shared = StoreLibrary()

	@Published private(set) var apps: [URL: Imported] = [:]
	private let _results: NSFetchedResultsController<Imported>

	private override init() {
		let request = Imported.fetchRequest()
		request.predicate = NSPredicate(format: "source != nil")
		request.sortDescriptors = [NSSortDescriptor(keyPath: \Imported.date, ascending: true)]
		_results = NSFetchedResultsController(
			fetchRequest: request,
			managedObjectContext: Storage.shared.context,
			sectionNameKeyPath: nil,
			cacheName: nil
		)
		super.init()
		_results.delegate = self
		reload()
	}

	/// Needed after a reset, which deletes behind the back of Core Data.
	func reload() {
		try? _results.performFetch()
		_update()
	}

	private func _update() {
		let found = (_results.fetchedObjects ?? []).compactMap { app in app.source.map { ($0, app) } }
		apps = Dictionary(found) { $1 }  // the newest one
	}

	func controllerDidChangeContent(_ controller: NSFetchedResultsController<NSFetchRequestResult>) {
		_update()
	}
}
