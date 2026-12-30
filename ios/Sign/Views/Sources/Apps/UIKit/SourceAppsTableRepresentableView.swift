//
//  SourceAppsTableView.swift
//  Feather
//
//  Created by samara on 3.05.2025.
//

import SwiftUI
import AltSourceKit

// MARK: - Representable
struct SourceAppsTableRepresentableView: UIViewRepresentable {
    var sources: [StoreSource]
    @Binding var searchText: String
    @Binding var sortOption: SourceAppsView.SortOption
    @Binding var sortAscending: Bool
    /// Two on the iPad, where the apps are cards.
    var columns = 1
    var onSelect: (SourceAppsView.SourceAppRoute) -> Void
    /// The user pulled the list down.
    var onRefresh: () async -> Void
    
    func makeUIView(context: Context) -> UITableView {
        let tableView = UITableView(frame: .zero, style: .plain)
        tableView.register(UITableViewCell.self, forCellReuseIdentifier: "AppCell")
        tableView.register(UITableViewHeaderFooterView.self, forHeaderFooterViewReuseIdentifier: "SectionHeader")
        
        if #available(iOS 17, *) {
            tableView.allowsSelection = true
        } else {
            tableView.allowsSelection = false
        }
        
        context.coordinator.connect(tableView)
        return tableView
    }
    
    func updateUIView(_ tableView: UITableView, context: Context) {
        tableView.sectionHeaderTopPadding = sortOption == .default ? 0 : UITableView.automaticDimension
        
        let isGrid = columns > 1
        tableView.separatorStyle = isGrid ? .none : .singleLine
        tableView.backgroundColor = isGrid ? .systemGroupedBackground : .systemBackground
        
        let coordinator = context.coordinator
        coordinator.onSelect = onSelect
        coordinator.onRefresh = onRefresh
        coordinator.show(news: sources.count == 1 ? sources[0].repository.news ?? [] : [])
        coordinator.show(StoreList.Query(
            sources: sources,
            searchText: searchText,
            sortOption: sortOption,
            sortAscending: sortAscending,
            columns: columns
        ))
    }
    
    func makeCoordinator() -> Coordinator { Coordinator() }
}

// MARK: - Representable Extension: Coordinator
extension SourceAppsTableRepresentableView { @MainActor class Coordinator: NSObject, UITableViewDelegate {
    var onSelect: (SourceAppsView.SourceAppRoute) -> Void = { _ in }
    var onRefresh: () async -> Void = {}
    
    private weak var _tableView: UITableView?
    private var _dataSource: DataSource?
    private let _list = StoreList()
    /// What was asked for last, and what is on the screen.
    private var _query: StoreList.Query?
    private var _content: StoreList.Content?
    private var _update: Task<Void, Never>?
    private var _news: [ASRepository.News] = []
    private var _newsView: UIHostingController<SourceNewsView>?
    
    private var _columns: Int { _content?.query.columns ?? 1 }
    private var _showsSource: Bool { _content?.query.showsSource ?? false }
    
    /// The titles of the sections, which are also their identifiers.
    private final class DataSource: UITableViewDiffableDataSource<String, StoreList.Row> {
        var showsIndex = false
        
        override func sectionIndexTitles(for tableView: UITableView) -> [String]? {
            showsIndex ? snapshot().sectionIdentifiers : nil
        }
        
        override func tableView(_ tableView: UITableView, sectionForSectionIndexTitle title: String, at index: Int) -> Int {
            self.index(for: title) ?? 0
        }
    }
    
    func connect(_ tableView: UITableView) {
        _tableView = tableView
        tableView.delegate = self
        _dataSource = DataSource(tableView: tableView) { [weak self] tableView, indexPath, row in
            let cell = tableView.dequeueReusableCell(withIdentifier: "AppCell", for: indexPath)
            self?._fill(cell, with: row)
            return cell
        }
        _dataSource?.defaultRowAnimation = .fade
        
        let control = UIRefreshControl()
        control.addAction(UIAction { [weak self, weak control] _ in
            Task {
                await self?.onRefresh()
                control?.endRefreshing()
            }
        }, for: .valueChanged)
        tableView.refreshControl = control
    }
    
    // MARK: Content
    
