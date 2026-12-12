//
//  WdigetSnapshot.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation

nonisolated struct WidgetSnapshot: Codable, Sendable {
    var generatedAt: Date
    var articles: [WidgetArticle]

    // New in 26.1.0. All optional, so a file written by an older version still decodes.
    var totalUnread : Int?             = nil
    var sections    : [WidgetSection]? = nil    // what the configurable headline widget can show
    var counts      : [WidgetCount]?   = nil    // groups, topics, searches and feeds with their unread numbers
    var stories     : [WidgetStory]?   = nil    // the biggest stories of the moment
}

/// Opens a list inside NewsFire: newsfire://show/unread, newsfire://show/folder/<uuid>, and so on.
nonisolated enum WidgetLink {
    static func show(kind: String, id: String?) -> URL? {
        if let id { return URL(string: "newsfire://show/\(kind)/\(id)") }
        return URL(string: "newsfire://show/\(kind)")
    }
}

/// One list the headline widget can show: all unread articles, a group, a topic or a saved search.
nonisolated struct WidgetSection: Codable, Identifiable, Hashable, Sendable {
    var id       : String            // "unread", "folder:<uuid>", "topic:<uuid>" or "search:<uuid>"
    var kind     : String            // "unread", "folder", "topic" or "search"
    var targetID : String?
    var name     : String
    var unread   : Int
    var articles : [WidgetArticle]   // the newest unread ones

    var appURL: URL? { WidgetLink.show(kind: kind, id: targetID) }
}

/// A name with a number, for the counter widget.
nonisolated struct WidgetCount: Codable, Identifiable, Hashable, Sendable {
    var id       : String
    var kind     : String            // "folder", "topic", "search" or "feed"
    var targetID : String?
    var name     : String
    var unread   : Int

    var appURL: URL? { WidgetLink.show(kind: kind, id: targetID) }
}

/// A story reported by several articles; a tap opens the lead article.
nonisolated struct WidgetStory: Codable, Identifiable, Hashable, Sendable {
    var id           : String        // the lead article
    var title        : String
    var feedTitle    : String
    var articleCount : Int
    var sourceCount  : Int

    var appURL: URL? { URL(string: "newsfire://article/\(id)") }
}

nonisolated struct WidgetArticle: Codable, Identifiable, Hashable, Sendable {
    var id         : String
    var title      : String
    var feedTitle  : String
    var linkString : String?

    var link: URL? { linkString.flatMap(URL.init(string:)) }

    /// What a tap on the widget row opens: the article inside NewsFire.
    /// (The article's web address must not be used here: widget links are delivered
    /// to the app, which would take a plain https address for a feed to add.)
    var appURL: URL? { URL(string: "newsfire://article/\(id)") }
}

nonisolated enum WidgetSnapshotStore {
    /// Single source of truth for the widget kinds. The widget declarations and
    /// `WidgetCenter.reloadTimelines(ofKind:)` must use the same strings.
    static let sourceKind  : String = "NewsFireWidget.source"
    static let countsKind  : String = "NewsFireWidget.counts"
    static let storiesKind : String = "NewsFireWidget.stories"
    static let allKinds    : [String] = [sourceKind, countsKind, storiesKind]

    private static var fileURL: URL? {
        Storage.appGroupContainer?
            .appendingPathComponent("widget_snapshot.json")
    }

    enum Status {
        case noContainer      // the App Group isn't usable by this process
        case noFile           // the app hasn't written a snapshot yet
        case ready
    }

    static var status: Status {
        guard let fileURL else { return .noContainer }
        return FileManager.default.fileExists(atPath: fileURL.path) ? .ready : .noFile
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard let fileURL else {
            NSLog("NewsFire widget snapshot NOT saved: App Group container is not available")
            return
        }
        let encoder: JSONEncoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func load() -> WidgetSnapshot? {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder: JSONDecoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }
}

