//
//  DigestEngine.swift
//  NewsFire
//
//  Builds a "what happened" digest for all feeds, one group or one feed.
//
//  With Apple Intelligence enabled the headlines are summarized on-device in
//  several small steps (the model's context window is only 4096 tokens for input
//  and output together). Without it, the digest is a list of recurring topics
//  and headlines grouped by feed, which needs no model at all.
//

import Foundation
import FoundationModels
import Observation
import SwiftData

// MARK: - Types

nonisolated enum DigestScope: Codable, Hashable {
    case all
    case folder(UUID)
    case feed(UUID)
}

nonisolated enum DigestPeriod: String, CaseIterable, Identifiable {
    case day
    case threeDays
    case week

    var id: String { rawValue }

    var label: String {
        switch self {
            case .day       : return "Last 24 hours"
            case .threeDays : return "Last 3 days"
            case .week      : return "Last 7 days"
        }
    }

    /// Used inside prompts: "from the last 24 hours".
    var phrase: String {
        switch self {
            case .day       : return "from the last 24 hours"
            case .threeDays : return "from the last 3 days"
            case .week      : return "from the last 7 days"
        }
    }

    var hours: Double {
        switch self {
            case .day       : return 24
            case .threeDays : return 72
            case .week      : return 168
        }
    }
}

nonisolated struct DigestItem: Identifiable, Hashable {
    let id        : UUID
    let title     : String
    let feedID    : UUID
    let feedTitle : String
    let published : Date?
    let snippet   : String
}

nonisolated struct DigestResult {
    var summary     : String?
    var notice      : String?
    var topics      : [String]
    var items       : [DigestItem]
    var usedAI      : Bool
    var generatedAt : Date
}

// MARK: - Model

@MainActor
@Observable
final class DigestModel {
    private(set) var result    : DigestResult?
    private(set) var isWorking : Bool   = false
    private(set) var phase     : String = ""

    @ObservationIgnored private var cache: [String: DigestResult] = [:]
    @ObservationIgnored private var generation = 0

    /// Newest articles looked at, and how long a cached digest stays valid.
    private static let maxItemsForAI = 90
    private static let cacheLifetime : TimeInterval = 30 * 60
    private static let chunkBudget   = 2800      // characters per request, see the context window note above

    func load(scope: DigestScope, period: DigestPeriod, scopeName: String, useAI: Bool, context: ModelContext, force: Bool) async {
        generation += 1
        let myGeneration = generation

        let items = gather(scope: scope, period: period, context: context)
        let key   = "\(scope)|\(period.rawValue)|\(useAI)|\(items.count)|\(items.first?.id.uuidString ?? "-")"

        if !force, let cached = cache[key], Date.now.timeIntervalSince(cached.generatedAt) < Self.cacheLifetime {
            result    = cached
            isWorking = false
            return
        }

        isWorking = true
        phase     = "Looking at \(items.count) article\(items.count == 1 ? "" : "s")…"
        defer { if myGeneration == generation { isWorking = false } }

        let topics = TopicExtractor.topTopics(from: items.map(\.title))
        var summary: String?
        var notice : String?

        if useAI, !items.isEmpty {
            (summary, notice) = await summarize(items: items, scopeName: scopeName, period: period, myGeneration: myGeneration)
        }

        // A newer request replaced this one (scope or period changed meanwhile).
        guard myGeneration == generation, !Task.isCancelled else { return }

        let finished = DigestResult(summary: summary, notice: notice, topics: topics, items: items, usedAI: summary != nil, generatedAt: .now)
        cache[key] = finished
        result     = finished
    }

    // MARK: Gathering

    private func gather(scope: DigestScope, period: DigestPeriod, context: ModelContext) -> [DigestItem] {
        let cutoff = Date.now.addingTimeInterval(-period.hours * 3600)

        var descriptor = FetchDescriptor<Article>(sortBy: [SortDescriptor(\Article.published, order: .reverse)])
        descriptor.fetchLimit = 800
        let articles = (try? context.fetch(descriptor)) ?? []

        var items: [DigestItem] = []
        for article in articles {
            guard let published = article.published, published >= cutoff, let feed = article.feed else { continue }

            switch scope {
                case .all:
                    break
                case .folder(let id):
                    guard feed.folder?.id == id else { continue }
                case .feed(let id):
                    guard feed.id == id else { continue }
            }

            items.append(DigestItem(id: article.id, title: article.title, feedID: feed.id, feedTitle: feed.title, published: published, snippet: HTMLText.plain(article.summary ?? article.contentHTML ?? "", limit: 140)))
        }
        return items
    }

    // MARK: Summarizing (Apple Intelligence)

