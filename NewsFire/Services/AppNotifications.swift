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

    /// Keyboard commands for the open article. userInfo["command"] is "toggleReader" or "openOriginal".
    static let readerCommandRequested: Notification.Name = Notification.Name("eu.hansolo.NewsFire.readerCommandRequested")

    /// Shows the list of keyboard shortcuts.
    static let showShortcutsRequested: Notification.Name = Notification.Name("eu.hansolo.NewsFire.showShortcutsRequested")

    /// Moves the keyboard focus to the search field.
    static let focusSearchRequested: Notification.Name = Notification.Name("eu.hansolo.NewsFire.focusSearchRequested")

    /// Opens the "Save a Page" sheet.
    static let savePageRequested: Notification.Name = Notification.Name("eu.hansolo.NewsFire.savePageRequested")

    /// Jumps to a list in the sidebar. userInfo["target"] is "unread", "favorites" or "all".
    static let goToRequested: Notification.Name = Notification.Name("eu.hansolo.NewsFire.goToRequested")

    /// A widget link: shows a group, topic, saved search or feed. userInfo["kind"] is "unread", "folder",
    /// "topic", "search" or "feed"; userInfo["id"] is the UUID string (not for "unread").
    static let showSelectionRequested: Notification.Name = Notification.Name("eu.hansolo.NewsFire.showSelectionRequested")
}

/// Gives App Intents access to the app's model container.
enum AppContainer {
    static var main: ModelContainer?
    /// True when the database could not be opened and the app started with an empty one. iCloud sync stays off then.
    static var isFallback: Bool = false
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
