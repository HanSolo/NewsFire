//
//  FeedService.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation

// MARK: - Result types

struct ParsedArticle {
    let guid        : String
    let title       : String
    let link        : URL?
    let published   : Date?
    let summary     : String?
    let contentHTML : String?
    let author      : String?
}

struct ParsedFeed {
    let title    : String
    let siteURL  : URL?
    let articles : [ParsedArticle]
}

enum FeedParseError: Error, LocalizedError {
    case invalidFeed
    case urlNotFound
    case accessDenied
    case xmlParseFailure(Error)

    var errorDescription: String? {
            switch self {
                case .invalidFeed                : return "This URL does not look like an RSS, Atom or JSON feed."
                case .urlNotFound                : return "The server returned 404 — this feed URL doesn't exist."
                case .accessDenied               : return "The server refused the request (403). It may block automated readers."
                case .xmlParseFailure(let error) : return "Could not parse the feed XML: \(error.localizedDescription)"
            }
        }
}

// MARK: - Service

struct FeedService {

    static func fetch(url: URL) async throws -> ParsedFeed {
        var request = URLRequest(url: url)
        request.setValue("NewsFireApp/1.0", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)

        let http = response as? HTTPURLResponse
        if let http {
            switch http.statusCode {
                case 404 : throw FeedParseError.urlNotFound
                case 403 : throw FeedParseError.accessDenied
                default  :
                    if !(200..<300).contains(http.statusCode) {
                        throw FeedParseError.invalidFeed
                    }
            }
        }

        // --- Robustness passes ---

        // 1. Strip a UTF-8 BOM if present.
        var payload = data
        if payload.starts(with: [0xEF, 0xBB, 0xBF]) {
            payload = payload.dropFirst(3)
        }

        // 2. Tolerate bare ampersands that would break XMLParser.
        if let raw = String(data: payload, encoding: .utf8) {
            let repaired = raw.replacingOccurrences(of: "&(?!(amp|lt|gt|quot|apos|#\\d+|#x[0-9A-Fa-f]+);)", with: "&amp;", options: .regularExpression)
            payload = Data(repaired.utf8)
        }

        // --- Try JSON Feed first ---
        if let json = try? JSONDecoder.iso8601.decode(
            JSONFeed.self, from: payload) {
            return parseJSON(json)
        }

        // --- Then XML ---
        let parser = RSSXMLParser()
        let succeeded = parser.parse(data: payload)
        
        guard succeeded || !parser.articles.isEmpty else {
            if let parseError = parser.parseError {
                throw FeedParseError.xmlParseFailure(parseError)
            }
            throw FeedParseError.invalidFeed
        }

        guard let title = parser.title else {
            throw FeedParseError.invalidFeed
        }

        return ParsedFeed(title: title, siteURL: parser.siteURL, articles: parser.articles)
    }

    // MARK: JSON Feed 1.1

    private static func parseJSON(_ feed: JSONFeed) -> ParsedFeed {
        let articles = feed.items.map { item in
            ParsedArticle(guid: item.id, title: item.title ?? "Untitled", link: item.url.flatMap(URL.init(string:)), published: item.datePublished ?? item.dateModified, summary: item.summary, contentHTML: item.contentHtml ?? item.contentText, author: item.authorName)
        }
        return ParsedFeed(title: feed.title, siteURL: feed.homepageUrl.flatMap(URL.init(string:)), articles: articles)
    }
}

// MARK: - JSON Feed decoding

struct JSONFeed: Decodable {
    let title       : String
    let homepageUrl : String?
    let items       : [JSONFeedItem]
}

struct JSONFeedItem: Decodable {
    let id            : String
    let title         : String?
    let url           : String?
    let datePublished : Date?
    let dateModified  : Date?
    let summary       : String?
    let contentText   : String?
    let contentHtml   : String?
    let authorName    : String?

    private enum CodingKeys: String, CodingKey {
        case id, title, url, summary, author
        case datePublished = "date_published"
        case dateModified  = "date_modified"
        case contentText   = "content_text"
        case contentHtml   = "content_html"
    }

    init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id            = try c.decode(String.self, forKey: .id)
        title         = try c.decodeIfPresent(String.self, forKey: .title)
        url           = try c.decodeIfPresent(String.self, forKey: .url)
        datePublished = try c.decodeIfPresent(Date.self, forKey: .datePublished)
        dateModified  = try c.decodeIfPresent(Date.self, forKey: .dateModified)
        summary       = try c.decodeIfPresent(String.self, forKey: .summary)
        contentText   = try c.decodeIfPresent(String.self, forKey: .contentText)
        contentHtml   = try c.decodeIfPresent(String.self, forKey: .contentHtml)

        // `author` may be an object or an array.
        if let single = try? c.decodeIfPresent(
            JSONFeedAuthor.self, forKey: .author) {
            authorName = single.name
        } else if let many = try? c.decodeIfPresent(
            [JSONFeedAuthor].self, forKey: .author) {
            authorName = many.first?.name
        } else {
            authorName = nil
        }
    }
}

struct JSONFeedAuthor: Decodable {
    let name: String?
}

extension JSONDecoder {
    static var iso8601: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

// MARK: - XML parsing (RSS 2.0 + Atom)

final class RSSXMLParser: NSObject, XMLParserDelegate {

