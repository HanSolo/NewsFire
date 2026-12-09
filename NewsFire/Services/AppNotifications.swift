//
//  AppNotifications.swift
//  NewsFire
//

import Foundation

extension Notification.Name {
    /// Posted by the File menu / ⌘N; the article list presents the Add Feed sheet.
    static let addFeedRequested     = Notification.Name("eu.hansolo.NewsFire.addFeedRequested")

    /// Posted when a user notification is clicked. userInfo["articleID"] is the article's UUID string.
    static let openArticleRequested = Notification.Name("eu.hansolo.NewsFire.openArticleRequested")
}