    /// Sorts and filters in the background, then changes only the rows that are different.
    func show(_ query: StoreList.Query) {
        guard query != _query else { return }
        _query = query
        _update?.cancel()
        _update = Task {
            // Only this method changes the content, and the last call wins, so it is still the same afterwards.
            guard let content = await _list.content(for: query, after: _content), !Task.isCancelled else { return }
            _apply(content)
        }
    }
    
    private func _apply(_ content: StoreList.Content) {
        guard let dataSource = _dataSource, let tableView = _tableView else { return }
        let old = _content
        _content = content
        // An update of the sources that has nothing new for this list.
        if let old, old.query.isSameView(as: content.query), old.sections == content.sections, content.changed.isEmpty { return }
        
        dataSource.showsIndex = content.query.sortOption == .name
        var snapshot = NSDiffableDataSourceSnapshot<String, StoreList.Row>()
        snapshot.appendSections(content.sections.map(\.title))
        for section in content.sections { snapshot.appendItems(section.rows, toSection: section.title) }
        
        if let old, old.query.isSameView(as: content.query) {
            snapshot.reconfigureItems(content.changed)
            dataSource.apply(snapshot, animatingDifferences: tableView.window != nil && content.isSmallChange)
            if content.query.sortOption == .name { tableView.reloadSectionIndexTitles() }
        } else {
            // Another list. There is nothing to compare.
            UIView.transition(with: tableView, duration: 0.25, options: [.transitionCrossDissolve, .allowUserInteraction], animations: {
                dataSource.applySnapshotUsingReloadData(snapshot)
            })
        }
    }
    
    func show(news: [ASRepository.News]) {
        guard news != _news, let tableView = _tableView else { return }
        _news = news
        guard !news.isEmpty else {
            (_newsView, tableView.tableHeaderView) = (nil, nil)
            return
        }
        if let view = _newsView {
            view.rootView = SourceNewsView(news: news)
            return
        }
        let header = UIHostingController(rootView: SourceNewsView(news: news))
        _newsView = header
        header.view.translatesAutoresizingMaskIntoConstraints = true
        header.view.backgroundColor = .clear
        header.view.frame = CGRect(origin: .zero, size: CGSize(width: tableView.bounds.width, height: 161))
        DispatchQueue.main.async { [weak self] in
            if self?._newsView === header { tableView.tableHeaderView = header.view }
        }
    }
    
    private func _entry(at indexPath: IndexPath) -> StoreList.Entry? {
        _dataSource?.itemIdentifier(for: indexPath)?.ids.first.flatMap { _content?.entries[$0] }
    }
    
    // MARK: TableView
    
    private func _fill(_ cell: UITableViewCell, with row: StoreList.Row) {
        let entries = row.ids.compactMap { _content?.entries[$0] }
        let columns = _columns
        cell.backgroundColor = columns > 1 ? .clear : .systemBackground
        
        if columns > 1 {
            cell.contentConfiguration = UIHostingConfiguration {
                HStack(spacing: 12) {
                    ForEach(0..<columns, id: \.self) { column in
                        if column < entries.count {
                            self._card(entries[column])
                        } else {
                            Color.clear.frame(maxWidth: .infinity)
                        }
                    }
                }
                // Cards next to each other are equally high.
                .fixedSize(horizontal: false, vertical: true)
            }
            .margins(.vertical, 6)
        } else if let entry = entries.first {
            let showsSource = _showsSource
            cell.contentConfiguration = UIHostingConfiguration {
                SourceAppsCellView(source: entry.source, app: entry.app, showsSource: showsSource)
            }
        }
    }
    
