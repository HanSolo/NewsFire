//
//  WidgetStories.swift
//  NewsFire
//
//  Finds the biggest stories among the unread articles for the "Top Stories" widget. The grouping
//  is the same as in the digest (duplicates folded, similar articles clustered by words), but it
//  runs in the background and at most every ten minutes, because the widget data is rewritten
//  after every sync and every article that is opened.
//

import Foundation
import SwiftData

nonisolated enum WidgetStoryBuilder {
    /// How many stories the widget file keeps.
    static let maxStories: Int = 8

    @concurrent
    static func build(items: [DigestItem]) async -> [WidgetStory] {
        let result: DigestStoryResult = DigestStories.build(items: items, decided: [:])
        var stories: [WidgetStory] = []
        for story in result.stories.prefix(maxStories) {
            stories.append(WidgetStory(id: story.lead.id.uuidString, title: story.lead.title, feedTitle: story.lead.feedTitle,
                                       articleCount: story.items.count, sourceCount: story.sourceCount))
        }
        return stories
    }
}

@MainActor
final class WidgetStories {
    static let shared: WidgetStories = WidgetStories()

    /// The stories of the last calculation. At start these are the ones in the widget file, so
    /// the widget doesn't go empty until the first calculation is finished.
    private(set) var stories: [WidgetStory] = WidgetSnapshotStore.load()?.stories ?? []

    private static let interval  : TimeInterval = 10 * 60
    private static let maxAge    : TimeInterval = 3 * 24 * 3600
    private static let maxInputs : Int          = 600

    private var lastRun : Date = .distantPast
    private var running : Bool = false

    private init() {}

    /// Starts a calculation unless one ran lately. `unread` must be sorted newest first.
    func refreshIfNeeded(unread: [Article], context: ModelContext) {
        guard !running, Date().timeIntervalSince(lastRun) >= Self.interval else { return }
        running = true
        lastRun = .now

        let oldest: Date = Date().addingTimeInterval(-Self.maxAge)
        var items: [DigestItem] = []
        for article in unread {
            guard let feed = article.feed else { continue }
            if let published = article.published, published < oldest { continue }
            items.append(DigestItem(id: article.id, title: article.title, feedID: feed.id, feedTitle: feed.title,
                                    published: article.published,
                                    snippet: HTMLText.plain(article.summary ?? "", limit: 140),
                                    link: article.link))
            if items.count >= Self.maxInputs { break }
        }

        Task { @MainActor in
            let built: [WidgetStory] = await WidgetStoryBuilder.build(items: items)
            self.stories = built
            self.running = false
            // Write the file again, now with the new stories. The ten-minute rule stops this from repeating.
            SyncManager.shared.publishSnapshot(context: context)
        }
    }
}
