//
//  Image+appIconStyle.swift
//  Feather
//
//  Created by samara on 11.04.2025.
//

import SwiftUI

extension Image {
    /// An app icon with the iOS shape, a hairline and a soft shadow.
    func appIconStyle(
        size: CGFloat = 48,
        isCircle: Bool = false,
        background: Color = .clear
    ) -> some View {
        let shape = RoundedRectangle(cornerRadius: isCircle ? size / 2 : size * 0.2237, style: .continuous)
        return self.resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: size, height: size)
            .background(background)
            .clipShape(shape)
            .overlay { shape.strokeBorder(.primary.opacity(0.1), lineWidth: 0.5) }
            .shadow(color: .black.opacity(0.16), radius: size * 0.08, y: size * 0.04)
            .accessibilityHidden(true)
    }
}
