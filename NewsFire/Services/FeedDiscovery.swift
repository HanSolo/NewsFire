//
//  FeedDiscovery.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation

struct DiscoveredFeed: Identifiable {
    let id       : UUID = UUID()
    let feedURL  : URL
    let title    : String
    let feedType : String      // "rss", "atom", "json" — best guess
}

enum FeedDiscoveryError: Error, LocalizedError {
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

enum FeedDiscovery {

    /// Common feed paths tried when the page has no <link rel="alternate"> tags.
    private static let commonPaths = [
        "/feed", "/rss", "/rss.xml", "/feed.xml",
        "/atom.xml", "/index.xml", "/feed.json",
    ]

    static func discover(from siteURL: URL) async throws -> [DiscoveredFeed] {
        // 1. Look for advertised feed links in the HTML head.
        if let advertised = try? await advertisedFeeds(from: siteURL),
           !advertised.isEmpty {
            return advertised
        }

        // 2. Fall back to probing common paths.
        var found: [DiscoveredFeed] = []
        for path in commonPaths {
            guard var components = URLComponents(url: siteURL, resolvingAgainstBaseURL: false)
            else { continue }
            components.path = path
            components.query = nil
            components.fragment = nil
            guard let candidate = components.url else { continue }

            if let feed = await probe(candidate) {
                found.append(feed)
            }
        }

        if found.isEmpty {
            throw FeedDiscoveryError.nothingFound
        }
        return found
    }

    // MARK: Strategy 1 — <link rel="alternate"> tags

    private static func advertisedFeeds(from siteURL: URL) async throws -> [DiscoveredFeed] {
        var request = URLRequest(url: siteURL)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 20

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw FeedDiscoveryError.fetchFailed(URLError(.badServerResponse))
        }

        // Relative hrefs ("/index.xml") resolve against the final URL after redirects.
        let baseURL = http.url ?? siteURL

        guard let html = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw FeedDiscoveryError.fetchFailed(URLError(.cannotDecodeContentData))
        }

        // Extract every <link ...> tag, then pick the feed-ish ones.
        var results: [DiscoveredFeed] = []
        let tagRegex = try NSRegularExpression(pattern: #"<link\b[^>]*>"#, options: .caseInsensitive)
        let nsHTML   = html as NSString
        let tags     = tagRegex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))

        for match in tags {
            let tag = nsHTML.substring(with: match.range)
            guard let attrs = parseAttributes(of: tag) else { continue }

            let rel  = attrs["rel"]?.lowercased() ?? ""
            let type = attrs["type"]?.lowercased() ?? ""
            guard rel.contains("alternate"),
                  let href = attrs["href"],
                  let url = URL(string: href, relativeTo: baseURL)?.absoluteURL else { continue }

            let feedType: String
            if type.contains("rss") { feedType = "rss" }
            else if type.contains("atom") { feedType = "atom" }
            else if type.contains("json") { feedType = "json" }
            else { continue }   // skip non-feed alternates (search, etc.)

            results.append(DiscoveredFeed(feedURL: url, title: attrs["title"] ?? url.absoluteString, feedType: feedType))
        }
        return results
    }

    /// Extracts key/value attributes from a raw tag string.
    private static func parseAttributes(of tag: String) -> [String: String]? {
        var attrs: [String: String] = [:]
        // name="value" or name='value'
        let regex = try? NSRegularExpression(pattern: #"(\w+)\s*=\s*("([^"]*)"|'([^']*)')"#, options: .caseInsensitive)
        guard let regex else { return nil }
        let nsTag   = tag as NSString
        let matches = regex.matches(in: tag, range: NSRange(location: 0, length: nsTag.length))
        for match in matches {
            let name  = nsTag.substring(with: match.range(at: 1)).lowercased()
            let value = nsTag.substring(with: match.range(at: 3)).isEmpty ? nsTag.substring(with: match.range(at: 4)) : nsTag.substring(with: match.range(at: 3))
            attrs[name] = value
        }
        return attrs.isEmpty ? nil : attrs
    }

    // MARK: Strategy 2 — probe common paths

    private static func probe(_ url: URL) async -> DiscoveredFeed? {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200..<300).contains(http.statusCode),
                  !data.isEmpty else { return nil }

            // Quick sanity check: does the body look like a feed?
            let head          = String(data: data.prefix(2048), encoding: .utf8) ?? ""
            let looksLikeFeed = head.contains("<rss")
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

