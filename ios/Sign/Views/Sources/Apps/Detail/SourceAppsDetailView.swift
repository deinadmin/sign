//
//  SourceAppsDetailView.swift
//  Feather
//
//  Created by samsam on 7/25/25.
//

import SwiftUI
import AltSourceKit
import NimbleViews
import Nuke
import NukeUI

// MARK: - SourceAppsDetailView
struct SourceAppsDetailView: View {
	@State private var _isScreenshotPreviewPresented: Bool = false
	@State private var _selectedScreenshotIndex: Int = 0
	
	var source: ASRepository
	var app: ASRepository.App
	
	/// The icon colors the page. It is there from the start, unless the list has not loaded it yet.
	@State private var _icon: UIImage?
	/// The same app in the App Store. It fills in what the source does not say.
	@State private var _store: AppStoreEntry?
	/// The icon and the name are above the visible part, so the title bar shows them.
	@State private var _isHeroHidden = false
	@State private var _width: CGFloat = 0
	@State private var _buttonWidth: CGFloat = 0
	
	init(source: ASRepository, app: ASRepository.App, icon: UIImage? = nil) {
		self.source = source
		self.app = app
		self.__icon = State(initialValue: icon)
	}
	
    var body: some View {
		ScrollView {
			VStack(alignment: .leading, spacing: 14) {
				_hero
				
				if let _store {
					StoreFacts(entry: _store).transition(.opacity)
				}
				
				let screenshotURLs = _screenshotURLs
				if !screenshotURLs.isEmpty {
					_screenshots(screenshotURLs: screenshotURLs)
				}
				
				if let currentVer = app.currentVersion, let whatsNewDesc = _whatsNew {
					_card(.localized("What's New")) {
						AppVersionInfo(
							version: currentVer,
							date: app.currentDate?.date,
							description: whatsNewDesc
						)
						if let versions = app.versions, versions.count > 1 {
							Divider()
							NavigationLink {
								VersionHistoryView(app: app, versions: versions)
									.navigationTitle(.localized("Version History"))
							} label: {
								HStack {
									Text(.localized("Version History"))
									Spacer()
									Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
								}
							}
						}
					}
				}
				
				if let appDesc = _description ?? _store?.description, !appDesc.isEmpty {
					_card(.localized("Description")) {
						ExpandableText(text: appDesc, lineLimit: 5)
					}
				}
				
				_card(.localized("Information")) {
					let rows = _infoRows
					ForEach(rows.indices, id: \.self) { index in
						if index > 0 { Divider() }
						LabeledContent(rows[index].title) {
							Text(rows[index].value).textSelection(.enabled)
						}
					}
				}
				
				if let _store {
					_appStore(_store)
				}
				
				if let permissions = app.appPermissions {
					_permissions(permissions)
				}
			}
			.padding(.horizontal, 16)
			.padding(.bottom, 24)
			.frame(maxWidth: 680)
			.frame(maxWidth: .infinity)
		}
		.coordinateSpace(name: Self._space)
		.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _width = $0 }
		.background { Ambience(image: _icon) }
		.task(id: app.key) {
			let found = await AppStore.shared.entry(for: app)
			guard !Task.isCancelled, found != _store else { return }
			withAnimation(.smooth) { _store = found }
		}
		.navigationBarTitleDisplayMode(.inline)
		.toolbar {
			_barItems
			NBToolbarButton(
				systemImage: "square.and.arrow.up",
				placement: .topBarTrailing
			) {
				let sharedString = """
				\(app.currentName) - \(app.currentVersion ?? "0")
				\(app.currentDescription ?? "")
				---
				\(source.website?.absoluteString ?? source.name ?? "")
				"""
				UIActivityViewController.show(activityItems: [sharedString])
			}
		}
		.pageAccent(_icon.flatMap { Color(icon: $0) })
		.fullScreenCover(isPresented: $_isScreenshotPreviewPresented) {
			ScreenshotPreviewView(
				screenshotURLs: _screenshotURLs,
				initialIndex: _selectedScreenshotIndex
			)
		}
    }
}

