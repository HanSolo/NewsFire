//
//  WdigetSnapshot.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation

struct WidgetSnapshot: Codable {
    var generatedAt: Date
    var articles: [WidgetArticle]
}

struct WidgetArticle: Codable, Identifiable, Hashable {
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

enum WidgetSnapshotStore {
    /// Single source of truth for the widget kind. The widget declaration and
    /// `WidgetCenter.reloadTimelines(ofKind:)` must use the same string.
    static let widgetKind: String = "NewsFireWidget.v2"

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