    private(set) var title      : String?
    private(set) var siteURL    : URL?
    private(set) var articles   : [ParsedArticle] = []
    private(set) var isFeed     : Bool            = false
    private(set) var parseError : (any Error)?   // ← the missing piece

    private var inChannel       : Bool            = false
    private var inItem          : Bool            = false
    private var currentText     : String          = ""
    private var sawChannel      : Bool            = false

    // Item state
    private var itemGUID        : String?
    private var itemTitle       : String?
    private var itemLink        : URL?
    private var itemDate        : Date?
    private var itemSummary     : String?
    private var itemContent     : String?
    private var itemAuthor      : String?

    // Atom specifics
    private var atomLinkRel     : String?
    private var atomLinkHref    : String?
    private var atomEntryID     : String?
    private var inAuthorBlock   : Bool            = false

    private let dateFormatters: [DateFormatter] = {
        let rfc822 = DateFormatter()
        rfc822.locale     = Locale(identifier: "en_US_POSIX")
        rfc822.dateFormat = "EEE, dd MMM yyyy HH:mm:ss Z"

        let rfc822NoZone = DateFormatter()
        rfc822NoZone.locale     = Locale(identifier: "en_US_POSIX")
        rfc822NoZone.dateFormat = "EEE, dd MMM yyyy HH:mm:ss"

        let dayOnly = DateFormatter()
        dayOnly.locale     = Locale(identifier: "en_US_POSIX")
        dayOnly.dateFormat = "yyyy-MM-dd"

        return [rfc822, rfc822NoZone, dayOnly]
    }()

    private let iso8601 = ISO8601DateFormatter()

    func parse(data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.delegate                      = self
        parser.shouldProcessNamespaces       = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false

        let success = parser.parse()
        if !success && parseError == nil {
            parseError = parser.parserError
        }
        return success
    }

    /// Strips an XML namespace prefix: "content:encoded" -> "encoded"
    private func localName(_ qualified: String) -> String {
        if let colon = qualified.firstIndex(of: ":") {
            return String(qualified[qualified.index(after: colon)...])
        }
        return qualified
    }

    // MARK: XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {

        currentText = ""
        let name = localName(element)

        switch name {
        case "rss", "feed", "RDF":
            isFeed     = true
        case "channel":
            inChannel  = true
            sawChannel = true
        case "item", "entry":
            inItem     = true
            resetItem()
            if name == "entry" {
                atomLinkRel  = attributes["rel"]
                atomLinkHref = attributes["href"]
            }
        case "author", "creator":
            inAuthorBlock = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name = localName(element)
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inItem {
            handleItemEnd(name: name, text: text)
        } else if inChannel || !sawChannel {
            handleChannelEnd(name: name, text: text)
        }

        if name == "author" || name == "creator" {
            inAuthorBlock = false
        }
        if name == "item" || name == "entry" {
            inItem = false
            flushItem()
        }
        if name == "channel" { inChannel = false }

        currentText = ""
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
        if self.parseError == nil {
            self.parseError = parseError
        }
    }

    // MARK: Handlers

    private func handleChannelEnd(name: String, text: String) {
        switch name {
            case "title" : if title == nil { title = text }
            case "link"  : if siteURL == nil, let url = URL(string: text) { siteURL = url }
            default      : break
        }
    }

    private func handleItemEnd(name: String, text: String) {
        switch name {
        case "title":
            itemTitle = text
        case "link":
            if let href = atomLinkHref, atomLinkRel == "alternate",
               let url = URL(string: href) {
                itemLink = url
            } else if itemLink == nil, let url = URL(string: text) {
                itemLink = url
            }
        case "guid", "id":
            if itemGUID == nil { itemGUID = text }
            if name == "id" { atomEntryID = text }
        case "pubDate", "published", "updated", "modified", "date":
            if itemDate == nil { itemDate = parseDate(text) }
        case "description", "summary":
            if itemSummary == nil { itemSummary = text }
        case "content", "encoded":
            if itemContent == nil { itemContent = text }
        case "creator":
            if itemAuthor == nil { itemAuthor = text }
        case "name":
            if inAuthorBlock, itemAuthor == nil { itemAuthor = text }
        default:
            break
        }
    }

    private func resetItem() {
        itemGUID    = nil; itemTitle    = nil; itemLink    = nil
        itemDate    = nil; itemSummary  = nil; itemContent = nil
        itemAuthor  = nil; atomEntryID  = nil
        atomLinkRel = nil; atomLinkHref = nil
    }

    private func flushItem() {
        let finalTitle = (itemTitle?.isEmpty == false) ? itemTitle! : (atomEntryID ?? "Untitled")
        guard !finalTitle.isEmpty else { return }

        let guid = (itemGUID?.isEmpty == false) ? itemGUID! : (atomEntryID ?? finalTitle)

        articles.append(ParsedArticle(guid: guid, title: finalTitle, link: itemLink, published: itemDate, summary: itemSummary, contentHTML: itemContent, author: itemAuthor))
    }

    private func parseDate(_ string: String) -> Date? {
        guard !string.isEmpty else { return nil }
        if let d = iso8601.date(from: string) { return d }
        for formatter in dateFormatters {
            if let d = formatter.date(from: string) { return d }
        }
        return nil
    }
}

