//
//  Rule.swift
//  NewsFire
//
//  Rules decide what happens to a new article based on words in it:
//  mute it, favorite it, or control whether it triggers a notification.
//  Rules are stored as JSON in UserDefaults, so they need no SwiftData schema change.
//

import Foundation

nonisolated enum RuleAction: String, Codable, CaseIterable, Identifiable {
    case markRead
    case favorite
    case silence
    case notify

    var id: String { rawValue }

    var label: String {
        switch self {
            case .markRead : return "Mark as read (mute)"
            case .favorite : return "Add to favorites"
            case .silence  : return "Don't notify"
            case .notify   : return "Notify (even if the feed is silent)"
        }
    }

    var shortLabel: String {
        switch self {
            case .markRead : return "Mark as read"
            case .favorite : return "Favorite"
            case .silence  : return "Don't notify"
            case .notify   : return "Notify"
        }
    }

    var help: String {
        switch self {
            case .markRead : return "Matching articles arrive already read and do not notify."
            case .favorite : return "Matching articles are added to your favorites."
            case .silence  : return "Matching articles never trigger a notification."
            case .notify   : return "Matching articles always notify. Turn notifications off for the feed itself to get alerts only for these words."
        }
    }
}

nonisolated enum RuleField: String, Codable, CaseIterable, Identifiable {
    case title
    case titleAndSummary
    case author

    var id: String { rawValue }

    var label: String {
        switch self {
            case .title           : return "Title"
            case .titleAndSummary : return "Title and summary"
            case .author          : return "Author"
        }
    }
}

nonisolated struct Rule: Codable, Identifiable, Hashable {
    var id        : UUID       = UUID()
    var name      : String     = ""
    var isEnabled : Bool       = true
    var feedID    : UUID?      = nil          // nil = all feeds
    var field     : RuleField  = .title
    var terms     : String     = ""           // words separated by commas or line breaks
    var matchAll  : Bool       = false        // false = any word matches, true = all words
    var action    : RuleAction = .markRead

    /// The words, split and trimmed.
    var termList: [String] {
        terms.split(whereSeparator: { $0 == "," || $0 == "\n" })
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

nonisolated struct RuleOutcome {
    var markRead : Bool = false
    var favorite : Bool = false
    var silence  : Bool = false
    var notify   : Bool = false
}

nonisolated enum RuleStore {
    private static let key: String = "articleRules"

    static func load() -> [Rule] {
        guard let data  = UserDefaults.standard.data(forKey: key),
              let rules = try? JSONDecoder().decode([Rule].self, from: data) else { return [] }
        return rules
    }

    static func save(_ rules: [Rule]) {
        guard let data = try? JSONEncoder().encode(rules) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}

nonisolated enum RuleEngine {

    static func evaluate(title: String, summary: String?, author: String?, feedID: UUID, rules: [Rule]) -> RuleOutcome {
        var outcome: RuleOutcome = RuleOutcome()
        guard !rules.isEmpty else { return outcome }

        // Prepared lazily: the summary is HTML and only needed by some rules.
        var foldedTitle   : String?
        var foldedSummary : String?
        var foldedAuthor  : String?

        for rule in rules where rule.isEnabled {
            if let only = rule.feedID, only != feedID { continue }

            let terms: [String] = rule.termList.map(fold)
            guard !terms.isEmpty else { continue }

            let haystack: String
            switch rule.field {
                case .title:
                    if foldedTitle == nil { foldedTitle = fold(title) }
                    haystack = foldedTitle!
                case .titleAndSummary:
                    if foldedTitle   == nil { foldedTitle   = fold(title) }
                    if foldedSummary == nil { foldedSummary = fold(HTMLText.plain(summary ?? "", limit: 2000)) }
                    haystack = foldedTitle! + " " + foldedSummary!
                case .author:
                    if foldedAuthor == nil { foldedAuthor = fold(author ?? "") }
                    haystack = foldedAuthor!
            }

            let matches: Bool = rule.matchAll
                ? terms.allSatisfy { haystack.contains($0) }
                : terms.contains   { haystack.contains($0) }
            guard matches else { continue }

            switch rule.action {
                case .markRead : outcome.markRead = true
                case .favorite : outcome.favorite = true
                case .silence  : outcome.silence  = true
                case .notify   : outcome.notify   = true
            }
        }
        return outcome
    }

    /// Case- and accent-insensitive: "Café" matches "cafe".
    private static func fold(_ string: String) -> String {
        string.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}
