//
//  Widget.swift
//  Widget
//
//  Created by Gerrit Grunwald on 09.12.26.
//
//  Three widgets: "Unread" (all unread articles, or one group, topic or saved search; the user picks),
//  "Counters" (groups, topics, searches or feeds with their unread numbers) and "Top Stories".
//  Both the app and the widget extension compile this file and HeadlineProvider.swift.
//

import Foundation
import WidgetKit
import SwiftUI
import AppIntents

// MARK: - Widgets

struct NewsFireWidget: Widget {
    let kind: String = WidgetSnapshotStore.sourceKind

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: SourceWidgetIntent.self, provider: SourceProvider()) { (entry: SourceEntry) in
            SourceWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackdrop() }
        }
        .configurationDisplayName("Unread")
        .description("Unread articles from everything, or from one group, topic or saved search.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NewsFireCountsWidget: Widget {
    let kind: String = WidgetSnapshotStore.countsKind

    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: kind, intent: CountsWidgetIntent.self, provider: CountsProvider()) { (entry: CountsEntry) in
            CountsWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackdrop() }
        }
        .configurationDisplayName("Counters")
        .description("How many unread articles each group, topic, saved search or feed has.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct NewsFireStoriesWidget: Widget {
    let kind: String = WidgetSnapshotStore.storiesKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: StoriesProvider()) { (entry: StoriesEntry) in
            StoriesWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackdrop() }
        }
        .configurationDisplayName("Top Stories")
        .description("The stories that the most sources are reporting on right now.")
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

// MARK: - Entries

struct SourceEntry: TimelineEntry {
    let date    : Date
    let section : WidgetSection?
    /// Set when there is something to explain instead of the articles.
    var note    : String? = nil
}

struct CountsEntry: TimelineEntry {
    let date  : Date
    let title : String
    let rows  : [WidgetCount]
    let total : Int
    var note  : String? = nil
}

struct StoriesEntry: TimelineEntry {
    let date    : Date
    let stories : [WidgetStory]
    var note    : String? = nil
}

// MARK: - Shared pieces

private let widgetAccent: Color = Color(red: 255/255, green: 181/255, blue: 46/255)

struct WidgetCountPill: View {
    let count: Int

    var body: some View {
        Text("\(count)")
            .font(.caption2.weight(.semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Color.white.opacity(0.16), in: Capsule())
    }
}

struct WidgetHeader: View {
    let title : String
    let count : Int

    var body: some View {
        HStack(spacing: 6) {
            WidgetIconTile(size: 20)
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
            if count > 0 { WidgetCountPill(count: count) }
        }
    }
}

struct WidgetEmptyState: View {
    let note: String?
    var message: String = "All caught up"

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: note == nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.title2)
                .foregroundStyle(widgetAccent)
            Text(note ?? message)
                .font(note == nil ? .headline : .caption)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A headline with the flame-coloured bar; a tap opens the article in NewsFire.
struct WidgetHeadlineRow: View {
    let article   : WidgetArticle
    var lineLimit : Int = 2

    var body: some View {
        if let link = article.appURL {
            Link(destination: link) { content }
                .buttonStyle(.plain)
        } else {
            content
        }
    }

