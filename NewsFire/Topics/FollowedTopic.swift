//
//  FollowedTopic.swift
//  NewsFire
//
//  A topic the user follows: a few words, optionally limited to one feed. Matching articles are
//  collected under the topic in the sidebar, and new ones can trigger a notification.
//  Topics are stored as JSON in UserDefaults like the rules, so they need no SwiftData schema change.
//

import Foundation

nonisolated struct FollowedTopic: Codable, Identifiable, Hashable {
    var id       : UUID   = UUID()
    var name     : String = ""
    var terms    : String = ""          // words or phrases separated by commas or line breaks
    var matchAll : Bool   = false       // false = any word matches, true = all words
    var feedID   : UUID?  = nil         // nil = all feeds
    var notify   : Bool   = false

    /// The words, split and trimmed.
    var termList: [String] {
        var result: [String] = []
        for part in terms.split(whereSeparator: { $0 == "," || $0 == "\n" }) {
            let word: String = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !word.isEmpty { result.append(word) }
        }
        return result
    }
}

nonisolated enum TopicStore {
    private static let key: String = "followedTopics"

    static func load() -> [FollowedTopic] {
        guard let data   = UserDefaults.standard.data(forKey: key),
              let topics = try? JSONDecoder().decode([FollowedTopic].self, from: data) else { return [] }
        return topics
    }

    static func save(_ topics: [FollowedTopic]) {
        guard let data = try? JSONEncoder().encode(topics) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }

    static func topic(_ id: UUID) -> FollowedTopic? {
        load().first { $0.id == id }
    }
}

nonisolated enum TopicMatcher {

    /// Lower case, without accents, words separated by single spaces and surrounded by spaces:
    /// "Apple's Café" -> " apple s cafe ".
    static func normalize(_ text: String) -> String {
        let folded: String = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
        var words: [Substring] = []
        for word in folded.split(whereSeparator: { !($0.isLetter || $0.isNumber) }) { words.append(word) }
        return " " + words.joined(separator: " ") + " "
    }

    /// Text of an article that topics are matched against: the title and the start of the summary.
    static func haystack(title: String, summary: String?) -> String {
        normalize(title + " " + HTMLText.plain(summary ?? "", limit: 600))
    }

    /// A word matches at the start of a word, so "Erdbeben" also finds "Erdbebens", and "Apple" finds
    /// "Apple's". Words shorter than four characters must match a whole word, so "AI" doesn't find "said".
    static func matches(_ topic: FollowedTopic, haystack: String) -> Bool {
        var needles: [String] = []
        for term in topic.termList {
            let normalized: String = normalize(term)               // " apple intelligence "
            let core: String = String(normalized.dropLast())       // " apple intelligence"
            if core.count > 1 {
                needles.append(core.count - 1 >= 4 ? core : core + " ")
            }
        }
        guard !needles.isEmpty else { return false }

        if topic.matchAll {
            for needle in needles where !haystack.contains(needle) { return false }
            return true
        }
        for needle in needles where haystack.contains(needle) { return true }
        return false
    }

    static func matches(_ topic: FollowedTopic, title: String, summary: String?, feedID: UUID) -> Bool {
        if let only = topic.feedID, only != feedID { return false }
        return matches(topic, haystack: haystack(title: title, summary: summary))
    }
}

/// Normalised article texts, so a list of hundreds of articles isn't re-processed on every redraw.
@MainActor
enum TopicHaystacks {
    private static let cache: NSCache<NSUUID, NSString> = NSCache<NSUUID, NSString>()

    static func haystack(for article: Article) -> String {
        let key: NSUUID = article.id as NSUUID
        if let cached = cache.object(forKey: key) { return cached as String }
        let text: String = TopicMatcher.haystack(title: article.title, summary: article.summary)
        cache.setObject(text as NSString, forKey: key)
        return text
    }

    static func matches(_ topic: FollowedTopic, article: Article) -> Bool {
        if let only = topic.feedID, only != article.feed?.id { return false }
        return TopicMatcher.matches(topic, haystack: haystack(for: article))
    }
}

/// Suggests words for "Follow This Story": names, products and numbers from the headline.
nonisolated enum TopicSuggester {

    static func terms(from title: String) -> [String] {
        var result: [String] = []
        var seen: Set<String> = Set<String>()

        for part in title.split(whereSeparator: { !($0.isLetter || $0.isNumber) }) {
            let word: String = String(part)
            guard let first = word.first else { continue }

            let looksLikeName: Bool = first.isUppercase || word.contains(where: { $0.isNumber })
            guard looksLikeName, !StoryClusterer.tokens(word).isEmpty else { continue }

            if seen.insert(word.lowercased()).inserted { result.append(word) }
            if result.count == 4 { break }
        }

        if result.count < 2 {
            // No names in the headline: take its longest words instead.
            var words: [String] = StoryClusterer.tokens(title)
            words.sort { (lhs: String, rhs: String) -> Bool in lhs.count > rhs.count }
            result = Array(words.prefix(3))
        }
        return result
    }
}
