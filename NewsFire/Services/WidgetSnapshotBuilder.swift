//
//  WidgetSnapshotBuilder.swift
//  NewsFire
//
//  Prepares what the widgets show: the lists the headline widget can be pointed at (all unread,
//  a group, a topic, a saved search) and the numbers for the counter widget. The widgets only read
//  the finished file, they never touch the database.
//

import Foundation
import SwiftData

@MainActor
enum WidgetSnapshotBuilder {

    /// Headlines kept per list. The large widget shows up to seven.
    static let articlesPerSection : Int = 8
    /// Topics and searches look at the newest unread articles only, to keep this quick.
    static let matchLimit         : Int = 1500
    /// Feeds with the most unread articles, for the counter widget.
    static let maxFeedCounts      : Int = 40

    static func widgetArticle(_ article: Article) -> WidgetArticle {
        WidgetArticle(id: article.id.uuidString, title: article.title,
                      feedTitle: article.feed?.title ?? "", linkString: article.link?.absoluteString)
    }

    static func widgetArticles(_ articles: [Article], limit: Int) -> [WidgetArticle] {
        var result: [WidgetArticle] = []
        for article in articles.prefix(limit) { result.append(widgetArticle(article)) }
        return result
    }

    /// `unread` must be sorted newest first.
    static func build(unread: [Article], context: ModelContext) -> (sections: [WidgetSection], counts: [WidgetCount]) {
        var sections : [WidgetSection] = []
        var counts   : [WidgetCount]   = []

        sections.append(WidgetSection(id: "unread", kind: "unread", targetID: nil, name: "All unread",
                                      unread: unread.count,
                                      articles: widgetArticles(unread, limit: articlesPerSection)))

        // Sort the unread articles by feed and by group once.
        var byFolder   : [UUID: [Article]] = [:]
        var byFeed     : [UUID: [Article]] = [:]
        var feedTitles : [UUID: String]    = [:]
        for article in unread {
            guard let feed = article.feed else { continue }
            byFeed[feed.id, default: []].append(article)
            feedTitles[feed.id] = feed.title
            if let folder = feed.folder { byFolder[folder.id, default: []].append(article) }
        }

        // Groups (also the empty ones, so the widget's picker lists all of them).
        let folderDescriptor: FetchDescriptor<Folder> = FetchDescriptor<Folder>(sortBy: [SortDescriptor(\Folder.name)])
        let folders: [Folder] = (try? context.fetch(folderDescriptor)) ?? []
        for folder in folders {
            let members  : [Article] = byFolder[folder.id] ?? []
            let targetID : String    = folder.id.uuidString
            sections.append(WidgetSection(id: "folder:\(targetID)", kind: "folder", targetID: targetID, name: folder.name,
                                          unread: members.count, articles: widgetArticles(members, limit: articlesPerSection)))
            counts.append(WidgetCount(id: "folder:\(targetID)", kind: "folder", targetID: targetID, name: folder.name, unread: members.count))
        }

        // Followed topics.
        let matchable: [Article] = Array(unread.prefix(matchLimit))
        for topic in TopicStore.load() {
            var members: [Article] = []
            for article in matchable where TopicHaystacks.matches(topic, article: article) { members.append(article) }
            let targetID: String = topic.id.uuidString
            sections.append(WidgetSection(id: "topic:\(targetID)", kind: "topic", targetID: targetID, name: topic.name,
                                          unread: members.count, articles: widgetArticles(members, limit: articlesPerSection)))
            counts.append(WidgetCount(id: "topic:\(targetID)", kind: "topic", targetID: targetID, name: topic.name, unread: members.count))
        }

        // Saved searches.
        for search in SavedSearchStore.load() {
            let cutoff: Date? = SavedSearchMatcher.cutoff(for: search)
            var members: [Article] = []
            for article in matchable where SavedSearchMatcher.matches(search, article: article, cutoff: cutoff) { members.append(article) }
            let targetID: String = search.id.uuidString
            sections.append(WidgetSection(id: "search:\(targetID)", kind: "search", targetID: targetID, name: search.name,
                                          unread: members.count, articles: widgetArticles(members, limit: articlesPerSection)))
            counts.append(WidgetCount(id: "search:\(targetID)", kind: "search", targetID: targetID, name: search.name, unread: members.count))
        }

        // The feeds with the most unread articles.
        var feedCounts: [WidgetCount] = []
        for (feedID, members) in byFeed {
            let targetID: String = feedID.uuidString
            feedCounts.append(WidgetCount(id: "feed:\(targetID)", kind: "feed", targetID: targetID,
                                          name: feedTitles[feedID] ?? "", unread: members.count))
        }
        feedCounts.sort { (lhs: WidgetCount, rhs: WidgetCount) -> Bool in
            if lhs.unread != rhs.unread { return lhs.unread > rhs.unread }
            return lhs.name < rhs.name
        }
        counts.append(contentsOf: feedCounts.prefix(maxFeedCounts))

        return (sections, counts)
    }
}
