//
//  StoryClusterer.swift
//  NewsFire
//
//  Groups articles that report on the same event, using only their titles and the start of
//  their summaries. Everything runs on the Mac, without an AI model.
//
//  Method: weighted word vectors (rare words count more), cosine similarity, and "leader"
//  clustering. The newest article starts a story; an older article joins it only if it is
//  similar to that lead article, shares at least two informative words and is at most two days
//  older. Comparing against the lead only (never chaining A~B, B~C) keeps stories tight.
//

import Foundation

nonisolated struct StoryInput: Sendable {
    let id      : UUID
    let feedID  : UUID?
    let title   : String
    let summary : String
    let date    : Date?
    let link    : URL?
}

nonisolated struct Story: Sendable {
    let leadID      : UUID
    let memberIDs   : [UUID]     // the other articles of the story, in input order (newest first)
    let sourceCount : Int        // distinct feeds, including the lead's
}

nonisolated enum StoryClusterer {

    /// Minimum cosine similarity to the lead article. Raise it to get fewer, tighter stories.
    static let threshold      : Double       = 0.50
    /// Words two articles must share (after dropping common words).
    static let minSharedWords : Int          = 3
    /// An article joins a story only if it was published within this time of the lead.
    static let window         : TimeInterval = 48 * 3600
    static let maxInputs      : Int          = 800

    @concurrent
    static func run(_ inputs: [StoryInput]) async -> [Story] {
        cluster(inputs)
    }

    /// `inputs` must be sorted newest first.
    static func cluster(_ inputs: [StoryInput]) -> [Story] {
        let docs: [StoryInput] = Array(inputs.prefix(maxInputs))
        let n: Int = docs.count
        guard n > 1 else { return [] }

        // 1. Words per document, with a weight: title words 1.0, summary-only words 0.35.
        var vocabulary : [String: Int] = [:]
        var termWeights: [[Int: Double]] = []
        termWeights.reserveCapacity(n)

        for doc in docs {
            var weights: [Int: Double] = [:]
            for word in tokens(doc.title) {
                weights[id(of: word, in: &vocabulary), default: 0] = 1.0
            }
            for word in tokens(doc.summary) {
                let key: Int = id(of: word, in: &vocabulary)
                if weights[key] == nil { weights[key] = 0.35 }
            }
            termWeights.append(weights)
        }

        // 2. Document frequency; words in too many articles carry no information.
        var frequency: [Int] = [Int](repeating: 0, count: vocabulary.count)
        for weights in termWeights {
            for key in weights.keys { frequency[key] += 1 }
        }
        let maxFrequency: Int = max(6, Int(0.25 * Double(n)))

        // 3. Weighted, length-normalised vectors (tf·idf). Words seen only once cannot match anything.
        var vectors: [[Int: Double]] = []
        var norms  : [Double] = []
        vectors.reserveCapacity(n)

        for weights in termWeights {
            var vector: [Int: Double] = [:]
            var squares: Double = 0.0
            for (key, weight) in weights {
                let df: Int = frequency[key]
                guard df >= 2, df <= maxFrequency else { continue }
                let value = weight * log(Double(n) / Double(df))
                vector[key] = value
                squares += value * value
            }
            vectors.append(vector)
            norms.append(squares.squareRoot())
        }

        // 4. Leader clustering, newest first.
        var leads    : [Int]   = []        // index of each story's lead article
        var members  : [[Int]] = []
        var postings : [Int: [Int]] = [:]  // word -> stories whose lead contains it

        for i in 0..<n {
            let vector: [Int: Double] = vectors[i]
            let norm: Double = norms[i]
            var best   : (story: Int, score: Double)?

            if norm > 0 {
                var dots   : [Int: Double] = [:]
                var shared : [Int: Int]    = [:]
                for (key, weight) in vector {
                    guard let stories = postings[key] else { continue }
                    for s in stories {
                        dots[s, default: 0]   += weight * (vectors[leads[s]][key] ?? 0)
                        shared[s, default: 0] += 1
                    }
                }
                for (s, dot) in dots where shared[s, default: 0] >= minSharedWords {
                    let leadIndex: Int = leads[s]
                    let leadNorm: Double = norms[leadIndex]
                    guard leadNorm > 0 else { continue }

                    if let a = docs[i].date, let b = docs[leadIndex].date,
                       abs(a.timeIntervalSince(b)) > window { continue }

                    let score: Double = dot / (norm * leadNorm)
                    if score >= threshold, score > (best?.score ?? 0) {
                        best = (s, score)
                    }
                }
            }

            if let best {
                members[best.story].append(i)
            } else {
                leads.append(i)
                members.append([])
                let storyIndex: Int = leads.count - 1
                for key in vector.keys { postings[key, default: []].append(storyIndex) }
            }
        }

        // 5. Only stories with at least two articles are of interest.
        var result: [Story] = []
        for (s, lead) in leads.enumerated() where !members[s].isEmpty {
            var feeds: Set<UUID> = Set<UUID>()
            for index in [lead] + members[s] {
                if let feed = docs[index].feedID { feeds.insert(feed) }
            }
            result.append(Story(leadID      : docs[lead].id,
                                memberIDs   : members[s].map { docs[$0].id },
                                sourceCount : max(feeds.count, 1)))
        }
        return result
    }

    // MARK: Words

    private static func id(of word: String, in vocabulary: inout [String: Int]) -> Int {
        if let existing = vocabulary[word] { return existing }
        let new: Int = vocabulary.count
        vocabulary[word] = new
        return new
    }

    /// Lower-case words of at least three letters (or numbers of two digits or more),
    /// without common English and German function words.
    static func tokens(_ text: String) -> [String] {
        text.lowercased()
            .split(whereSeparator: { !($0.isLetter || $0.isNumber) })
            .compactMap { part -> String? in
                let word: String = String(part)
                if word.allSatisfy(\.isNumber) { return word.count >= 2 ? word : nil }
                guard word.count >= 3, !stopWords.contains(word) else { return nil }
                return word
            }
    }

    // Built from an array on purpose: a Set literal must not contain a word twice ("was" is in both languages).
    private static let stopWords: Set<String> = Set([
        // English
        "the", "and", "for", "with", "that", "this", "from", "are", "was", "were", "has", "have", "had",
        "its", "his", "her", "their", "our", "you", "your", "not", "but", "can", "will", "would", "could",
        "should", "about", "after", "before", "over", "into", "than", "then", "them", "they", "what", "when",
        "where", "which", "who", "why", "how", "all", "new", "now", "more", "most", "just", "also", "out",
        "says", "say", "said", "may", "one", "two", "get", "gets", "year", "years", "here", "there", "been",
        "being", "off", "back", "first", "last", "next", "still", "only", "very", "much", "some", "any",
        // German
        "der", "die", "das", "den", "dem", "des", "ein", "eine", "einer", "einem", "einen", "eines", "und",
        "oder", "aber", "mit", "von", "vom", "zum", "zur", "für", "fuer", "auf", "aus", "bei", "nach", "vor",
        "über", "ueber", "unter", "zwischen", "ist", "sind", "war", "waren", "wird", "werden", "wurde",
        "wurden", "hat", "haben", "hatte", "nicht", "auch", "noch", "nur", "wie", "was", "wer", "wann",
        "warum", "mehr", "neue", "neuen", "neuer", "neues", "dass", "sich", "sein", "seine", "ihre", "ihr",
        "jahr", "jahre", "gibt", "kann", "soll", "sollen", "jetzt", "schon", "dann", "wenn", "als", "bis",
    ])
}