// MARK: - SourceAppsDetailView (Extension): Builders
extension SourceAppsDetailView {
	private static let _space = "page"
	
	private var _size: String? { (app.currentAppVersion?.size.map(Int64.init) ?? app.size)?.formattedByteCount }
	
	/// Those of the source show what was changed in the app.
	private var _screenshotURLs: [URL] {
		let isPad = UIDevice.current.userInterfaceIdiom == .pad
		let own = app.currentScreenshots(pad: isPad)
		return own.isEmpty ? _store?.screenshots(pad: isPad) ?? [] : own
	}
	
	private var _description: String? { app.localizedDescription.flatMap { $0.isEmpty ? nil : $0 } }
	
	/// The notes from the App Store only fit if it is the same version.
	private var _whatsNew: String? {
		if let own = app.currentAppVersion?.localizedDescription ?? app.versionDescription, !own.isEmpty { return own }
		return _store?.version == app.currentVersion ? _store?.releaseNotes : nil
	}
	
	/// They always exist, because the title bar does not animate items that come and go.
	@ToolbarContentBuilder
	private var _barItems: some ToolbarContent {
		let title = ToolbarItem(placement: .topBarLeading) {
			BarTitle(
				icon: _icon,
				title: app.currentName,
				detail: [app.currentVersion ?? "", _size ?? ""].dotted,
				// What the buttons for back, get and share leave.
				maxWidth: min(400, max(32, _width - _buttonWidth - 160))
			)
			.appearing(_isHeroHidden)
		}
		let button = ToolbarItem(placement: .topBarTrailing) {
			DownloadButtonView(app: app, place: .bar)
				.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { _buttonWidth = $0 }
				.appearing(_isHeroHidden)
		}
		if #available(iOS 26.0, *) {
			title.sharedBackgroundVisibility(.hidden)
			button.sharedBackgroundVisibility(.hidden)
		} else {
			title
			button
		}
	}
	
	private var _hero: some View {
		VStack(spacing: 4) {
			// LazyImage is empty at first, even if the image is cached.
			LazyImage(url: _icon == nil ? app.iconURL ?? _store?.iconURL : nil) { _ in
				if let _icon {
					Image(uiImage: _icon).appIconStyle(size: 104)
				} else {
					Image("App_Unknown").appIconStyle(size: 104)
				}
			}
			.onCompletion { result in
				guard let image = try? result.get().image else { return }
				withAnimation(.smooth) { _icon = image }
			}
			.padding(.bottom, 12)
			
			Text(app.currentName)
				.font(.title.weight(.semibold))
				.multilineTextAlignment(.center)
				.onGeometryChange(for: Bool.self) { $0.frame(in: .named(Self._space)).maxY < 0 } action: { _isHeroHidden = $0 }
			if let subtitle = _store?.subtitle(for: app.name) ?? app.subtitle ?? app.developer ?? _store?.developer {
				Text(subtitle)
					.foregroundStyle(.secondary)
					.multilineTextAlignment(.center)
			}
			
			DownloadActionsView(app: app)
				.padding(.top, 16)
		}
		.frame(maxWidth: .infinity)
		.padding(.top, 8)
		.padding(.bottom, 14)
	}
	
	private var _infoRows: [(title: String, value: String)] {
		var rows: [(title: String, value: String)] = []
		func add(_ title: String, _ value: String?) {
			if let value, !value.isEmpty { rows.append((title, value)) }
		}
		add(.localized("Source"), source.name)
		add(.localized("Developer"), app.developer ?? _store?.developer)
		add(.localized("Version"), app.currentVersion)
		add(.localized("Size"), _size)
		add(.localized("Category"), app.category?.capitalized ?? _store?.category)
		add(.localized("Compatibility"), app.currentAppVersion?.minOSVersion.map { .localized("iOS %@ or later", arguments: $0.description) })
		add(.localized("Updated"), app.currentDate?.date.formatted(date: .abbreviated, time: .omitted))
		add(.localized("Bundle ID"), app.id)
		return rows
	}
	
	/// What Apple says about the original app. The one from the source can be older or changed.
	private func _appStore(_ entry: AppStoreEntry) -> some View {
		_card(.localized("In the App Store")) {
			// Otherwise it is already in the card for the description.
			if _description != nil, let text = entry.description, !text.isEmpty {
				ExpandableText(text: text, lineLimit: 5)
				Divider()
			}
			let rows: [(title: String, value: String?)] = [
				(.localized("Name"), entry.name),
				(.localized("Developer"), entry.developer),
				(.localized("Version"), entry.version),
				(.localized("Updated"), entry.updatedDate?.formatted(date: .abbreviated, time: .omitted)),
				(.localized("Price"), entry.price),
				(.localized("Compatibility"), entry.minimumOS.map { .localized("iOS %@ or later", arguments: $0) })
			]
			ForEach(rows.indices, id: \.self) { index in
				if let value = rows[index].value {
					LabeledContent(rows[index].title) {
						Text(value).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
					}
					Divider()
				}
			}
			if let url = entry.pageURL {
				Link(destination: url) {
					Label(.localized("View in App Store"), systemImage: "arrow.up.forward.app")
						.frame(maxWidth: .infinity, alignment: .leading)
						.contentShape(Rectangle())
				}
			}
		}
		.transition(.opacity)
	}
	
	private func _card<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
		VStack(alignment: .leading, spacing: 8) {
			Text(title).font(.headline)
			VStack(alignment: .leading, spacing: 11, content: content).surface()
		}
		.padding(.top, 6)
	}
	
	@ViewBuilder
	private func _permissions(_ permissions: ASRepository.AppPermissions) -> some View {
		let entitlements = permissions.entitlements ?? []
		let privacy = permissions.privacy ?? []
		if !entitlements.isEmpty || !privacy.isEmpty {
			_card(.localized("Permissions")) {
				ForEach(privacy, id: \.self) { item in
					NBTitleWithSubtitleView(title: item.name, subtitle: item.usageDescription)
				}
				if !entitlements.isEmpty {
					NBTitleWithSubtitleView(
						title: .localized("Entitlements"),
						subtitle: entitlements.map(\.name).joined(separator: "\n")
					)
				}
			}
		}
	}
	
	@ViewBuilder
	private func _screenshots(screenshotURLs: [URL]) -> some View {
		ScrollView(.horizontal, showsIndicators: false) {
			HStack(spacing: 12) {
				ForEach(screenshotURLs.indices, id: \.self) { index in
					let url = screenshotURLs[index]
					LazyImage(url: url) { state in
						if let image = state.image ?? ImagePipeline.shared.cache[url].map({ Image(uiImage: $0.image) }) {
							image
								.resizable()
								.aspectRatio(contentMode: .fit)
								.clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
								.overlay {
									RoundedRectangle(cornerRadius: 16, style: .continuous)
										.strokeBorder(.primary.opacity(0.1), lineWidth: 0.5)
								}
								.frame(
									maxWidth: 340,
									maxHeight: 400
								)
								.onTapGesture {
									_selectedScreenshotIndex = index
									_isScreenshotPreviewPresented = true
								}
						} else if state.error == nil {
							// Keeps the space, so that the page below does not jump.
							RoundedRectangle(cornerRadius: 16, style: .continuous)
								.fill(.primary.opacity(0.06))
								.frame(width: 185, height: 400)
						}
					}
				}
			}
			.padding(.horizontal)
			.compatScrollTargetLayout()
		}
		.compatScrollTargetBehavior()
		.padding(.horizontal, -16)
	}
}
