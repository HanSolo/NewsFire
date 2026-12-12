//
//  SavedPages.swift
//  NewsFire
//
//  "Save Page…": keeps any web page next to your feeds, in a built-in feed called "Saved Pages".
//  The page is downloaded in Reader View, so it can be read offline. The feed is never fetched
//  and never shows up in exported subscriptions.
//

import Foundation
import SwiftData

extension Feed {
    /// True for the built-in feed that holds pages saved with "Save Page…".
    var isSavedPages: Bool {
        feedURL.scheme == SavedPages.scheme
    }
}

nonisolated enum SavedPageError: Error, LocalizedError {
    case badAddress

    var errorDescription: String? {
        "Enter a web address, for example example.com/article."
    }
}

enum SavedPages {
    nonisolated static let scheme: String = "newsfire"
    static let feedURL: URL = URL(string: "newsfire://saved")!

    /// The web address in the text, with https:// added if it is missing and http upgraded to https.
    static func url(from text: String) -> URL? {
        var trimmed: String = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(" ") else { return nil }
        if !trimmed.contains("://") { trimmed = "https://" + trimmed }

        guard var components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty else { return nil }
        components.scheme = "https"
        return components.url
    }

    /// The "Saved Pages" feed; it is created on first use.
    static func feed(in context: ModelContext) -> Feed {
        let all: [Feed] = (try? context.fetch(FetchDescriptor<Feed>())) ?? []
        if let existing = all.first(where: { $0.isSavedPages }) { return existing }

        let feed: Feed = Feed(title: "Saved Pages", feedURL: feedURL)
        feed.lastSync = .now
        context.insert(feed)
        return feed
    }

    /// Downloads the page, adds it to "Saved Pages" and stores the Reader View copy.
    static func save(address: String, context: ModelContext) async throws -> Article {
        guard let url = url(from: address) else { throw SavedPageError.badAddress }

        let feed: Feed = feed(in: context)
        let guid: String = url.absoluteString
        if let existing = feed.articles.first(where: { $0.guid == guid }) { return existing }

        let page: (html: String, url: URL) = try await ReaderFetcher.fetchPage(from: url)

        let article: Article = Article(guid: guid, title: title(in: page.html, fallback: url), link: url,
                                       published: .now, summary: nil, contentHTML: nil, author: nil)
        article.feed = feed
        context.insert(article)
        try? context.save()

        // A page that cannot be reduced to an article is still saved; Reader View tries again when it is opened.
        if let extracted = try? await ReaderExtractor.extract(pageHTML: page.html, baseURL: page.url) {
            let finished: String = await ReaderFetcher.inlineImages(in: extracted)
            try? ReaderStore.save(finished, for: article.id)
        }
        return article
    }

    private static func title(in html: String, fallback: URL) -> String {
        let head: String = String(html.prefix(60_000))
        if let range = head.range(of: "<title[^>]*>[\\s\\S]*?</title>", options: [.regularExpression, .caseInsensitive]) {
            let cleaned: String = HTMLText.plain(String(head[range]), limit: 200)
            if !cleaned.isEmpty { return cleaned }
        }
        return fallback.host ?? fallback.absoluteString
    }
}
