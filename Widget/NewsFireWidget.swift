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
}

struct NewsFireWidget: Widget {
    let kind: String = WidgetSnapshotStore.widgetKind

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: HeadlineProvider()) { entry in
            HeadlineWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Unread Headlines")
        .description("Your latest unread articles.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

struct HeadlineWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: HeadlineEntry

    private var limit: Int {
        switch family {
        case .systemSmall: 3
        case .systemMedium: 5
        default: 10
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if entry.articles.isEmpty {
                Spacer()
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .font(.title2)
                    Text("All caught up")
                        .font(.headline)
                }
                .frame(maxWidth: .infinity)
                Spacer()
            } else {
                ForEach(entry.articles.prefix(limit)) { article in
                    articleRow(article)
                    if article.id != entry.articles.prefix(limit).last?.id {
                        Divider()
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func articleRow(_ article: WidgetArticle) -> some View {
        if let link = article.link {
            Link(destination: link) {
                rowContent(article)
            }
            .buttonStyle(.plain)
        } else {
            rowContent(article)
        }
    }

    private func rowContent(_ article: WidgetArticle) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(article.title)
                .font(.subheadline)
                .fontWeight(.medium)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            if !article.feedTitle.isEmpty {
                Text(article.feedTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
