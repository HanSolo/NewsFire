//
//  SyncManager.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import AppKit
import Foundation
import SwiftData
import WidgetKit

@MainActor
final class SyncManager {
    static let shared: SyncManager = SyncManager()

    /// Newest articles kept per feed. Older articles are pruned, but only if
    /// they are read and not marked as favorite.
    private static let maxArticlesPerFeed: Int = 500
    /// A burst of new articles must not turn into a wall of notifications.
    private static let maxNotificationsPerSync: Int = 5
    /// How many feeds are fetched at the same time during "Sync all".
    private static let syncBatchSize: Int = 8
    /// Spreads out the first sync of many feeds at app launch.
    private static let staggerStep             : TimeInterval = 0.25
    private static let maxStagger              : TimeInterval = 30

    private var tasks: [UUID: Task<Void, Never>] = [:]
    private var inFlight: Set<UUID> = Set<UUID>()

    private init() {}

    // MARK: Monitoring

    func startMonitoring(feed: Feed, context: ModelContext, initialDelay: TimeInterval = 0) {
        tasks[feed.id]?.cancel()
        tasks[feed.id] = Task { [weak self] in
            if initialDelay > 0 {
                try? await Task.sleep(nanoseconds: UInt64(initialDelay * 1_000_000_000))
            }
            while !Task.isCancelled {
                // Background refreshes pause while offline; they resume on reconnect.
                if NetworkMonitor.shared.isOnline {
                    await self?.sync(feed: feed, context: context)
                }
                let nanoseconds: UInt64 = UInt64(max(feed.refreshInterval, 60) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanoseconds)
            }
        }
    }

