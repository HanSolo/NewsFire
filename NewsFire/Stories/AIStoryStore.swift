//
//  AIStoryStore.swift
//  NewsFire
//
//  Lets the digest engine (Apple Intelligence, Ollama, Anthropic or an OpenAI-compatible
//  server) decide which articles report the same event.
//
//  How it works: new articles are processed oldest first, in small batches. For each batch the
//  model gets the headlines of the existing recent stories and the headlines (plus a short
//  excerpt) of the new articles, and answers one line per article: it joins story S3, joins an
//  earlier article of the same batch, or starts a new story. Every article is decided once. The
//  decision is kept in a small file, so groups stay stable and only new articles cost model calls.
//
//  Until an article has been decided, the word-based grouping (StoryClusterer) is used for it.
//

import Foundation
import Observation
import SwiftData
import FoundationModels

@MainActor
@Observable
final class AIStoryStore {

    static let shared: AIStoryStore = AIStoryStore()

    struct Progress: Equatable {
        var done  : Int
        var total : Int
    }

    /// article id -> story id (the id of the article that started the story)
    private(set) var assignments : [UUID: UUID] = [:]
    /// Counts changes of `assignments`, so views can react without comparing dictionaries.
    private(set) var revision    : Int = 0
    private(set) var progress    : Progress?
    private(set) var notice      : String?

    @ObservationIgnored private var runTask : Task<Void, Never>?
    @ObservationIgnored private var rerun   : Bool = false

    /// Only articles from this period are decided; older ones are not worth a model call.
    static let lookback    : TimeInterval = 7 * 24 * 3600
    /// A story can only grow while its newest article is at most this old compared to the new one.
    static let storyWindow : TimeInterval = 72 * 3600
    /// Upper limit of articles decided per run.
    static let maxPerRun   : Int = 300

    private init() {
        assignments = Self.loadFile()
    }

    // MARK: Running

