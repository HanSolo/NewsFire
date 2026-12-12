//
//  Retention.swift
//  NewsFire
//
//  How many articles a feed keeps and how long read articles stay. Unread articles and
//  favorites are never removed.
//

import Foundation

nonisolated enum RetentionSettings {
    static let maxArticlesKey: String = "maxArticlesPerFeed"
    static let readDaysKey   : String = "deleteReadAfterDays"

    static let articleChoices: [(count: Int, label: String)] = [
        (100, "100 articles"), (250, "250 articles"), (500, "500 articles"), (1000, "1,000 articles"), (0, "No limit"),
    ]

    static let ageChoices: [(days: Int, label: String)] = [
        (0, "Never"), (30, "30 days"), (90, "90 days"), (180, "6 months"), (365, "1 year"),
    ]

    /// Newest articles kept per feed; Int.max when there is no limit.
    static var maxArticles: Int {
        let stored: Int = (UserDefaults.standard.object(forKey: maxArticlesKey) as? Int) ?? 500
        return stored <= 0 ? Int.max : stored
    }

    /// Read articles older than this many days are removed; 0 = never.
    static var readDays: Int {
        (UserDefaults.standard.object(forKey: readDaysKey) as? Int) ?? 0
    }
}
