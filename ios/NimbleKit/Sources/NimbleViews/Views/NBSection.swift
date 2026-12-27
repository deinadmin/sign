//
//  SectionProminentHeaderWrapper.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import SwiftUI

public struct NBSection<Content, Footer>: View
where 	Content: View,
		Footer: View
{
	private var _headerText: String
	private var _headerTextSecondary: String?
	private var _systemName: String?
	private var _content: Content
	private var _footer: Footer
	
	public init(_ headerText: String,
		 secondary headerTextSecondary: String? = nil,
			systemName: String? = nil,
		 @ViewBuilder content: () -> Content,
		 @ViewBuilder footer: () -> Footer
	) {
		self._headerText = headerText
		self._headerTextSecondary = headerTextSecondary
		self._systemName = systemName
		self._content = content()
		self._footer = footer()
	}
	
	public init(_ headerText: String,
		 secondary headerTextSecondary: String? = nil,
		 systemName: String? = nil,
		 @ViewBuilder content: () -> Content
	) where Footer == EmptyView {
		self._headerText = headerText
		self._headerTextSecondary = headerTextSecondary
		self._systemName = systemName
		self._content = content()
		self._footer = EmptyView()
	}
	
	public var body: some View {
		Section(
			header:
				HStack(alignment: .firstTextBaseline, spacing: 6) {
					if let _systemName {
						Image(systemName: _systemName).imageScale(.small)
					}
					
					Text(_headerText)
					
					Spacer()
					
					if let _headerTextSecondary {
						Text(_headerTextSecondary)
							.fontWeight(.regular)
							.foregroundStyle(Color.secondary)
							.contentTransition(.numericText())
					}
				}
				.font(.headline)
				.foregroundStyle(Color.primary)
				.textCase(nil)
				.alignedWithCard()
			,
			footer: _footer
		) {
			_content
		}
	}
}

private extension View {
	/// Starts the header where the card and the title of the page start. By default iOS moves it in as far as the rows.
	@ViewBuilder
	func alignedWithCard() -> some View {
		if #available(iOS 26.0, *) {
			listRowInsets(.horizontal, 0)
		} else {
			self
		}
	}
}
