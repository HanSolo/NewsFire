//
//  SavedSearch.swift
//  NewsFire
//
//  A search that stays in the sidebar: words, optionally limited to one feed, to unread or favorite
//  articles and to the last few days. Stored as JSON in UserDefaults, so it needs no schema change.
//

import Foundation

nonisolated struct SavedSearch: Codable, Identifiable, Hashable {
    var id     : UUID   = UUID()
    var name   : String = ""
    var query  : String = ""           // every word has to appear
    var scope  : String = "all"        // "all", "unread" or "favorites"
    var feedID : UUID?  = nil          // nil = all feeds
    var days   : Int    = 0            // 0 = any age

    var words: [String] {
        query.split(whereSeparator: { $0.isWhitespace }).map { (word: Substring) -> String in String(word) }
    }

    static let scopes: [(value: String, label: String)] = [
        ("all", "All articles"), ("unread", "Unread only"), ("favorites", "Favorites only"),
    ]

    static let ageChoices: [(days: Int, label: String)] = [
        (0, "Any time"), (1, "Last 24 hours"), (7, "Last 7 days"), (30, "Last 30 days"), (90, "Last 90 days"),
    ]
}

nonisolated enum SavedSearchStore {
    private static let key: String = "savedSearches"

    static func load() -> [SavedSearch] {
        guard let data     = UserDefaults.standard.data(forKey: key),
              let searches = try? JSONDecoder().decode([SavedSearch].self, from: data) else { return [] }
        return searches
    }

    static func save(_ searches: [SavedSearch]) {
        guard let data = try? JSONEncoder().encode(searches) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func search(_ id: UUID) -> SavedSearch? {
        load().first { $0.id == id }
    }
}

enum SavedSearchMatcher {
    /// Title, summary and author of an article without case and accents, so a list of hundreds of
    /// articles isn't folded again for every saved search and every redraw.
    private static let cache: NSCache<NSUUID, NSString> = NSCache<NSUUID, NSString>()

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func haystack(for article: Article) -> String {
        let key: NSUUID = article.id as NSUUID
        if let cached = cache.object(forKey: key) { return cached as String }
        let text: String = fold(article.title + "\n" + (article.summary ?? "") + "\n" + (article.author ?? ""))
        cache.setObject(text as NSString, forKey: key)
        return text
    }

    /// The oldest date an article may have, or nil for "any age". Compute it once per list.
    static func cutoff(for search: SavedSearch) -> Date? {
        guard search.days > 0 else { return nil }
        return Calendar.current.date(byAdding: .day, value: -search.days, to: .now)
    }

    static func matches(_ search: SavedSearch, article: Article, cutoff: Date?) -> Bool {
        if search.scope == "unread", article.isRead         { return false }
        if search.scope == "favorites", !article.isFavorite { return false }
        if let feedID = search.feedID, article.feed?.id != feedID { return false }

        if let cutoff {
            guard let published = article.published, published >= cutoff else { return false }
        }

        let words: [String] = search.words
        if words.isEmpty { return true }
        let text: String = haystack(for: article)
        for word in words where !text.contains(fold(word)) { return false }
        return true
    }
}