    /// Makes the set of monitoring tasks match the given feeds. Feeds that are
    /// already monitored are left alone, so adding one feed does not re-sync all others.
    func reconcile(feeds: [Feed], context: ModelContext) {
        let ids: Set<UUID> = Set(feeds.map(\.id))

        for id in Array(tasks.keys) where !ids.contains(id) {
            stopMonitoring(feedID: id)
        }

        for (index, feed) in feeds.enumerated() where tasks[feed.id] == nil {
            let delay: Double = min(Double(index) * Self.staggerStep, Self.maxStagger)
            startMonitoring(feed: feed, context: context, initialDelay: delay)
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
        var start: Int = 0
        while start < feeds.count {
            let batch: ArraySlice<Feed> = feeds[start..<min(start + Self.syncBatchSize, feeds.count)]
            await withTaskGroup(of: Void.self) { group in
                for feed in batch {
                    group.addTask {
                        await self.sync(feed: feed, context: context)
                    }
                }
            }
            start += Self.syncBatchSize
        }
        publishSnapshot(context: context)
    }

    // MARK: Single feed sync

    func sync(feed: Feed, context: ModelContext) async {
        guard !inFlight.contains(feed.id) else { return }
        inFlight.insert(feed.id)
        defer { inFlight.remove(feed.id) }
        let feedID: UUID = feed.id

        // The very first sync of a feed must not notify: every item looks "new".
        let isFirstSync: Bool = feed.lastSync == nil
        // Only ask for "304 Not Modified" if we actually hold articles for this feed.
        let conditional: Bool = !isFirstSync && !feed.articles.isEmpty

        do {
            let result: ParsedFeed? = try await FeedService.fetchForSync(url: feed.feedURL, conditional: conditional)

            // The feed may have been deleted while the request was in flight.
            guard feed.modelContext != nil else { return }

            feed.lastSync = .now
            SyncIssues.shared.clear(feedID: feedID)

            guard let result else {
                // 304 Not Modified — nothing to do.
                return
            }

            // Keep a title the user chose; only replace placeholders.
            if feed.title.isEmpty
                || feed.title == feed.feedURL.absoluteString
                || feed.title == feed.feedURL.host {
                feed.title = result.title
            }
            feed.siteURL = result.siteURL ?? feed.siteURL

            // Articles stored before the app read pictures and video pages get them now.
            let stored: [String: Article] = Dictionary(feed.articles.map { ($0.guid, $0) }, uniquingKeysWith: { first, _ in first })
            for parsed in result.articles {
                guard let old = stored[parsed.guid] else { continue }
                if old.imageURL    == nil, let image   = parsed.imageURL    { old.imageURL    = image }
                if old.contentHTML == nil, let content = parsed.contentHTML { old.contentHTML = content }
                if old.summary     == nil, let summary = parsed.summary     { old.summary     = summary }
            }

            var known: Set<String> = Set(feed.articles.map { $0.guid })
            var added: Int = 0
            var notified: Int = 0
            var inserted : [Article] = []
            let rules: [Rule] = RuleStore.load()
            var notifyTopics: [FollowedTopic] = []
            for topic in TopicStore.load() where topic.notify { notifyTopics.append(topic) }

            for parsed in result.articles where known.insert(parsed.guid).inserted {
                let article: Article = Article(guid: parsed.guid, title: parsed.title, link: parsed.link, published: parsed.published, summary: parsed.summary, contentHTML: parsed.contentHTML, author: parsed.author, imageURL: parsed.imageURL)
                article.feed = feed
                context.insert(article)
                inserted.append(article)
                added += 1

                // User rules: mute, favorite, silence or force a notification.
                let outcome: RuleOutcome = RuleEngine.evaluate(title: parsed.title, summary: parsed.summary, author: parsed.author, feedID: feed.id, rules: rules)
                if outcome.markRead { article.isRead = true }
                if outcome.favorite { article.isFavorite = true }

                // A followed topic with notifications on: the first matching one names itself in the alert.
                var topicName: String?
                if !outcome.silence, !outcome.markRead {
                    for topic in notifyTopics where TopicMatcher.matches(topic, title: parsed.title, summary: parsed.summary, feedID: feed.id) {
                        topicName = topic.name
                        break
                    }
                }

                let wantsNotification: Bool = outcome.notify
                    || topicName != nil
                    || (feed.notificationsEnabled && !outcome.silence && !outcome.markRead)

                if wantsNotification, !isFirstSync, notified < Self.maxNotificationsPerSync {
                    notified += 1
                    await NotificationManager.shared.notify(article: article, feed: feed, topic: topicName)
                }
            }

            if added > 0 {
                prune(feed: feed, context: context)
            }
            try? context.save()

            if added > 0 {
                publishSnapshot(context: context)

                // Feeds with offline reading get their new articles downloaded in full.
                if OfflineFeeds.isEnabled(feed.id) {
                    OfflineArchiver.shared.enqueue(articles: inserted)
                }
            }
        } catch {
            print("Sync failed for \(feed.title): \(error.localizedDescription)")
            // Without a connection every feed fails; the "Offline" bar already says that.
            if !(error is CancellationError), NetworkMonitor.shared.isOnline {
                SyncIssues.shared.record(feedID: feedID, error: error)
            }
        }
    }

    // MARK: Retention

    private func prune(feed: Feed, context: ModelContext) {
        guard feed.articles.count > Self.maxArticlesPerFeed else { return }

        let newestFirst: [Article] = feed.articles.sorted {
            ($0.published ?? .distantPast) > ($1.published ?? .distantPast)
        }
        for article in newestFirst.dropFirst(Self.maxArticlesPerFeed)
        where article.isRead && !article.isFavorite {
            ReaderStore.remove(article.id)
            context.delete(article)
        }
    }

    // MARK: Dock badge

    private func updateDockBadge(unreadCount: Int) {
        let enabled: Bool = UserDefaults.standard.object(forKey: "showDockBadge") as? Bool ?? true
        let tile: NSDockTile = NSApplication.shared.dockTile
        if enabled && unreadCount > 0 {
            tile.badgeLabel = unreadCount > 999 ? "999+" : String(unreadCount)
        } else {
            tile.badgeLabel = nil
        }
    }

    // MARK: Widget snapshot

    func publishSnapshot(context: ModelContext) {
        let descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(
            predicate: #Predicate { !$0.isRead },
            sortBy: [SortDescriptor(\Article.published, order: .reverse)])

        let unread: [Article] = (try? context.fetch(descriptor)) ?? []

        let snapshot: WidgetSnapshot = WidgetSnapshot(
            generatedAt: .now,
            articles: unread.prefix(20).map { article in
                WidgetArticle(id: article.id.uuidString, title: article.title, feedTitle: article.feed?.title ?? "", linkString: article.link?.absoluteString)
            })

        WidgetSnapshotStore.save(snapshot)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshotStore.widgetKind)

        updateDockBadge(unreadCount: unread.count)
    }
}
