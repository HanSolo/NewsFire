//
//  DesignViews.swift
//  NewsFire
//
//  Shared visual building blocks: site icons, thumbnails, count badges.
//

import SwiftUI
import AppKit

/// Remote thumbnail with a soft placeholder. Shows nothing at all if the image can't be loaded.
struct RemoteImage: View {
    let url       : URL
    let width     : CGFloat
    let height    : CGFloat
    var cornerRadius : CGFloat = 10

    @State private var image  : NSImage?
    @State private var failed : Bool = false

    var body: some View {
        if !failed {
            ZStack {
                Rectangle().fill(.quaternary)
                if let image {
                    Image(nsImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: width, height: height)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(.primary.opacity(0.08))
            }
            .task(id: url) {
                let pixels: Int = Int(max(width, height) * 2)
                if let hit = ImageCache.cached(url, maxPixel: pixels) {
                    image = hit
                    return
                }
                if let loaded = await ImageCache.load(url, maxPixel: pixels) {
                    image = loaded.image
                } else {
                    failed = true
                }
            }
        }
    }
}

/// The site's own icon, or a colored letter tile while there is none.
struct FeedIcon: View {
    let feed : Feed
    var size : CGFloat = 18

    @State private var image: NSImage?

    private var site: URL { feed.siteURL ?? feed.feedURL }

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle().fill(tileColor.gradient)
                Text(letter)
                    .font(.system(size: size * 0.55, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
        .task(id: site) {
            let pixels: Int = Int(size * 3)
            if let hit = ImageCache.cached(site, maxPixel: pixels) {
                image = hit
                return
            }
            if let loaded = await FaviconStore.icon(for: site, maxPixel: pixels) {
                image = loaded.image
            }
        }
    }

    private var letter: String {
        feed.title.first(where: { $0.isLetter || $0.isNumber }).map { String($0).uppercased() } ?? "•"
    }

    /// Stable color per feed title.
    private var tileColor: Color {
        var hash: UInt64 = 5381
        for scalar in feed.title.unicodeScalars { hash = (hash &* 33) &+ UInt64(scalar.value) }
        return Color(hue: Double(hash % 360) / 360, saturation: 0.55, brightness: 0.78)
    }
}

/// Unread counter used in the sidebar.
struct CountBadge: View {
    let count: Int

    var body: some View {
        if count > 0 {
            Text(count, format: .number)
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(.quaternary, in: Capsule())
                .accessibilityLabel("\(count) unread")
        }
    }
}