    private func summarize(items: [DigestItem], scopeName: String, period: DigestPeriod, myGeneration: Int) async -> (String?, String?) {
        let model = SystemLanguageModel.default
        guard model.isAvailable else {
            return (nil, "Apple Intelligence isn't available right now.")
        }

        let language     = Self.languageName(for: model)
        let instructions = """
        You write short news briefings for the reader of a news reader app. \
        Use only the facts in the text you are given and never invent details. \
        Write in \(language). Plain text only: no markdown, no headings, no emoji. \
        Every point is one line that starts with "• ".
        """

        let picked = Self.diversified(items, limit: Self.maxItemsForAI)
        let lines  = picked.map { item -> String in
            let title = String(item.title.prefix(140))
            return item.snippet.isEmpty ? "- \(title)" : "- \(title) — \(item.snippet)"
        }

        // Step 1: summarize batches of headlines.
        let batches = Self.chunk(lines, budget: Self.chunkBudget)
        var partials: [String] = []
        var filtered = 0
        var failed   = 0

        for (index, batch) in batches.enumerated() {
            guard myGeneration == generation, !Task.isCancelled else { return (nil, nil) }
            phase = batches.count == 1 ? "Writing the briefing…" : "Reading stories (\(index + 1) of \(batches.count))…"

            let prompt = """
            Below are headlines with short descriptions from \(scopeName), \(period.phrase). \
            Write a briefing of at most 4 points covering the main stories. Merge items about the same story.

            \(batch.joined(separator: "\n"))
            """
            do {
                partials.append(try await generate(instructions: instructions, prompt: prompt))
            } catch let error as LanguageModelSession.GenerationError {
                switch error {
                    case .guardrailViolation : filtered += 1
                    default                  : failed   += 1
                }
            } catch {
                failed += 1
            }
        }

        guard !partials.isEmpty else {
            return (nil, "The on-device model couldn't summarize these articles, so here is the quick digest instead.")
        }

        // Step 2: merge partial briefings until one is left. Each merge request
        // stays within the same size budget as step 1.
        var current = partials
        var rounds  = 0
        while current.count > 1, rounds < 3 {
            guard myGeneration == generation, !Task.isCancelled else { return (nil, nil) }
            phase = "Putting it together…"

            var merged: [String] = []
            for group in Self.chunk(current, budget: Self.chunkBudget) {
                if group.count == 1 {
                    merged.append(group[0])
                    continue
                }
                let prompt = """
                Below are partial briefings for \(scopeName), \(period.phrase). \
                Combine them into one briefing of at most 6 points. Merge duplicates and drop minor items. Do not add anything new.

                \(group.joined(separator: "\n"))
                """
                if let combined = try? await generate(instructions: instructions, prompt: prompt) {
                    merged.append(combined)
                } else {
                    merged.append(group.joined(separator: "\n"))
                }
            }
            if merged.count >= current.count { current = [merged.joined(separator: "\n")]; break }
            current = merged
            rounds += 1
        }

        var notice: String?
        if filtered > 0 {
            notice = "Some stories were left out because Apple's on-device safety filter blocked them."
        } else if failed > 0 {
            notice = "Some stories could not be summarized."
        }
        return (current.joined(separator: "\n"), notice)
    }

    /// A fresh session per request: the 4096-token window is per session,
    /// and a session also remembers everything it has said before.
    private func generate(instructions: String, prompt: String) async throws -> String {
        let session  = LanguageModelSession(instructions: instructions)
        let response = try await session.respond(to: prompt, options: GenerationOptions(temperature: 0.3))
        return response.content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Helpers

    /// The language the briefing is written in: the Mac's language if the model supports it, otherwise English.
    private static func languageName(for model: SystemLanguageModel) -> String {
        let locale = Locale.current
        guard model.supportsLocale(locale),
              let code = locale.language.languageCode?.identifier,
              let name = Locale(identifier: "en").localizedString(forLanguageCode: code) else {
            return "English"
        }
        return name
    }

    /// Takes the newest items round-robin from every feed, so one busy feed can't crowd out the others.
    static func diversified(_ items: [DigestItem], limit: Int) -> [DigestItem] {
        guard items.count > limit else { return items }

        var queues: [[DigestItem]] = []
        var index : [UUID: Int]    = [:]
        for item in items {
            if let position = index[item.feedID] {
                queues[position].append(item)
            } else {
                index[item.feedID] = queues.count
                queues.append([item])
            }
        }

        var picked: [DigestItem] = []
        var round = 0
        while picked.count < limit {
            var tookAny = false
            for queue in queues where round < queue.count && picked.count < limit {
                picked.append(queue[round])
                tookAny = true
            }
            if !tookAny { break }
            round += 1
        }
        return picked
    }

    /// Splits lines into batches of at most `budget` characters (a single longer line gets its own batch).
    static func chunk(_ lines: [String], budget: Int) -> [[String]] {
        var batches : [[String]] = []
        var current : [String]   = []
        var size    = 0

        for line in lines {
            if !current.isEmpty, size + line.count > budget {
                batches.append(current)
                current = []
                size    = 0
            }
            current.append(line)
            size += line.count + 1
        }
        if !current.isEmpty { batches.append(current) }
        return batches
    }
}