// MARK: - Exact duplicates

/// Finds articles that are the same article seen twice: the same address in two feeds (for example a
/// site's main feed and one of its topic feeds), or the same headline in a different feed within a day.
/// These are folded into one article instead of being shown as a story of their own.
nonisolated enum DuplicateFinder {

    /// `inputs` must be sorted newest first. Returns the duplicates of each article that is kept.
    static func find(_ inputs: [StoryInput]) -> [UUID: [UUID]] {
        var byLink  : [String: UUID]       = [:]
        var byTitle : [String: StoryInput] = [:]
        var result  : [UUID: [UUID]]       = [:]

        for input in inputs {
            let linkKey  : String? = Self.linkKey(input.link)
            let titleKey : String  = Self.titleKey(input.title)

            if let linkKey, let keeper = byLink[linkKey] {
                result[keeper, default: []].append(input.id)
                continue
            }

            if titleKey.count >= 25, let keeper = byTitle[titleKey], keeper.feedID != input.feedID,
               Self.sameDay(keeper.date, input.date) {
                result[keeper.id, default: []].append(input.id)
                if let linkKey { byLink[linkKey] = keeper.id }
                continue
            }

            if let linkKey { byLink[linkKey] = input.id }
            if titleKey.count >= 25, byTitle[titleKey] == nil { byTitle[titleKey] = input }
        }
        return result
    }

    private static let trackingNames: Set<String> = [
        "fbclid", "gclid", "ref", "source", "cmp", "wt_mc", "at_medium", "at_campaign", "mc_cid", "mc_eid",
    ]

    /// Host without "www.", path without a trailing slash, and the query without tracking parameters.
    /// A bare home page address is no key, because many different items may point to it.
    static func linkKey(_ url: URL?) -> String? {
        guard let url,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = parts.host?.lowercased() else { return nil }

        let cleanHost: String = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host

        var path: String = parts.path
        while path.count > 1, path.hasSuffix("/") { path.removeLast() }

        var pairs: [String] = []
        for item in parts.queryItems ?? [] {
            let name: String = item.name.lowercased()
            if name.hasPrefix("utm_") || trackingNames.contains(name) { continue }
            pairs.append("\(name)=\(item.value ?? "")")
        }
        pairs.sort()

        if (path.isEmpty || path == "/") && pairs.isEmpty { return nil }
        return cleanHost + path + (pairs.isEmpty ? "" : "?" + pairs.joined(separator: "&"))
    }

    private static func titleKey(_ title: String) -> String {
        String(title.lowercased().filter { $0.isLetter || $0.isNumber })
    }

    private static func sameDay(_ a: Date?, _ b: Date?) -> Bool {
        guard let a, let b else { return false }
        return abs(a.timeIntervalSince(b)) <= 24 * 3600
    }
}
