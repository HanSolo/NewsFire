//
//  FeedViewMode.swift
//  NewsFire
//
//  What opens when an article of a feed is selected: the feed's own content, or the full
//  article in Reader View. Kept in UserDefaults per feed, so it needs no schema change.
//

import Foundation

nonisolated enum FeedViewMode: String, CaseIterable, Identifiable {
    case standard
    case reader
    case feedContent

    var id: String { rawValue }

    var label: String {
        switch self {
            case .standard    : return "Follow the setting in Settings"
            case .reader      : return "Reader View"
            case .feedContent : return "Content from the feed"
        }
    }

    private static let key: String = "feedViewModes"

    static func mode(for feedID: UUID) -> FeedViewMode {
        let stored: [String: String] = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        return FeedViewMode(rawValue: stored[feedID.uuidString] ?? "") ?? .standard
    }

    static func set(_ mode: FeedViewMode, for feedID: UUID) {
        var stored: [String: String] = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        if mode == .standard {
            stored.removeValue(forKey: feedID.uuidString)
        } else {
            stored[feedID.uuidString] = mode.rawValue
        }
        UserDefaults.standard.set(stored, forKey: key)
    }
}
