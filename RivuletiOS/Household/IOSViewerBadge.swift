// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI

/// A person's photo, else their server user's picture, else their initial in a color of their own.
struct IOSViewerBadge: View {
    let viewer: Viewer
    var size: CGFloat = 32
    private static let colors: [Color] = [.blue, .orange, .green, .pink, .purple, .teal, .red, .indigo]

    var body: some View {
        Group {
            if let photo = viewer.photo.flatMap(UIImage.init) {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                IOSShellArtwork(url: ServerUserProfiles.pictureURL(of: viewer)) { initial }
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    private var initial: some View {
        Text(verbatim: viewer.name.prefix(1).uppercased())
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Self.colors[viewer.colorSeed % Self.colors.count].gradient)
    }
}

extension Viewer {
    /// The chosen picture, cut square and small enough to travel with the people through iCloud.
    static func photo(from data: Data) -> Data? {
        guard let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 else { return nil }
        let side: CGFloat = 192, scale = side / min(image.size.width, image.size.height)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).jpegData(withCompressionQuality: 0.6) { _ in
            image.draw(in: CGRect(origin: CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2), size: size))
        }
    }
}
