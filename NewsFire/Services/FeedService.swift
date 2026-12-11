//
//  FeedService.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation

// MARK: - Result types

nonisolated struct ParsedArticle {
    let guid        : String
    let title       : String
    let link        : URL?
    let published   : Date?
    let summary     : String?
    let contentHTML : String?
    let author      : String?
    var imageURL    : URL?
}

nonisolated struct ParsedFeed {
    let title    : String
    let siteURL  : URL?
    let articles : [ParsedArticle]
}

nonisolated enum FeedParseError: Error, LocalizedError {
    case invalidFeed
    case urlNotFound
    case accessDenied
    case rateLimited
    case serverError(Int)
    case xmlParseFailure(Error)

    var errorDescription: String? {
        switch self {
            case .invalidFeed                : return "This URL does not look like an RSS, Atom or JSON feed."
            case .urlNotFound                : return "The server returned 404 — this feed URL doesn't exist."
            case .accessDenied               : return "The server refused the request (403). It may block automated readers."
            case .rateLimited                : return "The server is rate limiting requests (429). Try again later."
            case .serverError(let code)      : return "The server reported an error (\(code)). Try again later."
            case .xmlParseFailure(let error) : return "Could not parse the feed XML: \(error.localizedDescription)"
        }
    }
}

// MARK: - HTTP validators (ETag / Last-Modified)

/// Remembers the validators of the last successful sync per feed URL so that
/// later syncs can send a conditional GET and get a cheap `304 Not Modified`.
nonisolated enum FeedValidators {
    struct Entry {
        var etag         : String?
        var lastModified : String?
    }

    private static let defaultsKey: String = "feedValidators"
    private static let lock: NSLock = NSLock()

    static func load(for url: URL) -> Entry? {
        lock.withLock {
            guard let all   = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: [String: String]],
                  let entry = all[url.absoluteString] else { return nil }
            return Entry(etag: entry["etag"], lastModified: entry["lastModified"])
        }
    }

    /// Forgets all validators, so the next sync downloads every feed in full again.
    static func reset() {
        lock.withLock { UserDefaults.standard.removeObject(forKey: defaultsKey) }
    }

    static func save(_ entry: Entry, for url: URL) {
        lock.withLock {
            var all: [String: [String: String]] = (UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: [String: String]]) ?? [:]
            var dict: [String: String] = [:]
            if let etag         = entry.etag         { dict["etag"]         = etag }
            if let lastModified = entry.lastModified { dict["lastModified"] = lastModified }
            all[url.absoluteString] = dict.isEmpty ? nil : dict
            UserDefaults.standard.set(all, forKey: defaultsKey)
        }
    }
}

// MARK: - Service

