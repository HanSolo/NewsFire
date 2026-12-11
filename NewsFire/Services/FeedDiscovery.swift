//
//  FeedDiscovery.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation

nonisolated struct DiscoveredFeed: Identifiable, Sendable {
    let id       : UUID = UUID()
    let feedURL  : URL
    let title    : String
    let feedType : String      // "rss", "atom", "json" — best guess
}

nonisolated enum FeedDiscoveryError: Error, LocalizedError {
    case badURL
    case fetchFailed(Error)
    case nothingFound

    var errorDescription: String? {
        switch self {
            case .badURL                 : return "Enter a valid website address."
            case .fetchFailed(let error) : return "Could not reach that site: \(error.localizedDescription)"
            case .nothingFound           : return "No feeds found at that address or its common paths."
        }
    }
}

nonisolated enum FeedDiscovery {

    /// Common feed paths tried when the page has no <link rel="alternate"> tags.
    private static let commonPaths: [String] = [
        "/feed", "/rss", "/rss.xml", "/feed.xml",
        "/atom.xml", "/index.xml", "/feed.json",
    ]

    private static let userAgent: String = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)"

    /// Only the start of a page is searched: the <link> tags live in the <head>.
    private static let maxHTMLBytes: Int = 1_000_000

    @concurrent
    static func discover(from siteURL: URL) async throws -> [DiscoveredFeed] {
        // 1. Look for advertised feed links in the HTML head.
        var pageError: Error?
        do {
            let advertised: [DiscoveredFeed] = try await advertisedFeeds(from: siteURL)
            if !advertised.isEmpty { return advertised }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            pageError = error
        }

        // 2. Fall back to probing common paths, all at once instead of one after the other.
        let candidates: [URL] = commonPaths.compactMap { candidate(for: siteURL, path: $0) }

        var found: [Int: DiscoveredFeed] = [:]
        await withTaskGroup(of: (Int, DiscoveredFeed?).self) { group in
            for (index, url) in candidates.enumerated() {
                group.addTask { (index, await probe(url)) }
            }
            for await (index, feed) in group {
                if let feed { found[index] = feed }
            }
        }
        try Task.checkCancellation()

        let ordered: [DiscoveredFeed] = found.keys.sorted().compactMap { found[$0] }
        guard !ordered.isEmpty else {
            // If the page itself couldn't be loaded, say so instead of "nothing found".
            if let pageError { throw FeedDiscoveryError.fetchFailed(pageError) }
            throw FeedDiscoveryError.nothingFound
        }
        return ordered
    }

    private static func candidate(for siteURL: URL, path: String) -> URL? {
        guard var components = URLComponents(url: siteURL, resolvingAgainstBaseURL: false) else { return nil }
        components.path     = path
        components.query    = nil
        components.fragment = nil
        return components.url
    }

    // MARK: Strategy 1 — <link rel="alternate"> tags

    @concurrent
    private static func advertisedFeeds(from siteURL: URL) async throws -> [DiscoveredFeed] {
        var request: URLRequest = URLRequest(url: siteURL)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw FeedDiscoveryError.fetchFailed(URLError(.badServerResponse))
        }

        // Relative hrefs ("/index.xml") resolve against the final URL after redirects.
        let baseURL: URL = http.url ?? siteURL

        let slice: Data = data.prefix(maxHTMLBytes)
        guard var html = String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1) else {
            throw FeedDiscoveryError.fetchFailed(URLError(.cannotDecodeContentData))
        }
        if let end = html.range(of: "</head", options: .caseInsensitive) {
            html = String(html[..<end.lowerBound])
        }

        // Extract every <link ...> tag, then pick the feed-ish ones.
        let tagRegex: NSRegularExpression = try NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: .caseInsensitive)
        let nsHTML: NSString = html as NSString
        let tags: [NSTextCheckingResult] = tagRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        var results: [DiscoveredFeed] = []
        var seen: Set<URL> = Set<URL>()

        for match in tags {
            let tag: String = nsHTML.substring(with: match.range)
            let attrs: [String: String] = parseAttributes(of: tag)

            let rel: String = attrs["rel"]?.lowercased()  ?? ""
            let type: String = attrs["type"]?.lowercased() ?? ""
            guard rel.contains("alternate"),
                  let href = attrs["href"], !href.isEmpty,
                  let url  = URL(string: href, relativeTo: baseURL)?.absoluteURL,
                  seen.insert(url).inserted else { continue }

            let feedType: String
            if type.contains("rss")       { feedType = "rss" }
            else if type.contains("atom") { feedType = "atom" }
            else if type.contains("json") { feedType = "json" }
            else { continue }   // skip non-feed alternates (search, etc.)

            let title: String = attrs["title"].flatMap { $0.isEmpty ? nil : $0 } ?? url.absoluteString
            results.append(DiscoveredFeed(feedURL: url, title: title, feedType: feedType))
        }
        return results
    }

    /// Extracts key/value attributes from a raw tag string. Handles "double", 'single' and
    /// unquoted values, and empty values such as crossorigin="".
    private static func parseAttributes(of tag: String) -> [String: String] {
        guard let regex = try? NSRegularExpression(
            pattern: #"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))"#
        ) else { return [:] }

        let nsTag: NSString = tag as NSString
        var attrs: [String: String] = [:]

        for match in regex.matches(in: tag, range: NSRange(location: 0, length: nsTag.length)) {
            let name: String = nsTag.substring(with: match.range(at: 1)).lowercased()

            // Exactly one of the groups 2…4 took part in the match; the others report NSNotFound.
            var value: String = ""
            for group in 2...4 {
                let range: NSRange = match.range(at: group)
                if range.location != NSNotFound {
                    value = nsTag.substring(with: range)
                    break
                }
            }
            attrs[name] = decodeEntities(value)
        }
        return attrs
    }

    private static func decodeEntities(_ text: String) -> String {
        guard text.contains("&") else { return text }
        return text
            .replacingOccurrences(of: "&#038;", with: "&")
            .replacingOccurrences(of: "&#38;",  with: "&")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;",  with: "'")
            .replacingOccurrences(of: "&lt;",   with: "<")
            .replacingOccurrences(of: "&gt;",   with: ">")
            .replacingOccurrences(of: "&amp;",  with: "&")      // last, so "&amp;lt;" stays "&lt;"
    }

    // MARK: Strategy 2 — probe common paths

    @concurrent
    private static func probe(_ url: URL) async -> DiscoveredFeed? {
        var request: URLRequest = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty else { return nil }

            // Quick sanity check: does the body look like a feed?
            let head: String = String(decoding: data.prefix(2048), as: UTF8.self)
            let looksLikeFeed: Bool = head.contains("<rss")
                || head.contains("<feed")
                || head.contains("\"items\"")
                || head.contains("jsonfeed")
            guard looksLikeFeed else { return nil }

            let feedType: String
            if head.contains("\"items\"") || head.contains("jsonfeed") {
                feedType = "json"
            } else if head.contains("<feed") {
                feedType = "atom"
            } else {
                feedType = "rss"
            }

            return DiscoveredFeed(feedURL: url, title: url.absoluteString, feedType: feedType)
        } catch {
            return nil
        }
    }
}
