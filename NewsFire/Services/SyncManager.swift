//
//  SyncManager.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftData
import WidgetKit

@MainActor
final class SyncManager {
    static let shared = SyncManager()

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var inFlight = Set<UUID>()

    private init() {}

    // MARK: Monitoring

    func startMonitoring(feed: Feed, context: ModelContext) {
        tasks[feed.id]?.cancel()
        tasks[feed.id] = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sync(feed: feed, context: context)
                let nanoseconds = UInt64(feed.refreshInterval * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
            }
        }
    }

    func stopMonitoring(feedID: UUID) {
        tasks[feedID]?.cancel()
        tasks[feedID] = nil
    }

    func stopAll() {
        for task in tasks.values { task.cancel() }
        tasks.removeAll()
    }

    func syncAll(feeds: [Feed], context: ModelContext) async {
        await withTaskGroup(of: Void.self) { group in
            for feed in feeds {
                group.addTask {
                    await self.sync(feed: feed, context: context)
                }
            }
        }
        publishSnapshot(context: context)
    }

    // MARK: Single feed sync

    func sync(feed: Feed, context: ModelContext) async {
        guard !inFlight.contains(feed.id) else { return }
        inFlight.insert(feed.id)
        defer { inFlight.remove(feed.id) }

        do {
            let result = try await FeedService.fetch(url: feed.feedURL)

            feed.title    = result.title
            feed.siteURL  = result.siteURL ?? feed.siteURL
            feed.lastSync = .now

            let existing = Set(feed.articles.map { $0.guid })
            var added    = 0

            for parsed in result.articles where !existing.contains(parsed.guid) {
                let article = Article(guid: parsed.guid, title: parsed.title, link: parsed.link, published: parsed.published, summary: parsed.summary, contentHTML: parsed.contentHTML, author: parsed.author)
                article.feed = feed
                context.insert(article)
                added += 1

                if feed.notificationsEnabled {
                    await NotificationManager.shared
                        .notify(article: article, feed: feed)
                }
            }

            if added > 0 {
                try? context.save()
            }
        } catch {
            print("Sync failed for \(feed.title): \(error.localizedDescription)")
        }
    }

    // MARK: Widget snapshot

    func publishSnapshot(context: ModelContext) {
        let descriptor = FetchDescriptor<Article>(
            predicate: #Predicate { !$0.isRead },
            sortBy: [SortDescriptor(\Article.published, order: .reverse)])

        let unread = (try? context.fetch(descriptor)) ?? []

        let snapshot = WidgetSnapshot(
            generatedAt: .now,
            articles: unread.prefix(20).map { article in
                WidgetArticle(id: article.guid, title: article.title, feedTitle: article.feed?.title ?? "", linkString: article.link?.absoluteString)
            })

        WidgetSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: "RSSReaderWidget")
    }
}

