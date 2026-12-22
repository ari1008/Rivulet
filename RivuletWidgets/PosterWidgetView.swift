// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2026 Bain Gurley

import SwiftUI
import WidgetKit

/// Posters under a heading; the small size is one poster, edge to edge.
struct PosterWidgetView: View {
    let heading: LocalizedStringKey
    let empty: LocalizedStringKey
    let entry: PosterEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        if let first = entry.titles.first {
            if family == .systemSmall { single(first) } else { grid }
        } else {
            VStack(spacing: 6) {
                Image(systemName: "film.stack").font(.title2)
                Text(empty).font(.footnote).multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
            .containerBackground(.fill.tertiary, for: .widget)
        }
    }

    private func single(_ title: WidgetSnapshot.Title) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Spacer()
            Text(heading).font(.caption2.weight(.semibold)).opacity(0.8)
            Text(verbatim: title.name).font(.footnote.bold()).lineLimit(2)
            if let detail = title.detail { Text(verbatim: detail).font(.caption2).opacity(0.8) }
            if let progress = title.progress { WatchedBar(progress: progress) }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(title.link)
        .containerBackground(for: .widget) {
            PosterImage(title: title)
                .overlay { LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom) }
        }
    }

    private var grid: some View {
        let rows = family == .systemLarge ? 2 : 1
        return VStack(alignment: .leading, spacing: 8) {
            Text(heading).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(0..<rows, id: \.self) { row in
                HStack(alignment: .top, spacing: 8) {
                    ForEach(0..<4, id: \.self) { column in
                        let index = row * 4 + column
                        if entry.titles.indices.contains(index) { tile(entry.titles[index]) } else { Color.clear }
                    }
                }
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder private func tile(_ title: WidgetSnapshot.Title) -> some View {
        let tile = VStack(alignment: .leading, spacing: 3) {
            PosterImage(title: title)
                .overlay(alignment: .bottom) {
                    if let progress = title.progress { WatchedBar(progress: progress).padding(4) }
                }
                .clipShape(.rect(cornerRadius: 8, style: .continuous))
            Text(verbatim: title.name).font(.caption2).lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([title.name, title.detail].compactMap { $0 }.joined(separator: ", "))
        if let link = title.link { Link(destination: link) { tile } } else { tile }
    }
}

/// The poster the app copied, or the title's name on a plain tile.
private struct PosterImage: View {
    let title: WidgetSnapshot.Title

    private var image: UIImage? {
        guard let name = title.poster, let store = WidgetStore() else { return nil }
        return UIImage(contentsOfFile: store.posterURL(name).path)
    }

    var body: some View {
        Color.clear
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().widgetAccentedRenderingMode(.fullColor).scaledToFill()
                } else {
                    Rectangle().fill(.quaternary).overlay { Image(systemName: "film").foregroundStyle(.secondary) }
                }
            }
            .clipped()
    }
}

private struct WatchedBar: View {
    let progress: Double

    var body: some View {
        Capsule().fill(.white.opacity(0.35)).frame(height: 3)
            .overlay {
                GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * min(max(progress, 0), 1)) }
            }
    }
}
