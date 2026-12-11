//
//  AppNotifications.swift
//  NewsFire
//

import Foundation
import SwiftData

extension Notification.Name {
    /// Posted by the File menu / ⌘N, feed:// links and the "Add Feed" shortcut.
    /// Optional userInfo["url"] (String) pre-fills the Add Feed sheet.
    static let addFeedRequested: Notification.Name = Notification.Name("eu.hansolo.NewsFire.addFeedRequested")

    /// Posted when a user notification or menu bar item is clicked. userInfo["articleID"] is the article's UUID string.
    static let openArticleRequested: Notification.Name = Notification.Name("eu.hansolo.NewsFire.openArticleRequested")

    /// Posted when the network comes back after being offline.
    static let networkReconnected: Notification.Name = Notification.Name("eu.hansolo.NewsFire.networkReconnected")
}

/// Gives App Intents access to the app's model container.
enum AppContainer {
    static var main: ModelContainer?
}

enum FeedURL {
    /// A feed:// address that arrived before the window was ready (cold launch).
    /// The article list picks it up when it appears.
    static var pending: String?

    /// Turns `feed://example.com/rss` and `feed:https://example.com/rss` into an https URL string.
    /// Plain http(s) URLs are returned unchanged; anything else returns nil.
    static func normalized(from url: URL) -> String? {
        let scheme: String = url.scheme?.lowercased() ?? ""
        let text: String = url.absoluteString

        switch scheme {
            case "http", "https":
                return text
            case "feed", "feeds", "x-feed":
                var rest: String = String(text.dropFirst(scheme.count + 1))        // drop "feed:"
                if rest.hasPrefix("//") { rest = "https:" + rest }
                return rest.hasPrefix("http") ? rest : nil
            default:
                return nil
        }
    }
}