    /// The row has two apps, so taps and menus belong to the cards instead of the table.
    private func _card(_ entry: StoreList.Entry) -> some View {
        SourceAppsCellView(source: entry.source, app: entry.app, showsSource: _showsSource)
            .frame(maxHeight: .infinity, alignment: .top)
            .surface()
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 22, style: .continuous))
            .onTapGesture {
                if #available(iOS 17, *) {
                    self.onSelect(SourceAppsView.SourceAppRoute(source: entry.source, app: entry.app))
                }
            }
            .accessibilityAction {
                if #available(iOS 17, *) {
                    self.onSelect(SourceAppsView.SourceAppRoute(source: entry.source, app: entry.app))
                }
            }
            .actionMenu {
                Menu(.localized("Previous Versions"), systemImage: "square.and.arrow.down.on.square") {
                    self._versions(of: entry.app, symbol: "arrow.down") { version in
                        DownloadManager.shared.startDownload(entry.app, version: version)
                    }
                }
                Menu(.localized("Copy Download URLs"), systemImage: "list.bullet") {
                    self._versions(of: entry.app, symbol: "doc.on.clipboard") { version in
                        UIPasteboard.general.string = entry.app.downloadURL(of: version)?.absoluteString
                    }
                }
                Section { DeleteDownloadButton(app: entry.app) }
            }
    }
    
    @ViewBuilder
    private func _versions(
        of app: ASRepository.App,
        symbol: String,
        action: @escaping (ASRepository.App.Version?) -> Void
    ) -> some View {
        if let versions = app.versions, !versions.isEmpty {
            ForEach(versions.indices, id: \.self) { index in
                Button(versions[index].version, systemImage: symbol) { action(versions[index]) }
            }
        } else {
            Button(app.currentVersion ?? "", systemImage: symbol) { action(nil) }
        }
    }
    
    func tableView(_ tableView: UITableView, shouldHighlightRowAt indexPath: IndexPath) -> Bool {
        _columns == 1
    }
    
    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        if #available(iOS 17, *) {
            tableView.deselectRow(at: indexPath, animated: true)
            
            guard let entry = _entry(at: indexPath) else { return }
            onSelect(SourceAppsView.SourceAppRoute(source: entry.source, app: entry.app))
        }
    }
    
    // Only the sorted lists have sections with titles.
    func tableView(_ tableView: UITableView, heightForHeaderInSection section: Int) -> CGFloat {
        _content?.query.sortOption == .default ? 0 : UITableView.automaticDimension
    }
    
    func tableView(_ tableView: UITableView, viewForHeaderInSection section: Int) -> UIView? {
        guard let content = _content, content.query.sortOption != .default, content.sections.indices.contains(section) else { return nil }
        
        let headerView = tableView.dequeueReusableHeaderFooterView(withIdentifier: "SectionHeader")
        let title = content.sections[section].title
        
        headerView?.contentConfiguration = UIHostingConfiguration {
            HStack {
                Text(verbatim: title)
                Spacer()
            }
            .font(.headline)
            .foregroundStyle(Color.primary)
            .padding(.vertical, 2)
        }
        
        return headerView
    }
    
    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        guard _columns == 1, let entry = _entry(at: indexPath) else { return nil }
        
        return UIContextMenuConfiguration(
            identifier: nil,
            previewProvider: nil
        ) { _ in
            let versionsMenu = UIMenu(
                title: .localized("Copy Download URLs"),
                image: UIImage(systemName: "list.bullet"),
                children: self._contextActions(for: entry.app, with: { version in
                    UIPasteboard.general.string = entry.app.downloadURL(of: version)?.absoluteString
                }, image: UIImage(systemName: "doc.on.clipboard"))
            )
            
            let downloadsMenu = UIMenu(
                title: .localized("Previous Versions"),
                image: UIImage(systemName: "square.and.arrow.down.on.square"),
                children: self._contextActions(for: entry.app, with: { version in
                    DownloadManager.shared.startDownload(entry.app, version: version)
                }, image: UIImage(systemName: "arrow.down"))
            )
            
            guard StoreLibrary.shared.downloaded(entry.app) != nil else { return UIMenu(children: [downloadsMenu, versionsMenu]) }
            let delete = UIAction(title: .localized("Delete"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
                StoreLibrary.shared.askToDelete(entry.app)
            }
            return UIMenu(children: [downloadsMenu, versionsMenu, UIMenu(options: .displayInline, children: [delete])])
        }
    }
    
    // MARK: Actions
    
    private func _contextActions(
        for app: ASRepository.App,
        with action: @escaping (ASRepository.App.Version?) -> Void,
        image: UIImage?
    ) -> [UIAction] {
        if let versions = app.versions, !versions.isEmpty {
            return versions.map { version in
                UIAction(
                    title: version.version,
                    image: image
                ) { _ in
                    action(version)
                }
            }
        } else {
            return [
                UIAction(
                    title: app.currentVersion ?? "",
                    image: image
                ) { _ in
                    action(nil)
                }
            ]
        }
    }
}}
