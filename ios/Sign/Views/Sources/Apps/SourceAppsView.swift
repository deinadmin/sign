//
//  SourceAppsView.swift
//  Feather
//
//  Created by samara on 1.05.2025.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import UIKit

// MARK: - Extension: View (Enil)
extension SourceAppsView {
    enum SortOption: String, CaseIterable {
        case `default` = "default"
        case name
        case date
        
        var displayName: String {
            switch self {
            case .default:  .localized("Default")
            case .name:     .localized("Name")
            case .date:     .localized("Date")
            }
        }
    }
}

// MARK: - View
struct SourceAppsView: View {
    @AppStorage("sign.sortOptionRawValue") private var _sortOptionRawValue: String = SortOption.default.rawValue
    @AppStorage("sign.sortAscending") private var _sortAscending: Bool = true
    
    @State private var _sortOption: SortOption = .default
    @State private var _selectedRoute: SourceAppRoute?
    
    @State private var _searchText = ""
    @State private var _isAddingPresenting = false
    var isStore: Bool = false
    
    private var _navigationTitle: String {
        if isStore {
            return .localized("Store")
        } else if object.count == 1 {
            return object[0].name ?? .localized("Unknown")
        } else {
            return .localized("%lld Sources", arguments: object.count)
        }
    }
    
    var object: [AltSource]
    @ObservedObject var viewModel: SourcesViewModel
    
    private var _repositories: [ASRepository] {
        object.compactMap { viewModel.sources[$0] }
    }
    
    // MARK: Body
    var body: some View {
        ZStack {
            if !_repositories.isEmpty {
                SourceAppsTableRepresentableView(
                    sources: _repositories,
                    searchText: $_searchText,
                    sortOption: $_sortOption,
                    sortAscending: $_sortAscending,
                    onSelect: {self._selectedRoute = $0}
                )
                .ignoresSafeArea()
            } else if object.isEmpty {
                EmptyState(
                    title: .localized("No Sources"),
                    symbol: "bag",
                    text: .localized("Add a source to browse and download its apps.")
                ) {
                    Button(.localized("Add Source…")) { _isAddingPresenting = true }
                        .prominent()
                        .controlSize(.large)
                }
            } else if !viewModel.isFinished {
                ProgressView()
            } else {
                EmptyState(
                    title: .localized("Could Not Load the Apps"),
                    symbol: "wifi.exclamationmark",
                    text: .localized("Check your internet connection and the address of the source.")
                ) {
                    Button(.localized("Try Again"), action: _refresh)
                        .prominent()
                        .controlSize(.large)
                }
            }
        }
        .navigationTitle(_navigationTitle)
        .searchable(text: $_searchText, placement: .platform())
        .toolbar {
            if isStore {
                BarItem(placement: .topBarLeading) {
                    NavigationLink {
                        SourcesView()
                    } label: {
                        Text(.localized("Sources"))
                    }
                }
            }
            
            BarItem(placement: .topBarTrailing) {
                Menu {
                    _sortActions()
                    Section {
                        Button(.localized("Refresh"), systemImage: "arrow.clockwise", action: _refresh)
                        _linkActions()
                    }
                } label: {
                    Label(.localized("Options"), systemImage: "line.3.horizontal.decrease")
                }
            }
        }
        .sheet(isPresented: $_isAddingPresenting) { SourcesAddView() }
        .task(id: object) {
            await viewModel.fetchSources(object)
        }
        .onAppear {
            _sortOption = SortOption(rawValue: _sortOptionRawValue) ?? .default
        }
        .onChange(of: _sortOption) { newValue in
            _sortOptionRawValue = newValue.rawValue
        }
        .navigationDestinationIfAvailable(item: $_selectedRoute) { route in
            SourceAppsDetailView(source: route.source, app: route.app)
        }
    }
    
    private func _refresh() {
        Task { await viewModel.fetchSources(object, refresh: true) }
    }
    
    struct SourceAppRoute: Identifiable, Hashable {
        let source: ASRepository
        let app: ASRepository.App
        let id: String = UUID().uuidString
    }
}

// MARK: - Extension: View (Sort)
extension SourceAppsView {
    @ViewBuilder
    private func _linkActions() -> some View {
        if let repository = _repositories.first, _repositories.count == 1 {
            if let url = repository.website {
                Button(.localized("Visit Website"), systemImage: "globe") { UIApplication.open(url) }
            }
            if let url = repository.patreonURL {
                Button(.localized("Visit Patreon"), systemImage: "dollarsign.circle") { UIApplication.open(url) }
            }
        }
        Button(object.count == 1 ? .localized("Copy Link") : .localized("Copy Links"), systemImage: "doc.on.doc") {
            UIPasteboard.general.string = object.compactMap { $0.sourceURL?.absoluteString }.joined(separator: "\n")
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }
        .disabled(object.isEmpty)
    }
    
    @ViewBuilder
    private func _sortActions() -> some View {
        Section(.localized("Sort by")) {
            ForEach(SortOption.allCases, id: \.displayName) { opt in
                _sortButton(for: opt)
            }
        }
    }
    
    private func _sortButton(for option: SortOption) -> some View {
        Button {
            if _sortOption == option {
                _sortAscending.toggle()
            } else {
                _sortOption = option
                _sortAscending = true
            }
        } label: {
            HStack {
                Text(option.displayName)
                Spacer()
                if _sortOption == option {
                    Image(systemName: _sortAscending ? "chevron.up" : "chevron.down")
                }
            }
        }
    }
}

import SwiftUI

extension View {
    @ViewBuilder
    func navigationDestinationIfAvailable<Item: Identifiable & Hashable, Destination: View>(
        item: Binding<Item?>,
        @ViewBuilder destination: @escaping (Item) -> Destination
    ) -> some View {
        if #available(iOS 17, *) {
            self.navigationDestination(item: item, destination: destination)
        } else {
            self
        }
    }
}