    private var content: some View {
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
                    .lineLimit(lineLimit)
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

// MARK: - Unread widget

struct SourceWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: SourceEntry

    var body: some View {
        if let section = entry.section {
            content(section)
                .widgetURL(section.appURL)
        } else {
            WidgetEmptyState(note: entry.note)
        }
    }

    @ViewBuilder
    private func content(_ section: WidgetSection) -> some View {
        switch family {
            case .systemSmall  : small(section)
            case .systemMedium : medium(section)
            default            : large(section)
        }
    }

    private func bigNumber(_ section: WidgetSection) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text("\(section.unread)")
                .font(.system(size: 40, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .minimumScaleFactor(0.5)
                .lineLimit(1)
            Text("unread")
                .font(.caption)
                .foregroundStyle(.white.opacity(0.7))
        }
    }

    private func title(_ section: WidgetSection) -> some View {
        HStack(spacing: 6) {
            WidgetIconTile(size: 18)
            Text(section.name)
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }

    private func small(_ section: WidgetSection) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            title(section)
            if section.unread == 0 {
                WidgetEmptyState(note: nil)
            } else {
                bigNumber(section)
                if let first = section.articles.first {
                    WidgetHeadlineRow(article: first, lineLimit: 3)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func medium(_ section: WidgetSection) -> some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                title(section)
                if section.unread > 0 { bigNumber(section) }
                Spacer(minLength: 0)
            }
            .frame(width: 118, alignment: .leading)

            if section.unread == 0 {
                WidgetEmptyState(note: nil)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(section.articles.prefix(3))) { (article: WidgetArticle) in
                        WidgetHeadlineRow(article: article, lineLimit: 2)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func large(_ section: WidgetSection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: section.name, count: section.unread)
            if section.unread == 0 {
                WidgetEmptyState(note: nil)
            } else {
                ForEach(Array(section.articles.prefix(7))) { (article: WidgetArticle) in
                    WidgetHeadlineRow(article: article, lineLimit: 2)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Counters widget

struct CountsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CountsEntry

    private var limit: Int {
        switch family {
            case .systemSmall  : 4
            case .systemMedium : 6
            default            : 12
        }
    }

    private var nameFont: Font {
        family == .systemLarge ? Font.subheadline.weight(.semibold) : Font.caption.weight(.semibold)
    }

    private var columns: [GridItem] {
        if family == .systemSmall { return [GridItem(.flexible())] }
        return [GridItem(.flexible(), spacing: 16, alignment: .leading), GridItem(.flexible(), alignment: .leading)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: entry.title, count: entry.total)

            if entry.rows.isEmpty {
                WidgetEmptyState(note: entry.note)
            } else {
                LazyVGrid(columns: columns, alignment: .leading, spacing: family == .systemLarge ? 12 : 8) {
                    ForEach(Array(entry.rows.prefix(limit))) { (row: WidgetCount) in
                        countRow(row)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(WidgetLink.show(kind: "unread", id: nil))
    }

    @ViewBuilder
    private func countRow(_ row: WidgetCount) -> some View {
        if let url = row.appURL {
            Link(destination: url) { countLabel(row) }
                .buttonStyle(.plain)
        } else {
            countLabel(row)
        }
    }

    private func countLabel(_ row: WidgetCount) -> some View {
        HStack(spacing: 6) {
            Text(row.name)
                .font(nameFont)
                .foregroundStyle(.white)
                .lineLimit(1)
            Spacer(minLength: 4)
            WidgetCountPill(count: row.unread)
        }
    }
}

// MARK: - Top Stories widget

struct StoriesWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: StoriesEntry

    private var limit: Int {
        switch family {
            case .systemSmall  : 2
            case .systemMedium : 3
            default            : 6
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: "Top Stories", count: 0)

            if entry.stories.isEmpty {
                WidgetEmptyState(note: entry.note, message: "No big story right now")
            } else {
                ForEach(Array(entry.stories.prefix(limit))) { (story: WidgetStory) in
                    storyRow(story)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func storyRow(_ story: WidgetStory) -> some View {
        if let url = story.appURL {
            Link(destination: url) { storyLabel(story) }
                .buttonStyle(.plain)
        } else {
            storyLabel(story)
        }
    }

    private func storyLabel(_ story: WidgetStory) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Capsule()
                .fill(LinearGradient(colors: [
                    Color(red: 255/255, green: 122/255, blue: 26/255),
                    Color(red: 212/255, green: 20/255, blue: 90/255)
                ], startPoint: .top, endPoint: .bottom))
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 2) {
                Text(story.title)
                    .font(.subheadline)
                    .fontWeight(.semibold)
                    .foregroundStyle(.white)
                    .lineLimit(family == .systemSmall ? 3 : 2)
                    .multilineTextAlignment(.leading)

                Text(detail(story))
                    .font(.caption2)
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func detail(_ story: WidgetStory) -> String {
        let sources: String = story.sourceCount == 1 ? "1 source" : "\(story.sourceCount) sources"
        return "\(sources) · \(story.articleCount) articles"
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
