//
//  SourcesView.swift
//  Feather
//
//  Created by samara on 10.04.2025.
//

import CoreData
import AltSourceKit
import SwiftUI
import NimbleViews

// MARK: - View
struct SourcesView: View {
	@StateObject var viewModel = SourcesViewModel.shared
	@State private var _isAddingPresenting = false
	@State private var _searchText = ""
	
	private var _filteredSources: [AltSource] {
		_sources.filter { _searchText.isEmpty || ($0.name?.localizedCaseInsensitiveContains(_searchText) ?? false) }
	}
	
	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>
	
	// MARK: Body
	var body: some View {
		Group {
			if _sources.isEmpty {
				EmptyState(
					title: .localized("No Sources"),
					symbol: "globe",
					text: .localized("Add a source to browse and download its apps.")
				) {
					Button(.localized("Add Source…")) { _isAddingPresenting = true }
						.prominent()
						.controlSize(.large)
				}
			} else {
				List {
					ForEach(_filteredSources) { source in
						NavigationLink {
							SourceAppsView(object: [source], viewModel: viewModel)
						} label: {
							SourcesCellView(source: source)
						}
					}
				}
				.listStyle(.insetGrouped)
				.scrollContentBackground(.hidden)
				.column()
				.searchable(text: $_searchText, placement: .platform())
				.refreshable {
					await viewModel.fetchSources(Array(_sources), refresh: true)
				}
			}
		}
		.background(Color(uiColor: .systemGroupedBackground))
		.navigationTitle(.localized("Sources"))
		.toolbar {
			BarItem(placement: .topBarTrailing) {
				Button(.localized("Add Source"), systemImage: "plus") { _isAddingPresenting = true }
			}
		}
		.sheet(isPresented: $_isAddingPresenting) { SourcesAddView() }
	}
}
