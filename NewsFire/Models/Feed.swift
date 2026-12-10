//
//  Feed.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftData

@Model
final class Feed {
    @Attribute(.unique) var id: UUID
    var title                : String
    var feedURL              : URL
    var siteURL              : URL?

    var lastSync             : Date?
    var notificationsEnabled : Bool
    /// nil = default system sound, "" = silent, otherwise a custom sound filename.
    var notificationSound    : String?
    var refreshInterval      : TimeInterval

    /// Optional grouping; nil means the feed lives in "Unfiled".
    var folder               : Folder?

    @Relationship(deleteRule : .cascade, inverse: \Article.feed)
    var articles: [Article] = []

    
    init(title: String, feedURL: URL, siteURL: URL? = nil, notificationsEnabled: Bool = false, notificationSound: String? = nil, refreshInterval: TimeInterval = 900) {
        self.id                   = UUID()
        self.title                = title
        self.feedURL              = feedURL
        self.siteURL              = siteURL
        self.notificationsEnabled = notificationsEnabled
        self.notificationSound    = notificationSound
        self.refreshInterval      = refreshInterval
    }

    var unreadCount: Int {
        articles.reduce(0) { $0 + ($1.isRead ? 0 : 1) }
    }
}

extension Feed: Identifiable {}