nonisolated struct FeedService {

    /// Fetches and parses a feed unconditionally. Used when adding a feed.
    static func fetch(url: URL) async throws -> ParsedFeed {
        guard let feed = try await load(url: url, sendValidators: false, saveValidators: false) else {
            throw FeedParseError.invalidFeed
        }
        return feed
    }

    /// Fetches a feed for a background/manual sync. Returns `nil` when the server
    /// answered `304 Not Modified`.
    static func fetchForSync(url: URL, conditional: Bool) async throws -> ParsedFeed? {
        try await load(url: url, sendValidators: conditional, saveValidators: true)
    }

    // `@concurrent` keeps the regex repair and the XML/JSON parsing off the main actor.
    @concurrent
    private static func load(url: URL, sendValidators: Bool, saveValidators: Bool) async throws -> ParsedFeed? {
        var request: URLRequest = URLRequest(url: url)
        request.setValue("NewsFireApp/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("application/rss+xml, application/atom+xml, application/feed+json, application/json;q=0.9, application/xml;q=0.8, text/xml;q=0.8, */*;q=0.5", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30
        request.cachePolicy     = .reloadIgnoringLocalCacheData

        if sendValidators, let validators = FeedValidators.load(for: url) {
            if let etag = validators.etag {
                request.setValue(etag, forHTTPHeaderField: "If-None-Match")
            }
            if let lastModified = validators.lastModified {
                request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since")
            }
        }

        let (data, response) = try await URLSession.shared.data(for: request)

        let http: HTTPURLResponse? = response as? HTTPURLResponse
        if let http {
            switch http.statusCode {
                case 304        : return nil
                case 404, 410   : throw FeedParseError.urlNotFound
                case 403        : throw FeedParseError.accessDenied
                case 429        : throw FeedParseError.rateLimited
                case 500...599  : throw FeedParseError.serverError(http.statusCode)
                default         :
                    if !(200..<300).contains(http.statusCode) {
                        throw FeedParseError.invalidFeed
                    }
            }
        }

        let parsed: ParsedFeed = try parse(data: data)

        if saveValidators, let http {
            FeedValidators.save(FeedValidators.Entry(etag: http.value(forHTTPHeaderField: "ETag"), lastModified: http.value(forHTTPHeaderField: "Last-Modified")), for: url)
        }
        return parsed
    }

    // MARK: Parsing

    private static func parse(data: Data) throws -> ParsedFeed {
        // Strip a UTF-8 BOM if present.
        var payload: Data = data
        if payload.starts(with: [0xEF, 0xBB, 0xBF]) {
            payload = payload.dropFirst(3)
        }

        // JSON Feed: only attempted when the document starts with "{", and the
        // payload is never touched by the XML repair below.
        let firstByte: UInt8? = payload.first { ![0x20, 0x09, 0x0A, 0x0D].contains($0) }
        if firstByte == UInt8(ascii: "{") {
            guard let json = try? JSONDecoder.feedDecoder.decode(JSONFeed.self, from: payload) else {
                throw FeedParseError.invalidFeed
            }
            return parseJSON(json)
        }

        // XML: parse the original bytes first. Only if that fails, retry once with
        // bare ampersands escaped. Repairing up front would corrupt valid feeds,
        // e.g. HTML entities such as &nbsp; inside CDATA sections.
        var xml: RSSXMLParser = RSSXMLParser()
        var succeeded: Bool = xml.parse(data: payload)

        if !succeeded, xml.articles.isEmpty, let repaired = repairBareAmpersands(in: payload) {
            let retry: RSSXMLParser = RSSXMLParser()
            let retryOK: Bool = retry.parse(data: repaired)
            if retryOK || !retry.articles.isEmpty {
                xml       = retry
                succeeded = retryOK
            }
        }

        guard succeeded || !xml.articles.isEmpty else {
            if let parseError = xml.parseError {
                throw FeedParseError.xmlParseFailure(parseError)
            }
            throw FeedParseError.invalidFeed
        }

        guard xml.isFeed, let title = xml.title else {
            throw FeedParseError.invalidFeed
        }

        return ParsedFeed(title: title, siteURL: xml.siteURL, articles: xml.articles)
    }

    /// Escapes `&` that does not start a valid XML entity. Returns nil when the
    /// payload is not UTF-8 (then the original bytes are all we can offer).
    private static func repairBareAmpersands(in payload: Data) -> Data? {
        guard let raw = String(data: payload, encoding: .utf8) else { return nil }
        let repaired = raw.replacingOccurrences(of: "&(?!(amp|lt|gt|quot|apos|#\\d+|#x[0-9A-Fa-f]+);)", with: "&amp;", options: .regularExpression)
        return Data(repaired.utf8)
    }

    // MARK: JSON Feed 1.1

    private static func parseJSON(_ feed: JSONFeed) -> ParsedFeed {
        let articles: [ParsedArticle] = feed.items.map { item in
            ParsedArticle(guid: item.id, title: item.title ?? "Untitled", link: item.url.flatMap(URL.init(string:)), published: item.datePublished ?? item.dateModified, summary: item.summary, contentHTML: item.contentHtml ?? item.contentText, author: item.authorName, imageURL: (item.imageURL ?? item.bannerImageURL).flatMap(URL.init(string:)))
        }
        return ParsedFeed(title: feed.title, siteURL: feed.homepageUrl.flatMap(URL.init(string:)), articles: articles)
    }
}

// MARK: - JSON Feed decoding

nonisolated struct JSONFeed: Decodable {
    let title       : String
    let homepageUrl : String?
    let items       : [JSONFeedItem]

    private enum CodingKeys: String, CodingKey {
        case title, items
        case homepageUrl = "home_page_url"
    }
}

nonisolated struct JSONFeedItem: Decodable {
    let id            : String
    let title         : String?
    let url           : String?
    let datePublished : Date?
    let dateModified  : Date?
    let summary       : String?
    let contentText   : String?
    let contentHtml   : String?
    let authorName    : String?
    let imageURL      : String?
    let bannerImageURL: String?

    private enum CodingKeys: String, CodingKey {
        case id, title, url, summary, author, authors, image
        case bannerImage   = "banner_image"
        case datePublished = "date_published"
        case dateModified  = "date_modified"
        case contentText   = "content_text"
        case contentHtml   = "content_html"
    }

    init(from decoder: any Decoder) throws {
        let c: KeyedDecodingContainer<CodingKeys> = try decoder.container(keyedBy: CodingKeys.self)
        id            = try c.decode(String.self, forKey: .id)
        title         = try c.decodeIfPresent(String.self, forKey: .title)
        url           = try c.decodeIfPresent(String.self, forKey: .url)
        summary       = try c.decodeIfPresent(String.self, forKey: .summary)
        contentText   = try c.decodeIfPresent(String.self, forKey: .contentText)
        contentHtml   = try c.decodeIfPresent(String.self, forKey: .contentHtml)
        imageURL       = (try? c.decodeIfPresent(String.self, forKey: .image)) ?? nil
        bannerImageURL = (try? c.decodeIfPresent(String.self, forKey: .bannerImage)) ?? nil

        // A malformed date must not make the whole feed unreadable.
        datePublished = (try? c.decodeIfPresent(Date.self, forKey: .datePublished)) ?? nil
        dateModified  = (try? c.decodeIfPresent(Date.self, forKey: .dateModified))  ?? nil

        // JSON Feed 1.1 uses `authors` (array); 1.0 used `author` (object).
        if let many = try? c.decodeIfPresent([JSONFeedAuthor].self, forKey: .authors) {
            authorName = many.first?.name
        } else if let single = try? c.decodeIfPresent(JSONFeedAuthor.self, forKey: .author) {
            authorName = single.name
        } else if let many = try? c.decodeIfPresent([JSONFeedAuthor].self, forKey: .author) {
            authorName = many.first?.name
        } else {
            authorName = nil
        }
    }
}

nonisolated struct JSONFeedAuthor: Decodable {
    let name: String?
}

nonisolated extension JSONDecoder {
    /// Accepts ISO 8601 dates with and without fractional seconds.
    static var feedDecoder: JSONDecoder {
        let decoder: JSONDecoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let string: String = try decoder.singleValueContainer().decode(String.self)

            let withFraction: ISO8601DateFormatter = ISO8601DateFormatter()
            withFraction.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = withFraction.date(from: string) { return date }

            if let date = ISO8601DateFormatter().date(from: string) { return date }

            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Unsupported date format: \(string)"))
        }
        return decoder
    }
}

// MARK: - XML parsing (RSS 2.0 + Atom)

nonisolated final class RSSXMLParser: NSObject, XMLParserDelegate {

    private(set) var title      : String?
    private(set) var siteURL    : URL?
    private(set) var articles   : [ParsedArticle] = []
    private(set) var isFeed     : Bool            = false
    private(set) var parseError : (any Error)?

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
    private var itemImageURL    : URL?
    private var itemImageWidth  : Int             = 0
    private var itemVideoID     : String?          // yt:videoId in YouTube channel feeds
    private var itemMediaText   : String?          // media:description

    // Atom specifics
    private var atomEntryID     : String?
    private var inAuthorBlock   : Bool            = false

    private let dateFormatters: [DateFormatter] = {
        func make(_ format: String) -> DateFormatter {
            let formatter: DateFormatter = DateFormatter()
            formatter.locale     = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = format
            return formatter
        }
        return [
            make("EEE, dd MMM yyyy HH:mm:ss Z"),
            make("EEE, dd MMM yyyy HH:mm:ss zzz"),
            make("EEE, dd MMM yyyy HH:mm Z"),
            make("EEE, dd MMM yyyy HH:mm:ss"),
            make("dd MMM yyyy HH:mm:ss Z"),
            make("yyyy-MM-dd HH:mm:ss Z"),
            make("yyyy-MM-dd"),
        ]
    }()

    private let iso8601: ISO8601DateFormatter = ISO8601DateFormatter()
    private let iso8601Fractional: ISO8601DateFormatter = {
        let formatter: ISO8601DateFormatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    func parse(data: Data) -> Bool {
        let parser: XMLParser = XMLParser(data: data)
        parser.delegate                      = self
        parser.shouldProcessNamespaces       = false
        parser.shouldReportNamespacePrefixes = false
        parser.shouldResolveExternalEntities = false

        let success: Bool = parser.parse()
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
        let name: String = localName(element)

        switch name {
        case "rss", "feed", "RDF":
            isFeed     = true
        case "channel":
            inChannel  = true
            sawChannel = true
        case "item", "entry":
            inItem     = true
            resetItem()
        case "author", "creator":
            inAuthorBlock = true
        case "link":
            handleAtomLink(element: element, attributes: attributes)
        default:
            break
        }

        if inItem { collectImage(element: element, attributes: attributes) }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName qName: String?) {
        let name: String = localName(element)
        let text: String = currentText.trimmingCharacters(in: .whitespacesAndNewlines)

        if inItem {
            handleItemEnd(element: element, name: name, text: text)
        } else if inChannel || !sawChannel {
            handleChannelEnd(element: element, name: name, text: text)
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

    /// Atom carries links as attributes of a self-closing `<link rel href/>` element.
    private func handleAtomLink(element: String, attributes: [String: String]) {
        guard element == "link",
              let href = attributes["href"], !href.isEmpty,
              (attributes["rel"]?.lowercased() ?? "alternate") == "alternate",
              let url = URL(string: href) else { return }

        if inItem {
            if itemLink == nil { itemLink = url }
        } else if siteURL == nil {
            siteURL = url
        }
    }

    /// Picks the preview picture of an item: media:thumbnail, an image media:content or an
    /// image enclosure. If several are offered, the widest one wins.
    private func collectImage(element: String, attributes: [String: String]) {
        guard let raw = attributes["url"], !raw.isEmpty else { return }
        let type   = attributes["type"]?.lowercased()   ?? ""
        let medium: String = attributes["medium"]?.lowercased() ?? ""

        switch element {
            case "media:thumbnail" :
                break
            case "media:content", "enclosure" :
                guard medium == "image" || type.hasPrefix("image/") || Self.hasImageExtension(raw) else { return }
            default :
                return
        }

        guard let url = URL(string: raw), let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return }

        let width: Int = Int(attributes["width"] ?? "") ?? 0
        if itemImageURL == nil || width > itemImageWidth {
            itemImageURL   = url
            itemImageWidth = width
        }
    }

    private static func hasImageExtension(_ raw: String) -> Bool {
        let path: String = (URL(string: raw)?.path ?? raw).lowercased()
        return ["jpg", "jpeg", "png", "gif", "webp", "avif"].contains { path.hasSuffix("." + $0) }
    }

    private func handleChannelEnd(element: String, name: String, text: String) {
        // Ignore namespaced look-alikes such as itunes:title or media:title.
        guard !element.contains(":") else { return }

        switch name {
            case "title" : if title == nil, !text.isEmpty { title = text }
            case "link"  : if siteURL == nil, let url = URL(string: text), !text.isEmpty { siteURL = url }
            default      : break
        }
    }

    private func handleItemEnd(element: String, name: String, text: String) {
        // Only the item's own fields are wanted. Namespaced look-alikes
        // (media:title, media:content, media:description …) must not override
        // or block the real ones. The exceptions are dc:date, dc:creator and
        // content:encoded, which are handled by name below.
        let prefixed: Bool = element.contains(":")

        switch name {
        case "title":
            if !prefixed, itemTitle == nil { itemTitle = text }
        case "link":
            if !prefixed, itemLink == nil, !text.isEmpty, let url = URL(string: text) {
                itemLink = url
            }
        case "guid", "id":
            guard !prefixed else { break }
            if itemGUID == nil, !text.isEmpty { itemGUID = text }
            if name == "id" { atomEntryID = text }
        case "pubDate", "published", "updated", "modified", "date":
            if itemDate == nil { itemDate = parseDate(text) }
        case "description", "summary":
            if !prefixed, itemSummary == nil, !text.isEmpty { itemSummary = text }
            if element == "media:description", itemMediaText == nil, !text.isEmpty { itemMediaText = text }
        case "videoId":
            if element == "yt:videoId", !text.isEmpty {
                // Only the characters YouTube uses; the id ends up in a URL.
                itemVideoID = String(text.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" })
            }
        case "content":
            if !prefixed, itemContent == nil, !text.isEmpty { itemContent = text }
        case "encoded":
            if itemContent == nil, !text.isEmpty { itemContent = text }
        case "creator":
            if itemAuthor == nil, !text.isEmpty { itemAuthor = text }
        case "name":
            if inAuthorBlock, itemAuthor == nil, !text.isEmpty { itemAuthor = text }
        default:
            break
        }
    }

    private func resetItem() {
        itemGUID    = nil; itemTitle    = nil; itemLink    = nil
        itemDate    = nil; itemSummary  = nil; itemContent = nil
        itemAuthor  = nil; atomEntryID  = nil
        itemImageURL = nil; itemImageWidth = 0
        itemVideoID  = nil; itemMediaText  = nil
    }

    private func flushItem() {
        let finalTitle: String = (itemTitle?.isEmpty == false) ? itemTitle! : (atomEntryID ?? "Untitled")
        guard !finalTitle.isEmpty else { return }

        let guid: String = (itemGUID?.isEmpty == false) ? itemGUID! : (atomEntryID ?? finalTitle)

        var summary: String? = itemSummary
        var content: String? = itemContent
        var image: URL? = itemImageURL

        // YouTube channel feeds have no description or content of their own: build a small page
        // from the video's picture, its description and a link.
        if let videoID = itemVideoID, !videoID.isEmpty {
            let watch = itemLink ?? URL(string: "https://www.youtube.com/watch?v=\(videoID)")
            if image   == nil { image   = URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg") }
            if summary == nil { summary = itemMediaText }
            if content == nil {
                content = Self.videoHTML(title: finalTitle, watchURL: watch, image: image, description: itemMediaText)
            }
        }

        articles.append(ParsedArticle(guid: guid, title: finalTitle, link: itemLink, published: itemDate, summary: summary, contentHTML: content, author: itemAuthor, imageURL: image))
    }

    // MARK: Video entries

    private static func videoHTML(title: String, watchURL: URL?, image: URL?, description: String?) -> String {
        var html: String = ""
        if let watchURL {
            let link: String = escape(watchURL.absoluteString)
            if let image {
                html += "<p><a href=\"\(link)\"><img src=\"\(escape(image.absoluteString))\" alt=\"\(escape(title))\"></a></p>"
            }
            html += "<p><a href=\"\(link)\">▶ Watch on YouTube</a></p>"
        }
        if let description, !description.isEmpty {
            let body = linkify(escape(description)).replacingOccurrences(of: "\n", with: "<br>")
            html += "<p>\(body)</p>"
        }
        return html
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// Turns web addresses in (already escaped) text into links, without the trailing punctuation.
    private static func linkify(_ escaped: String) -> String {
        escaped.replacingOccurrences(
            of: #"https?://[^\s<]*[^\s<.,;:!?)]"#,
            with: "<a href=\"$0\">$0</a>",
            options: .regularExpression)
    }

    private func parseDate(_ string: String) -> Date? {
        guard !string.isEmpty else { return nil }
        if let d = iso8601.date(from: string) { return d }
        if let d = iso8601Fractional.date(from: string) { return d }
        for formatter in dateFormatters {
            if let d = formatter.date(from: string) { return d }
        }
        return nil
    }
}