    /// Starts checking new articles in the background. Calling it while a run is active
    /// schedules one more pass afterwards.
    func requestRun() {
        guard DigestSettings.isEnabled else {
            notice = nil
            return
        }
        if runTask != nil {
            rerun = true
            return
        }
        runTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                self.rerun = false
                await self.runOnce()
            } while self.rerun && !Task.isCancelled
            self.progress = nil
            self.runTask  = nil
        }
    }

    /// Runs a pass over the new articles and returns when it has finished. Used by the digest.
    func catchUp() async {
        requestRun()
        await runTask?.value
    }

    func cancel() {
        runTask?.cancel()
        runTask  = nil
        rerun    = false
        progress = nil
    }

    /// Forgets all decisions; the next run starts from scratch.
    func reset() {
        cancel()
        assignments = [:]
        revision   += 1
        saveFile()
    }

    // MARK: One pass

    private struct Item {
        let id      : UUID
        let title   : String
        let snippet : String
        let date    : Date
        let tokens  : Set<String>
    }

    /// An existing story offered to the model, with the number of words it shares with the new batch.
    private struct Candidate {
        let story   : UUID
        let item    : Item
        let overlap : Int
    }

    private struct Caps {
        let batch   : Int   // new articles per request
        let stories : Int   // existing stories offered per request
        let snippet : Int   // characters of excerpt per article
    }

    private static func caps(for engine: DigestEngineChoice) -> Caps {
        switch engine {
            case .apple                : return Caps(batch: 8,  stories: 25, snippet: 80)
            case .ollama               : return Caps(batch: 12, stories: 35, snippet: 120)
            case .anthropic, .openAI   : return Caps(batch: 20, stories: 60, snippet: 140)
        }
    }

    private func runOnce() async {
        guard let engine = DigestSettings.engine() else {
            notice = DigestSettings.missingStep()
            return
        }
        guard let generate = Self.generator(for: engine) else {
            notice = "Apple Intelligence isn't available right now."
            return
        }
        guard let context = AppContainer.main?.mainContext else { return }

        let caps: Caps = Self.caps(for: engine)
        notice = nil

        // Snapshot of the articles as plain values.
        let all: [Article] = (try? context.fetch(FetchDescriptor<Article>(sortBy: [SortDescriptor(\Article.published)]))) ?? []
        let cutoff: Date = Date.now.addingTimeInterval(-Self.lookback)

        // Forget decisions about articles that no longer exist.
        let known: Set<UUID> = Set(all.map(\.id))
        let kept: [UUID: UUID] = assignments.filter { known.contains($0.key) }
        if kept.count != assignments.count {
            assignments = kept
            saveFile()
        }

        var items: [Item] = []
        for article in all {
            guard let date = article.published, date >= cutoff else { continue }
            items.append(Item(id      : article.id,
                              title   : String(article.title.prefix(140)),
                              snippet : HTMLText.plain(article.summary ?? "", limit: caps.snippet),
                              date    : date,
                              tokens  : Set(StoryClusterer.tokens(article.title))))
        }

        let undecided: [Item] = items.filter { assignments[$0.id] == nil }
        let pending  : [Item] = Array(undecided.suffix(Self.maxPerRun))
        guard !pending.isEmpty else { return }

        progress = Progress(done: 0, total: pending.count)

        var index: Int = 0
        var failures: Int = 0

        batches: while index < pending.count {
            if Task.isCancelled { break }

            let batch: [Item] = Array(pending[index ..< min(index + caps.batch, pending.count)])
            index += batch.count

            // Existing stories: the newest article of each, ranked by shared words with this batch.
            var newest: [UUID: Item] = [:]
            for item in items {
                guard let story = assignments[item.id] else { continue }
                if let current = newest[story], current.date >= item.date { continue }
                newest[story] = item
            }
            var batchTokens: Set<String> = Set<String>()
            for item in batch { batchTokens.formUnion(item.tokens) }
            let batchNewest: Date = batch[batch.count - 1].date

            var candidates: [Candidate] = []
            for (storyID, lead) in newest {
                let distance: TimeInterval = abs(batchNewest.timeIntervalSince(lead.date))
                guard distance <= Self.storyWindow else { continue }
                let shared: Int = lead.tokens.intersection(batchTokens).count
                candidates.append(Candidate(story: storyID, item: lead, overlap: shared))
            }
            candidates.sort { (lhs: Candidate, rhs: Candidate) -> Bool in
                if lhs.overlap != rhs.overlap { return lhs.overlap > rhs.overlap }
                return lhs.item.date > rhs.item.date
            }
            if candidates.count > caps.stories {
                candidates.removeLast(candidates.count - caps.stories)
            }

            let storyIDs : [UUID] = candidates.map { $0.story }
            let leads    : [Item] = candidates.map { $0.item }
            let prompt   : String = Self.prompt(stories: leads, articles: batch)

            let answer: String
            do {
                answer = try await generate(Self.instructions, prompt)
            } catch is CancellationError {
                break batches
            } catch let error as OllamaError {
                if error.isConnectionProblem {
                    notice = error.localizedDescription
                    break batches
                }
                failures += 1
                if failures >= 3 { break batches }
                progress?.done += batch.count
                continue batches
            } catch let error as CloudLLMError {
                if error.isFatal {
                    notice = error.localizedDescription
                    break batches
                }
                failures += 1
                if failures >= 3 { break batches }
                progress?.done += batch.count
                continue batches
            } catch {
                // For example a refusal of the Apple model: leave these articles undecided.
                failures += 1
                if failures >= 3 { break batches }
                progress?.done += batch.count
                continue batches
            }

            let choices: [Int: Choice] = Self.parse(answer, count: batch.count, storyCount: storyIDs.count)
            for (offset, item) in batch.enumerated() {
                var story: UUID = item.id        // default: starts a new story
                switch choices[offset + 1] {
                    case .story(let number)?   : story = storyIDs[number - 1]
                    case .earlier(let number)? : story = assignments[batch[number - 1].id] ?? batch[number - 1].id
                    default                    : break
                }
                assignments[item.id] = story
            }

            progress?.done += batch.count
            revision += 1
            saveFile()
        }

        if failures > 0, notice == nil {
            notice = "Some articles couldn't be checked and will be tried again later."
        }
    }

    // MARK: Engine

    private static func generator(for engine: DigestEngineChoice) -> ((String, String) async throws -> String)? {
        switch engine {
            case .apple:
                guard SystemLanguageModel.default.isAvailable else { return nil }
                return { try await DigestModel.generateApple(instructions: $0, prompt: $1) }
            case .ollama(let host, let model):
                return { try await OllamaClient.chat(host: host, model: model, system: $0, prompt: $1) }
            case .anthropic(let model):
                return { try await AnthropicClient.message(model: model, system: $0, prompt: $1) }
            case .openAI(let host, let model):
                return { try await OpenAIClient.chat(host: host, model: model, system: $0, prompt: $1) }
        }
    }

    // MARK: Prompt and answer

    private static let instructions: String = """
    You group news headlines into stories for a news reader. \
    Two articles belong to the same story only if they report the same specific event or development. \
    Articles that merely mention the same person, company, product or topic are different stories. \
    The headlines may be in different languages; compare their meaning. \
    Use only the text you are given and answer only in the requested format.
    """

    private static func prompt(stories: [Item], articles: [Item]) -> String {
        var text: String = "EXISTING STORIES:\n"
        if stories.isEmpty {
            text += "none\n"
        } else {
            for (offset, story) in stories.enumerated() {
                text += "S\(offset + 1): \(story.title)\n"
            }
        }

        text += "\nNEW ARTICLES:\n"
        for (offset, article) in articles.enumerated() {
            let excerpt: String = article.snippet.isEmpty ? "" : " — \(article.snippet)"
            text += "N\(offset + 1): \(article.title)\(excerpt)\n"
        }

        text += """

        For every new article write exactly one line:
        N<number> = S<number>   if it reports the same event as that existing story
        N<number> = N<number>   if it reports the same event as an earlier new article (a lower number)
        N<number> = NEW         otherwise

        Write one line per new article and nothing else.
        """
        return text
    }

    enum Choice {
        case story(Int)      // 1-based number of an existing story
        case earlier(Int)    // 1-based number of an earlier article of the same batch
    }

    /// Reads lines such as "N3 = S2", "N4 = N1" or "N5 = NEW". Anything else is ignored; an article
    /// without a valid line counts as a new story. Numbers outside the offered range are ignored.
    static func parse(_ answer: String, count: Int, storyCount: Int) -> [Int: Choice] {
        var result: [Int: Choice] = [:]

        for line in answer.split(whereSeparator: \.isNewline) {
            // Skip list markers such as "- " or "1. " in front of the answer.
            var text: Substring = Substring(line.uppercased()).drop(while: { !$0.isLetter })
            guard text.first == "N" else { continue }
            text = text.dropFirst()

            let digits: Substring = text.prefix(while: \.isNumber)
            guard let number = Int(digits), (1...max(count, 1)).contains(number) else { continue }
            text = text.dropFirst(digits.count).drop(while: { " =:-–>→\t".contains($0) })

            if text.hasPrefix("NEW") { continue }      // the default

            let kind: Character? = text.first
            let target: Int? = Int(text.dropFirst().prefix(while: \.isNumber))
            guard let target else { continue }

            if kind == "S", (1...max(storyCount, 1)).contains(target), storyCount > 0 {
                result[number] = .story(target)
            } else if kind == "N", target >= 1, target < number {
                result[number] = .earlier(target)
            }
        }
        return result
    }

    // MARK: File

    private static var fileURL: URL? {
        guard let base = try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                      appropriateFor: nil, create: true) else { return nil }
        let folder: URL = base.appendingPathComponent("NewsFire", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("story-groups.json")
    }

    private static func loadFile() -> [UUID: UUID] {
        guard let url  = fileURL,
              let data = try? Data(contentsOf: url),
              let raw  = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }

        var result: [UUID: UUID] = [:]
        for (article, story) in raw {
            if let a = UUID(uuidString: article), let s = UUID(uuidString: story) { result[a] = s }
        }
        return result
    }

    private func saveFile() {
        guard let url = Self.fileURL else { return }
        var raw: [String: String] = [:]
        for (article, story) in assignments { raw[article.uuidString] = story.uuidString }
        if let data = try? JSONEncoder().encode(raw) {
            try? data.write(to: url, options: .atomic)
        }
    }
}
