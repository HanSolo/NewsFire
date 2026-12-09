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
            WidgetArticle(id: "1",
                          title: "Loading your headlines…",
                          feedTitle: "",
                          linkString: nil)
        ])
    }

    func getSnapshot(in context: Context,
                     completion: @escaping (HeadlineEntry) -> Void) {
        completion(makeEntry())
    }

    func getTimeline(in context: Context,
                     completion: @escaping (Timeline<HeadlineEntry>) -> Void) {
        let entry = makeEntry()
        let nextRefresh = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry], policy: .after(nextRefresh)))
    }

    private func makeEntry() -> HeadlineEntry {
        let snapshot = WidgetSnapshotStore.load()
        return HeadlineEntry(
            date: snapshot?.generatedAt ?? .now,
            articles: Array(snapshot?.articles.prefix(10) ?? []))
    }
}


