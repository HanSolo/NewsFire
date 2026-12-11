//
//  Widget.swift
//  Widget
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import WidgetKit
import SwiftUI

struct HeadlineEntry: TimelineEntry {
    let date: Date
    let articles: [WidgetArticle]
    /// Set when there is something to explain instead of "All caught up".
    var note: String? = nil
}

struct NewsFireWidget: Widget {
    let kind: String = WidgetSnapshotStore.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HeadlineProvider()) { entry in
            HeadlineWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackdrop() }
        }
        .configurationDisplayName("Unread Headlines")
        .description("Your latest unread articles.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

/// Same look as the app icon: deep navy with a warm glow at the bottom.
/// Plain linear gradients only; they render reliably in every widget mode.
struct WidgetBackdrop: View {
    var body: some View {
        LinearGradient(stops: [
            .init(color: Color(red: 38/255, green: 43/255, blue: 82/255), location: 0),
            .init(color: Color(red: 12/255, green: 15/255, blue: 36/255), location: 0.65),
            .init(color: Color(red: 120/255, green: 40/255, blue: 30/255), location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }
}

struct HeadlineWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HeadlineEntry

    private var limit: Int {
        switch family {
        case .systemSmall  : 2
        case .systemMedium : 4
        default            : 9
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header

            if entry.articles.isEmpty {
                Spacer(minLength: 0)
                VStack(spacing: 6) {
                    Image(systemName: entry.note == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .font(.title2)
                        .foregroundStyle(Color(red: 255/255, green: 181/255, blue: 46/255))
                    Text(entry.note ?? "All caught up")
                        .font(entry.note == nil ? .headline : .caption)
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                Spacer(minLength: 0)
            } else {
                ForEach(entry.articles.prefix(limit)) { article in
                    articleRow(article)
                }
            }
            Spacer(minLength: 0)

        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            WidgetIconTile(size: 20)
            Text("NewsFire")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
            Spacer(minLength: 0)
            if !entry.articles.isEmpty {
                Text("\(entry.articles.count)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.16), in: Capsule())
            }
        }
    }

    @ViewBuilder
    private func articleRow(_ article: WidgetArticle) -> some View {
        if let link = article.appURL {
            Link(destination: link) {
                rowContent(article)
            }
            .buttonStyle(.plain)
        } else {
            rowContent(article)
        }
    }

    private func rowContent(_ article: WidgetArticle) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Capsule()
                .fill(LinearGradient(colors: [
                    Color(red: 255/255, green: 122/255, blue: 26/255),
                    Color(red: 212/255, green: 20/255, blue: 90/255)
                ], startPoint: .top, endPoint: .bottom))
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 2) {
                Text(article.title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if !article.feedTitle.isEmpty {
                    Text(article.feedTitle)
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - App icon, drawn in SwiftUI
//
// Lives in this file so the widget target always compiles it. The names differ from the
// app's copies (NewsFire/Design/FlameMark.swift) on purpose, so both can coexist.

/// Outer flame, in the icon's 1024 x 1024 coordinate space.
struct WidgetFlameOuterShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s: CGFloat = min(rect.width, rect.height) / 1024
        let dx: CGFloat = rect.midX - 512 * s, dy: CGFloat = rect.midY - 512 * s
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: dx + x * s, y: dy + y * s) }
        var p: Path = Path()
        p.move(to: P(520, 120))
        p.addCurve(to: P(744, 492), control1: P(548, 250), control2: P(700, 322))
        p.addCurve(to: P(512, 884), control1: P(786, 652), control2: P(700, 848))
        p.addCurve(to: P(280, 492), control1: P(324, 848), control2: P(238, 652))
        p.addCurve(to: P(380, 270), control1: P(304, 400), control2: P(358, 360))
        p.addCurve(to: P(452, 412), control1: P(430, 306), control2: P(452, 360))
        p.addCurve(to: P(520, 120), control1: P(508, 356), control2: P(536, 246))
        p.closeSubpath()
        return p
    }
}

/// Inner (yellow) flame.
struct WidgetFlameInnerShape: Shape {
    func path(in rect: CGRect) -> Path {
        let s: CGFloat = min(rect.width, rect.height) / 1024
        let dx: CGFloat = rect.midX - 512 * s, dy: CGFloat = rect.midY - 512 * s
        func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: dx + x * s, y: dy + y * s) }
        var p: Path = Path()
        p.move(to: P(512, 428))
        p.addCurve(to: P(636, 664), control1: P(534, 508), control2: P(626, 548))
        p.addCurve(to: P(512, 838), control1: P(644, 760), control2: P(586, 826))
        p.addCurve(to: P(388, 664), control1: P(438, 826), control2: P(380, 760))
        p.addCurve(to: P(512, 428), control1: P(398, 584), control2: P(484, 536))
        p.closeSubpath()
        return p
    }
}

/// Just the flame, no background. Fills a square; the flame itself is about 54 % wide and 75 % tall.
struct WidgetFlameMark: View {
    var body: some View {
        ZStack {
            WidgetFlameOuterShape()
                .fill(LinearGradient(stops: [
                    .init(color: Color(red: 255/255, green: 122/255, blue: 26/255), location: 0),
                    .init(color: Color(red: 255/255, green: 74/255,  blue: 43/255), location: 0.55),
                    .init(color: Color(red: 212/255, green: 20/255,  blue: 90/255), location: 1)
                ], startPoint: UnitPoint(x: 0.5, y: 120.0/1024), endPoint: UnitPoint(x: 0.5, y: 884.0/1024)))
            WidgetFlameInnerShape()
                .fill(LinearGradient(colors: [
                    Color(red: 255/255, green: 242/255, blue: 168/255),
                    Color(red: 255/255, green: 181/255, blue: 46/255)
                ], startPoint: UnitPoint(x: 0.5, y: 428.0/1024), endPoint: UnitPoint(x: 0.5, y: 838.0/1024)))
        }
    }
}

/// The app icon redrawn in SwiftUI: dark rounded tile, warm glow, flame.
struct WidgetIconTile: View {
    var size: CGFloat = 28

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.2237, style: .continuous)
                .fill(LinearGradient(colors: [
                    Color(red: 52/255, green: 58/255, blue: 104/255),
                    Color(red: 12/255, green: 15/255, blue: 36/255)
                ], startPoint: .top, endPoint: .bottom))
            WidgetFlameMark()
                .padding(size * 0.02)
        }
        .frame(width: size, height: size)
    }
}
