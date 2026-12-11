//
//  AskModel.swift
//  NewsFire
//
//  "Ask your feeds": a question is answered from the articles on this Mac, in two steps.
//
//  1. Selecting: the language model reads the headlines of recent articles in batches and says which
//     ones help answer the question. It judges by meaning, so this also works across languages and
//     for articles that use different words than the question.
//  2. Answering: the model gets the selected articles with short excerpts and writes the answer from
//     them only, citing them as [1], [2], ...
//
//  Nothing is stored. The same engines and consent rules as the digest apply.
//

import Foundation
import FoundationModels
import Observation
import SwiftData

// MARK: - Types

nonisolated enum AskPeriod: String, CaseIterable, Identifiable {
    case week
    case twoWeeks
    case month

    var id: String { rawValue }

    var label: String {
        switch self {
            case .week     : return "Last 7 days"
            case .twoWeeks : return "Last 14 days"
            case .month    : return "Last 30 days"
        }
    }

    var days: Double {
        switch self {
            case .week     : return 7
            case .twoWeeks : return 14
            case .month    : return 30
        }
    }
}

nonisolated struct AskCandidate: Identifiable, Hashable, Sendable {
    let id        : UUID
    let title     : String
    let feedTitle : String
    let published : Date?
    let snippet   : String
    let link      : URL?
}

/// An article the answer is based on. `number` is the number used for citations.
nonisolated struct AskSource: Identifiable, Hashable, Sendable {
    let number    : Int
    let id        : UUID
    let title     : String
    let feedTitle : String
    let published : Date?
}

nonisolated struct AskAnswer: Sendable {
    var question    : String
    var text        : String?
    var sources     : [AskSource]
    var notice      : String?
    var checked     : Int               // how many headlines the model looked at
    var engine      : DigestEngineChoice
}

// MARK: - Model

@MainActor
@Observable
final class AskModel {
    var isWorking : Bool        = false
    var phase     : String      = ""
    var answer    : AskAnswer?

    @ObservationIgnored private var generation: Int = 0
    @ObservationIgnored private var task: Task<Void, Never>?

    func cancel() {
        generation += 1
        task?.cancel()
        task      = nil
        isWorking = false
    }

    func ask(question: String, period: AskPeriod, engine: DigestEngineChoice, context: ModelContext) {
        cancel()
        let text: String = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }

        let myGeneration: Int = generation
        let candidates: [AskCandidate] = Self.gather(period: period, engine: engine, context: context)

        answer    = nil
        isWorking = true
        phase     = "Looking at \(candidates.count) headline\(candidates.count == 1 ? "" : "s")…"

