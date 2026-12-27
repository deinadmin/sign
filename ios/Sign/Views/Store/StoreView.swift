//
//  StoreView.swift
//  Sign
//

import SwiftUI
import CoreData
import AltSourceKit

/// All apps from all sources. It is pushed or shown inside of a NavigationStack.
struct StoreView: View {
	@StateObject private var _viewModel = SourcesViewModel.shared
	
	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _sources: FetchedResults<AltSource>
	
	var body: some View {
		SourceAppsView(isStore: true, object: Array(_sources), viewModel: _viewModel)
	}
}
