// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI

/// A channel's logo in a disc, ringed by how much of its programme has aired.
struct IOSChannelRing: View {
    let station: Station
    /// Nil when the guide says nothing: the ring stays grey.
    let progress: Double?
    let size: CGFloat

    private var lineWidth: CGFloat { size * 0.06 }

    var body: some View {
        ZStack {
            Circle().fill(AppTheme.background)
            IOSStationLogo(station: station, side: size)
                .clipShape(.circle)
                .padding(lineWidth)
            Circle().inset(by: lineWidth / 2).stroke(AppTheme.progressTrack, lineWidth: lineWidth)
            Circle().inset(by: lineWidth / 2).trim(from: 0, to: progress ?? 0)
                .stroke(AppTheme.progress, lineWidth: lineWidth)
                .rotationEffect(.degrees(-90))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// A station's logo on the shade it reads best on; its name when no logo loads.
private struct IOSStationLogo: View {
    let station: Station
    let side: CGFloat
    @State private var logo: Logo?

    private final class Logo {
        let image: UIImage
        let backdrop: LogoBackdrop
        init(image: UIImage, backdrop: LogoBackdrop) { (self.image, self.backdrop) = (image, backdrop) }
    }

    /// Ready to draw, so a row scrolled back into sight shows its logo at once.
    private static let ready = NSCache<NSArray, Logo>()

    init(station: Station, side: CGFloat) {
        self.station = station
        self.side = side
        _logo = State(initialValue: Self.ready.object(forKey: station.logos as NSArray))
    }

    var body: some View {
        ZStack {
            (logo?.backdrop == .dark ? AppTheme.surface : AppTheme.text)
            if let logo {
                Image(uiImage: logo.image).resizable().scaledToFit().padding(side * 0.16)
            } else {
                Text(verbatim: station.channel.plainName)
                    .font(.system(size: side * 0.26, weight: .heavy))
                    .foregroundStyle(AppTheme.onProminent)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.4)
                    .padding(side * 0.1)
            }
        }
        .task(id: station.logos) { await load() }
    }

    /// The first logo that loads, among the few its copies come with.
    private func load() async {
        logo = Self.ready.object(forKey: station.logos as NSArray)
        guard logo == nil else { return }
        for url in station.logos.prefix(3) {
            // Rows of several sizes share one picture, sharp in the largest.
            if let image = await IOSArtworkCache.shared.image(for: url, maxPixelSize: 256) {
                let backdrop = await Self.backdrop(of: image)
                guard !Task.isCancelled else { return }
                let loaded = Logo(image: image, backdrop: backdrop)
                Self.ready.setObject(loaded, forKey: station.logos as NSArray)
                logo = loaded
                return
            }
            if Task.isCancelled { return }
        }
    }

    @concurrent private static func backdrop(of image: UIImage) async -> LogoBackdrop {
        image.cgImage.map(LogoBackdrop.init) ?? .dark
    }
}
