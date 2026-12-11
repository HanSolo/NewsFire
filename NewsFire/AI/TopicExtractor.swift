//
//  TopicExtractor.swift
//  NewsFire
//

import Foundation
import NaturalLanguage

/// Finds the words that keep coming up in a set of headlines. Works on every Mac
/// (no Apple Intelligence needed) and is the basis of the non-AI digest.
nonisolated enum TopicExtractor {

    static func topTopics(from titles: [String], limit: Int = 8) -> [String] {
        var counts: [String: (display: String, count: Int)] = [:]

        for title in titles where !title.isEmpty {
            let tagger: NLTagger = NLTagger(tagSchemes: [.lexicalClass])
            tagger.string = title

            let options: NLTagger.Options = [.omitPunctuation, .omitWhitespace, .joinNames]
            tagger.enumerateTags(in: title.startIndex..<title.endIndex, unit: .word, scheme: .lexicalClass, options: options) { tag, range in
                guard tag == .noun else { return true }

                let word: String = String(title[range])
                guard word.count >= 3, word.rangeOfCharacter(from: .letters) != nil else { return true }

                let key: String = word.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
                var entry: (display: String, count: Int) = counts[key] ?? (display: word, count: 0)
                entry.count += 1
                counts[key] = entry
                return true
            }
        }

        return counts.values
            .filter { $0.count >= 2 }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.display < $1.display }
            .prefix(limit)
            .map { $0.display }
    }
}