        task = Task { [weak self] in
            guard let self else { return }
            let result: AskAnswer = await self.run(question: text, candidates: candidates, period: period, engine: engine, myGeneration: myGeneration)
            guard myGeneration == self.generation, !Task.isCancelled else { return }
            self.answer    = result
            self.isWorking = false
        }
    }

    // MARK: Gathering

    /// The newest articles of the period, as many as the engine can look through in reasonable time.
    private static func gather(period: AskPeriod, engine: DigestEngineChoice, context: ModelContext) -> [AskCandidate] {
        let cutoff: Date = Date.now.addingTimeInterval(-period.days * 86_400)

        var descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(sortBy: [SortDescriptor(\Article.published, order: .reverse)])
        descriptor.fetchLimit = 3000
        let articles: [Article] = (try? context.fetch(descriptor)) ?? []

        let limit: Int = lookLimit(for: engine)
        var result: [AskCandidate] = []
        for article in articles {
            guard let published = article.published, published >= cutoff, let feed = article.feed else { continue }
            let source: String = article.summary ?? article.contentHTML ?? ""
            result.append(AskCandidate(id: article.id, title: article.title, feedTitle: feed.title, published: published,
                                       snippet: HTMLText.plain(source, limit: excerptLength(for: engine)), link: article.link))
            if result.count >= limit { break }
        }
        return result
    }

    /// How many headlines are looked through: every batch is one model call.
    static func lookLimit(for engine: DigestEngineChoice) -> Int {
        switch engine {
            case .apple              : return 150
            case .ollama             : return 300
            case .anthropic, .openAI : return 500
        }
    }

    /// How many articles the answer is written from.
    static func sourceLimit(for engine: DigestEngineChoice) -> Int {
        switch engine {
            case .apple              : return 6
            case .ollama             : return 10
            case .anthropic, .openAI : return 16
        }
    }

    static func excerptLength(for engine: DigestEngineChoice) -> Int {
        switch engine {
            case .apple              : return 280
            case .ollama             : return 500
            case .anthropic, .openAI : return 800
        }
    }

    // MARK: Running

    private func run(question: String, candidates: [AskCandidate], period: AskPeriod, engine: DigestEngineChoice, myGeneration: Int) async -> AskAnswer {
        var result: AskAnswer = AskAnswer(question: question, text: nil, sources: [], notice: nil, checked: candidates.count, engine: engine)

        guard !candidates.isEmpty else {
            result.notice = "There are no articles from the \(period.label.lowercased()) to look through."
            return result
        }

        let language: String
        let generate: (String, String) async throws -> String

        switch engine {
            case .apple:
                let model: SystemLanguageModel = SystemLanguageModel.default
                guard model.isAvailable else {
                    result.notice = "Apple Intelligence isn't available right now."
                    return result
                }
                language = DigestModel.languageName(for: model)
                generate = { (instructions: String, prompt: String) async throws -> String in
                    try await DigestModel.generateApple(instructions: instructions, prompt: prompt)
                }
            case .ollama(let host, let name):
                language = DigestModel.languageName(for: nil)
                generate = { (instructions: String, prompt: String) async throws -> String in
                    try await OllamaClient.chat(host: host, model: name, system: instructions, prompt: prompt)
                }
            case .anthropic(let name):
                language = DigestModel.languageName(for: nil)
                generate = { (instructions: String, prompt: String) async throws -> String in
                    try await AnthropicClient.message(model: name, system: instructions, prompt: prompt)
                }
            case .openAI(let host, let name):
                language = DigestModel.languageName(for: nil)
                generate = { (instructions: String, prompt: String) async throws -> String in
                    try await OpenAIClient.chat(host: host, model: name, system: instructions, prompt: prompt)
                }
        }

        let cap: Int = Self.sourceLimit(for: engine)

        do {
            // Step 1: which articles help? Batches of headlines, then one more round if there are too many.
            var selected: [AskCandidate] = try await select(from: candidates, question: question, perBatch: min(cap, 8), engine: engine, generate: generate, myGeneration: myGeneration, label: "Looking through headlines")
            guard myGeneration == generation, !Task.isCancelled else { return result }

            if selected.count > cap {
                selected = try await select(from: selected, question: question, perBatch: cap, engine: engine, generate: generate, myGeneration: myGeneration, label: "Narrowing down")
                guard myGeneration == generation, !Task.isCancelled else { return result }
            }
            if selected.count > cap { selected = Array(selected.prefix(cap)) }

            guard !selected.isEmpty else {
                result.notice = "None of the \(candidates.count) headlines from the \(period.label.lowercased()) seem to help with this question."
                return result
            }

            // Step 2: write the answer from the selected articles only.
            phase = "Writing the answer from \(selected.count) article\(selected.count == 1 ? "" : "s")…"
            let sourced: [(AskSource, AskCandidate)] = Self.number(selected, engine: engine)
            var sources: [AskSource] = []
            for pair in sourced { sources.append(pair.0) }

            let instructions: String = """
            You answer questions about the news for the reader of a news reader app. \
            Use only the numbered articles you are given and never add facts from elsewhere. \
            Write in \(language), no matter which language the articles use. \
            Plain text only: no markdown, no headings, no emoji. Keep it short: at most 6 sentences, or a few lines starting with "• " if the question asks for a list. \
            Cite the articles you use with their numbers in square brackets, such as [2], right after the statement. \
            If the articles do not answer the question, say so plainly instead of guessing. \
            If the articles disagree, say that and cite each side.
            """
            let prompt: String = Self.answerPrompt(question: question, sourced: sourced)

            let text: String = try await generate(instructions, prompt)
            guard myGeneration == generation, !Task.isCancelled else { return result }

            result.text    = text
            result.sources = sources
            return result

        } catch let error as OllamaError {
            result.notice = error.localizedDescription
        } catch let error as CloudLLMError {
            result.notice = error.localizedDescription
        } catch {
            result.notice = "The model couldn't answer this. Apple's on-device safety filter may have blocked it. Try rephrasing the question."
        }
        return result
    }

    // MARK: Step 1: selecting

    private func select(from list: [AskCandidate], question: String, perBatch: Int, engine: DigestEngineChoice,
                        generate: (String, String) async throws -> String, myGeneration: Int, label: String) async throws -> [AskCandidate] {
        let instructions: String = """
        You select news headlines that help answer a question. \
        Headlines can be in different languages: judge by meaning, not by matching words. \
        Select a headline only if the article probably contains information that helps answer the question. \
        Answer only in the requested format.
        """

        // Lines of "n. [Feed, 10.12.] Title", packed into batches that fit the engine's window.
        var lines: [String] = []
        for (offset, item) in list.enumerated() {
            lines.append(Self.headlineLine(number: offset + 1, item: item))
        }
        let budget: Int = max(engine.chunkBudget - 900, 1200)

        var ranges: [Range<Int>] = []
        var start: Int = 0
        var used: Int  = 0
        for (offset, line) in lines.enumerated() {
            if used + line.count > budget, offset > start {
                ranges.append(start..<offset)
                start = offset
                used  = 0
            }
            used += line.count + 1
        }
        if start < lines.count { ranges.append(start..<lines.count) }

        // (position within its batch, index in `list`): better ranks first, then newer articles.
        var picked: [(rank: Int, index: Int)] = []
        var failures: Int = 0

        for (batchNumber, range) in ranges.enumerated() {
            guard myGeneration == generation, !Task.isCancelled else { return [] }
            phase = ranges.count == 1 ? "\(label)…" : "\(label) (\(batchNumber + 1) of \(ranges.count))…"

            var text: String = "QUESTION: \(question)\n\nHEADLINES:\n"
            for index in range { text += lines[index] + "\n" }
            text += """

            Which headlines help answer the question? Write the numbers of at most \(perBatch) headlines, \
            separated by commas, the most helpful first. Write NONE if no headline helps. \
            Write only numbers or NONE.
            """

            let answer: String
            do {
                answer = try await generate(instructions, text)
            } catch let error as OllamaError where error.isConnectionProblem {
                throw error
            } catch let error as CloudLLMError where error.isFatal {
                throw error
            } catch {
                // A refusal or a hiccup in one batch: skip it, but give up if it keeps happening.
                failures += 1
                if failures >= 3 { throw error }
                continue
            }

            let numbers: [Int] = Self.parseNumbers(answer, count: list.count, within: range)
            for (rank, number) in numbers.prefix(perBatch).enumerated() {
                picked.append((rank: rank, index: number - 1))
            }
        }

        picked.sort { (lhs: (rank: Int, index: Int), rhs: (rank: Int, index: Int)) -> Bool in
            lhs.rank != rhs.rank ? lhs.rank < rhs.rank : lhs.index < rhs.index
        }
        var seen: Set<Int> = Set<Int>()
        var result: [AskCandidate] = []
        for entry in picked where seen.insert(entry.index).inserted {
            result.append(list[entry.index])
        }
        return result
    }

    private static let shortDate: DateFormatter = {
        let formatter: DateFormatter = DateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("dMMM")
        return formatter
    }()

    private static func headlineLine(number: Int, item: AskCandidate) -> String {
        let date: String = item.published.map { shortDate.string(from: $0) } ?? "?"
        let feed: String = String(item.feedTitle.prefix(22))
        return "\(number). [\(feed), \(date)] \(item.title.prefix(130))"
    }

    /// Reads "3, 7, 12" (or "3 7 12", "1. 4") from the first line that contains digits. Numbers outside the
    /// batch are ignored, so a confused answer cannot select articles that were not shown.
    static func parseNumbers(_ answer: String, count: Int, within range: Range<Int>) -> [Int] {
        for line in answer.split(whereSeparator: \.isNewline) {
            guard line.contains(where: \.isNumber), line.count <= 200 else { continue }

            var result: [Int] = []
            var seen: Set<Int> = Set<Int>()
            var digits: String = ""

            func flush() {
                if let number = Int(digits), number >= 1, number <= count, range.contains(number - 1), seen.insert(number).inserted {
                    result.append(number)
                }
                digits = ""
            }
            for character in line {
                if character.isNumber { digits.append(character) } else { flush() }
            }
            flush()
            return result
        }
        return []
    }

    // MARK: Step 2: answering

    /// Numbers the selected articles and keeps as many as fit into the engine's window.
    private static func number(_ selected: [AskCandidate], engine: DigestEngineChoice) -> [(AskSource, AskCandidate)] {
        let budget: Int = max(engine.chunkBudget - 700, 1500)
        var used: Int   = 0
        var result: [(AskSource, AskCandidate)] = []

        for item in selected {
            let size: Int = item.title.count + item.snippet.count + item.feedTitle.count + 40
            if used + size > budget, !result.isEmpty { break }
            used += size
            let source: AskSource = AskSource(number: result.count + 1, id: item.id, title: item.title, feedTitle: item.feedTitle, published: item.published)
            result.append((source, item))
        }
        return result
    }

    private static func answerPrompt(question: String, sourced: [(AskSource, AskCandidate)]) -> String {
        var text: String = "QUESTION: \(question)\n\nARTICLES:\n"
        for (source, item) in sourced {
            let date: String = item.published.map { shortDate.string(from: $0) } ?? "undated"
            text += "[\(source.number)] \(item.title) (\(item.feedTitle), \(date))\n"
            if !item.snippet.isEmpty { text += "\(item.snippet)\n" }
            text += "\n"
        }
        text += "Answer the question from these articles only, citing them by number."
        return text
    }

    // MARK: Citations

    /// Turns "[2]" and "[1, 3]" in the answer into links to the articles; everything else is shown as plain text.
    static func attributed(_ text: String, sources: [AskSource]) -> AttributedString {
        var ids: [Int: UUID] = [:]
        for source in sources { ids[source.number] = source.id }

        guard let regex = try? NSRegularExpression(pattern: "\\[\\s*(\\d+(?:\\s*[,;]\\s*\\d+)*)\\s*\\]") else {
            return AttributedString(text)
        }

        let ns: NSString = text as NSString
        var markdown: String = ""
        var cursor: Int = 0

        for match in regex.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            markdown += escape(ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            cursor = match.range.location + match.range.length

            let inside: String = ns.substring(with: match.range(at: 1))
            var parts: [String] = []
            for piece in inside.split(whereSeparator: { $0 == "," || $0 == ";" }) {
                let digits: String = piece.trimmingCharacters(in: .whitespaces)
                if let number = Int(digits), let id = ids[number] {
                    parts.append("[\\[\(number)\\]](newsfire://article/\(id.uuidString))")
                }
            }
            // A number that is not one of the sources is shown as it was written.
            markdown += parts.isEmpty ? escape(ns.substring(with: match.range)) : parts.joined(separator: " ")
        }
        markdown += escape(ns.substring(from: cursor))

        let options: AttributedString.MarkdownParsingOptions = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: markdown, options: options)) ?? AttributedString(text)
    }

    /// A backslash in front of any ASCII punctuation is shown as that character in Markdown.
    private static func escape(_ text: String) -> String {
        var result: String = ""
        for character in text {
            if character.isASCII, character.isPunctuation || character.isSymbol { result.append("\\") }
            result.append(character)
        }
        return result
    }
}
