//
//  InterestProfile.swift
//  NewsFire
//
//  What you care about, worked out on this Mac from two things you did on purpose:
//  the topics you follow and the articles you starred. Nothing is stored and nothing leaves the Mac.
//
//  - A followed topic that matches an article counts a lot.
//  - Words that are much more common in your favorites than in your articles overall ("Swift", "Payara")
//    count when an article's headline contains them. This needs a handful of favorites to mean anything.
//  - A feed that many of your favorites come from counts a little.
//
//  The digest uses this for a "For you" list and to give such articles room in the briefing.
//

import Foundation
import SwiftData

nonisolated struct InterestPick: Identifiable, Hashable, Sendable {
    let item   : DigestItem
    let reason : String
    let score  : Double

    var id: UUID { item.id }
}

nonisolated struct InterestProfile: Sendable {
    var topics        : [FollowedTopic] = []
    var termWeights   : [String: Double] = [:]      // word -> 0...1
    var feedWeights   : [UUID: Double]   = [:]      // feed -> 0...0.5
    var favoriteCount : Int              = 0

    /// Below this many favorites their words say too little.
    static let minimumFavorites: Int = 8
    /// An article needs at least this much interest to be listed under "For you".
    static let threshold: Double = 1.0

    var isEmpty: Bool { topics.isEmpty && termWeights.isEmpty }

    /// Changes whenever something the profile is based on changes; used for the digest's cache key.
    var fingerprint: String {
        var parts: [String] = []
        for topic in topics { parts.append("\(topic.id.uuidString):\(topic.terms):\(topic.matchAll)") }
        parts.append("f\(favoriteCount)")
        parts.append("t\(termWeights.count)")
        return parts.joined(separator: "|")
    }

    // MARK: Building

    @MainActor
    static func build(context: ModelContext) -> InterestProfile {
        var profile: InterestProfile = InterestProfile()
        profile.topics = TopicStore.load()

        var favoriteDescriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(predicate: #Predicate<Article> { $0.isFavorite == true },
                                                          sortBy: [SortDescriptor(\Article.published, order: .reverse)])
        favoriteDescriptor.fetchLimit = 300
        let favorites: [Article] = (try? context.fetch(favoriteDescriptor)) ?? []
        profile.favoriteCount = favorites.count
        guard favorites.count >= minimumFavorites else { return profile }

        var recentDescriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(sortBy: [SortDescriptor(\Article.published, order: .reverse)])
        recentDescriptor.fetchLimit = 1500
        let recent: [Article] = (try? context.fetch(recentDescriptor)) ?? []

        var favoriteTitles: [String] = []
        var favoriteFeeds : [UUID: Int] = [:]
        for article in favorites {
            favoriteTitles.append(article.title)
            if let feedID = article.feed?.id { favoriteFeeds[feedID, default: 0] += 1 }
        }
        var recentTitles: [String] = []
        var recentFeeds : [UUID: Int] = [:]
        for article in recent {
            recentTitles.append(article.title)
            if let feedID = article.feed?.id { recentFeeds[feedID, default: 0] += 1 }
        }

        profile.termWeights = termWeights(favoriteTitles: favoriteTitles, recentTitles: recentTitles)
        profile.feedWeights = feedWeights(favoriteFeeds: favoriteFeeds, favoriteTotal: favorites.count,
                                          recentFeeds: recentFeeds, recentTotal: recent.count)
        return profile
    }

    /// Words that appear in at least two favorites and at least twice as often there as in the articles overall.
    static func termWeights(favoriteTitles: [String], recentTitles: [String]) -> [String: Double] {
        var inFavorites: [String: Int] = [:]
        for title in favoriteTitles {
            for word in Set(StoryClusterer.tokens(title)) { inFavorites[word, default: 0] += 1 }
        }
        var inRecent: [String: Int] = [:]
        for title in recentTitles {
            for word in Set(StoryClusterer.tokens(title)) { inRecent[word, default: 0] += 1 }
        }

        let favoriteTotal : Double = Double(max(favoriteTitles.count, 1))
        let recentTotal   : Double = Double(max(recentTitles.count, 1))

        var scored: [(word: String, weight: Double, count: Int)] = []
        for (word, count) in inFavorites where count >= 2 {
            let shareInFavorites : Double = Double(count) / favoriteTotal
            let shareOverall     : Double = Double((inRecent[word] ?? 0) + 1) / (recentTotal + 2)
            let lift             : Double = shareInFavorites / shareOverall
            guard lift >= 2 else { continue }
            scored.append((word: word, weight: min(lift, 8) / 8, count: count))
        }

        scored.sort { (lhs: (word: String, weight: Double, count: Int), rhs: (word: String, weight: Double, count: Int)) -> Bool in
            lhs.weight * Double(lhs.count) > rhs.weight * Double(rhs.count)
        }

        var result: [String: Double] = [:]
        for entry in scored.prefix(80) { result[entry.word] = entry.weight }
        return result
    }

    /// A feed that has at least three favorites and a clearly bigger share of them than of all articles.
    static func feedWeights(favoriteFeeds: [UUID: Int], favoriteTotal: Int, recentFeeds: [UUID: Int], recentTotal: Int) -> [UUID: Double] {
        var result: [UUID: Double] = [:]
        for (feedID, count) in favoriteFeeds where count >= 3 {
            let shareInFavorites : Double = Double(count) / Double(max(favoriteTotal, 1))
            let shareOverall     : Double = Double(max(recentFeeds[feedID] ?? 1, 1)) / Double(max(recentTotal, 1))
            let lift             : Double = shareInFavorites / shareOverall
            guard lift >= 1.5 else { continue }
            result[feedID] = min(lift, 4) / 4 * 0.5
        }
        return result
    }

    // MARK: Scoring

    /// How much an article matches your interests, and why. Nil if it does not matter to you.
    func interest(in item: DigestItem) -> (score: Double, reason: String)? {
        var score  : Double = 0
        var reason : String = ""

        for topic in topics where TopicMatcher.matches(topic, title: item.title, summary: item.snippet, feedID: item.feedID) {
            score  += 3
            reason  = "Topic: \(topic.name)"
            break
        }

        if !termWeights.isEmpty {
            var matched: [(word: String, weight: Double)] = []
            for word in Set(StoryClusterer.tokens(item.title)) {
                if let weight = termWeights[word] { matched.append((word: word, weight: weight)) }
            }
            if !matched.isEmpty {
                matched.sort { (lhs: (word: String, weight: Double), rhs: (word: String, weight: Double)) -> Bool in
                    lhs.weight > rhs.weight
                }
                var sum: Double = 0
                for entry in matched { sum += entry.weight }
                score += min(sum, 1.5)

                if reason.isEmpty {
                    var words: [String] = []
                    for entry in matched.prefix(2) { words.append(entry.word) }
                    reason = "Like your favorites (\(words.joined(separator: ", ")))"
                }
            }
        }

        if score > 0, let feedWeight = feedWeights[item.feedID] { score += feedWeight }

        guard score >= Self.threshold, !reason.isEmpty else { return nil }
        return (score: score, reason: reason)
    }

    /// The articles that matter most to you, best first. Stories reported by several sources rank a little higher.
    func picks(from items: [DigestItem], storySources: [UUID: Int], limit: Int) -> [InterestPick] {
        guard !isEmpty else { return [] }

        var result: [InterestPick] = []
        for item in items {
            guard let found = interest(in: item) else { continue }
            let sources : Int    = storySources[item.id] ?? 1
            let bonus   : Double = 0.3 * Double(min(max(sources - 1, 0), 4))
            result.append(InterestPick(item: item, reason: found.reason, score: found.score + bonus))
        }
        result.sort { (lhs: InterestPick, rhs: InterestPick) -> Bool in
            lhs.score > rhs.score
        }
        return Array(result.prefix(limit))
    }
}
