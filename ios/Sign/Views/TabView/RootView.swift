//
//  RootView.swift
//  Sign
//

import SwiftUI
import CoreData
import NukeUI

struct RootView: View {
	@ObservedObject private var _router = Router.shared

	var body: some View {
		_tabs.fullScreenCover(item: $_router.signing) { app in
			SigningView(app: app.base, signAndInstall: app.signAndInstall)
		}
	}

	@ViewBuilder
	private var _tabs: some View {
		if #available(iOS 18, *) {
			SidebarTabs(tab: $_router.tab)
		} else {
			TabView(selection: $_router.tab) {
				ForEach(AppTab.main + [.library, .settings], id: \.self) { tab in
					tab.page
						.activityBar()
						.tabItem { Label(tab.title, systemImage: tab.symbol) }
						.tag(tab)
				}
			}
		}
	}
}

// MARK: - iOS 18

@available(iOS 18, *)
private struct SidebarTabs: View {
	@Environment(\.horizontalSizeClass) private var horizontalSizeClass
	@AppStorage("sign.sidebar") private var _customization = TabViewCustomization()
	@StateObject private var _sources = SourcesViewModel.shared
	@State private var _isAddingPresenting = false
	@State private var _selection: Selection = .page(.sign)

	@Binding var tab: AppTab

	private enum Selection: Hashable {
		case page(AppTab)
		case source(NSManagedObjectID)
	}

	@FetchRequest(
		entity: AltSource.entity(),
		sortDescriptors: [NSSortDescriptor(keyPath: \AltSource.name, ascending: true)],
		animation: .snappy
	) private var _allSources: FetchedResults<AltSource>

	private var _isCompact: Bool { horizontalSizeClass == .compact }

	/// The library is one tab on the iPhone and a section in the sidebar of the iPad.
	/// Never returns a tab that is hidden in the current layout, because UIKit crashes when it has to select one.
	private var _visibleSelection: Selection {
		switch _selection {
		case .page(let page) where _isCompact && AppTab.inLibrary.contains(page): .page(.library)
		case .page(.library) where !_isCompact: .page(.certificates)
		case .source where _isCompact: .page(.store)
		default: _selection
		}
	}

	var body: some View {
		TabView(selection: Binding(get: { _visibleSelection }, set: { _selection = $0 })) {
			ForEach(AppTab.main, id: \.self) { tab in
				Tab(tab.title, systemImage: tab.symbol, value: Selection.page(tab)) {
					tab.page.activityBar()
				}
				.customizationID(tab.rawValue)
				.customizationBehavior(.disabled, for: .sidebar, .tabBar)
			}

			Tab(AppTab.library.title, systemImage: AppTab.library.symbol, value: Selection.page(.library)) {
				AppTab.library.page.activityBar()
			}
			.hidden(!_isCompact)

			Tab(AppTab.settings.title, systemImage: AppTab.settings.symbol, value: Selection.page(.settings)) {
				AppTab.settings.page.activityBar()
			}
			.customizationID(AppTab.settings.rawValue)
			.customizationBehavior(.disabled, for: .sidebar, .tabBar)

			TabSection(AppTab.library.title) {
				ForEach(AppTab.inLibrary, id: \.self) { tab in
					Tab(tab.title, systemImage: tab.symbol, value: Selection.page(tab)) {
						tab.page.activityBar()
					}
					.customizationID(tab.rawValue)
				}
			}
			.customizationID("section.library")
			.defaultVisibility(.hidden, for: .tabBar)
			.hidden(_isCompact)

			TabSection(String.localized("Sources")) {
				ForEach(_allSources, id: \.objectID) { source in
					Tab(value: Selection.source(source.objectID)) {
						NavigationStack {
							SourceAppsView(object: [source], viewModel: _sources)
						}
						.activityBar()
					} label: {
						_label(for: source)
					}
					.swipeActions {
						DeleteButton {
							Storage.shared.deleteSource(for: source)
						}
					}
				}
			}
			.sectionActions {
				Button(.localized("Add Source"), systemImage: "plus") { _isAddingPresenting = true }.tint(.primary)
			}
			.customizationID("section.sources")
			.defaultVisibility(.hidden, for: .tabBar)
			.hidden(_isCompact)
		}
		.tabViewStyle(.sidebarAdaptable)
		.tabViewCustomization($_customization)
		.fixedTabBar()
		.sheet(isPresented: $_isAddingPresenting) { SourcesAddView() }
		.onChange(of: tab) { _, tab in
			if _selection != .page(tab) { _selection = .page(tab) }
		}
		.onChange(of: _selection) { _, selection in
			if case .page(let page) = selection, page != tab { tab = page }
		}
	}

	private func _label(for source: AltSource) -> some View {
		Label {
			Text(source.name ?? .localized("Unknown"))
		} icon: {
			LazyImage(url: source.iconURL) { state in
				if let image = state.image {
					image
				} else {
					Image(systemName: "app.dashed")
				}
			}
			.processors([.resize(width: 14), .circle()])
		}
	}
}

private extension View {
	/// The tab bar keeps its size while scrolling.
	@ViewBuilder
	func fixedTabBar() -> some View {
		if #available(iOS 26, *) {
			tabBarMinimizeBehavior(.never)
		} else {
			self
		}
	}
}
