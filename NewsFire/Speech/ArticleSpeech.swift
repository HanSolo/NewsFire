//
//  ArticleSpeech.swift
//  NewsFire
//
//  Turns an article into text for the speech synthesizer: the title, then the article in chunks of
//  a few sentences, so that pausing and stopping react quickly.
//

import Foundation
import NaturalLanguage

nonisolated enum ArticleSpeech {
    static let chunkLength: Int = 400

    static func text(title: String, html: String) -> String {
        let body: String = HTMLText.plain(html, limit: 40_000)
        var lines: [String] = [title]
        guard !body.isEmpty else { return title }

        var chunk: String = ""
        let tokenizer: NLTokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = body
        tokenizer.enumerateTokens(in: body.startIndex..<body.endIndex) { (range: Range<String.Index>, _: NLTokenizer.Attributes) -> Bool in
            let sentence: String = String(body[range]).trimmingCharacters(in: .whitespacesAndNewlines)
            if sentence.isEmpty { return true }
            if !chunk.isEmpty, chunk.count + sentence.count > chunkLength {
                lines.append(chunk)
                chunk = ""
            }
            chunk += (chunk.isEmpty ? "" : " ") + sentence
            return true
        }
        if !chunk.isEmpty { lines.append(chunk) }
        return lines.joined(separator: "\n")
    }
}
