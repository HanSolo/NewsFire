//
//  HTMLText.swift
//  NewsFire
//

import Foundation

/// Turns feed markup into short plain text for list previews and notifications.
nonisolated enum HTMLText {

    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'",
        "nbsp": " ", "hellip": "…", "mdash": "—", "ndash": "–",
        "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "copy": "©", "reg": "®", "trade": "™", "laquo": "«",
        "raquo": "»", "euro": "€", "bull": "•", "middot": "·"
    ]

    /// Strips tags, decodes entities, collapses whitespace and truncates.
    /// Only the head of very long HTML is looked at, so this stays cheap in lists.
    static func plain(_ source: String, limit: Int = 240) -> String {
        guard !source.isEmpty else { return "" }

        var text: String = String(source.prefix(limit * 8))
        text = text.replacingOccurrences(of: "<[^>]*>", with: " ", options: .regularExpression)
        text = text.replacingOccurrences(of: "<[^>]*$", with: " ", options: .regularExpression)
        text = decodeEntities(text)
        text = text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(text.prefix(limit))
    }

    /// Decodes numeric (`&#8217;`, `&#x2019;`) and the most common named entities.
    static func decodeEntities(_ string: String) -> String {
        guard string.contains("&"),
              let regex = try? NSRegularExpression(pattern: "&(#[0-9]+|#[xX][0-9A-Fa-f]+|[A-Za-z]+);")
        else { return string }

        let ns: NSString = string as NSString
        var result: String = ""
        var cursor: Int = 0

        for match in regex.matches(in: string, range: NSRange(location: 0, length: ns.length)) {
            result += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))

            let token: String = ns.substring(with: match.range(at: 1))
            var replacement: String?

            if token.hasPrefix("#x") || token.hasPrefix("#X") {
                replacement = UInt32(token.dropFirst(2), radix: 16)
                    .flatMap(Unicode.Scalar.init)
                    .map { String(Character($0)) }
            } else if token.hasPrefix("#") {
                replacement = UInt32(token.dropFirst(1))
                    .flatMap(Unicode.Scalar.init)
                    .map { String(Character($0)) }
            } else {
                replacement = named[token]
            }

            result += replacement ?? ns.substring(with: match.range)
            cursor  = match.range.location + match.range.length
        }

        result += ns.substring(from: cursor)
        return result
    }
}
