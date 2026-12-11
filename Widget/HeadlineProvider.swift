//
//  HeadlineProvider.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import WidgetKit

struct HeadlineProvider: TimelineProvider {

    // This is the missing piece — tells the protocol which entry type to use.
    typealias Entry = HeadlineEntry

    func placeholder(in context: Context) -> HeadlineEntry {
        HeadlineEntry(date: .now, articles: [
            WidgetArticle(id: "1", title: "Loading your headlines", feedTitle: "NewsFire", linkString: nil),
            WidgetArticle(id: "2", title: "Loading your headlines", feedTitle: "NewsFire", linkString: nil)
        ])
    }

    func getSnapshot(in context: Context,
                     completion: @escaping (HeadlineEntry) -> Void) {
        if context.isPreview {
            // Widget gallery: show what the widget looks like with content.
            completion(HeadlineEntry(date: .now, articles: [
                WidgetArticle(id: "a", title: "Your newest unread headline appears here", feedTitle: "Example Feed", linkString: nil),
                WidgetArticle(id: "b", title: "Each headline links to the article", feedTitle: "Another Feed", linkString: nil),
                WidgetArticle(id: "c", title: "Pick a size for more headlines", feedTitle: "NewsFire", linkString: nil),
                WidgetArticle(id: "d", title: "Updated every 15 minutes", feedTitle: "NewsFire", linkString: nil)
            ]))
        } else {
            completion(makeEntry())
        }
    }

    func getTimeline(in context: Context,
                     completion: @escaping (Timeline<HeadlineEntry>) -> Void) {
        let entry: HeadlineEntry = makeEntry()
        let nextRefresh: Date = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func makeEntry() -> HeadlineEntry {
        switch WidgetSnapshotStore.status {
        case .noContainer:
            return HeadlineEntry(date: .now, articles: [],
                                 note: "The widget can't reach NewsFire's shared storage (App Groups).")
        case .noFile:
            return HeadlineEntry(date: .now, articles: [],
                                 note: "Open NewsFire once to load your headlines.")
        case .ready:
            guard let snapshot = WidgetSnapshotStore.load() else {
                return HeadlineEntry(date: .now, articles: [],
                                     note: "The widget found NewsFire's data file but couldn't read it.")
            }
            return HeadlineEntry(
                date: snapshot.generatedAt,
                articles: Array(snapshot.articles.prefix(10)),
                note: snapshot.articles.isEmpty ? "NewsFire saved 0 unread articles at \(snapshot.generatedAt.formatted(date: .omitted, time: .shortened))." : nil)
        }
    }
}
