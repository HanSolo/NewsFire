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
}

enum WidgetSnapshotStore {
    /// Single source of truth for the widget kind. The widget declaration and
    /// `WidgetCenter.reloadTimelines(ofKind:)` must use the same string.
    static let widgetKind = "NewsFireWidget"

    private static var fileURL: URL? {
        Storage.appGroupContainer?
            .appendingPathComponent("widget_snapshot.json")
    }

    static func save(_ snapshot: WidgetSnapshot) {
        guard let fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        
        guard let data = try? encoder.encode(snapshot) else { return }
        try? data.write(to: fileURL, options: .atomic)
    }

    static func load() -> WidgetSnapshot? {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }
}

