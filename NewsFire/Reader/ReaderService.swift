//
//  ReaderService.swift
//  NewsFire
//
//  Reader view: downloads the article page, extracts the main content in a
//  hidden WKWebView (page scripts disabled, nothing but the document loaded),
//  inlines images and stores the result for offline reading.
//

import Foundation
import WebKit

nonisolated enum ReaderError: Error, LocalizedError {
    case noLink
    case notAnArticle
    case extractionFailed
    case timedOut

    var errorDescription: String? {
        switch self {
            case .noLink           : return "This article has no web address."
            case .notAnArticle     : return "The page is not an HTML article."
            case .extractionFailed : return "No readable article text could be found on the page."
            case .timedOut         : return "Extracting the article took too long."
        }
    }
}

// MARK: - Orchestration

@MainActor
final class ReaderService {
    static let shared: ReaderService = ReaderService()
    private init() {}

    /// One running job per article, so a click and the offline archiver never download twice.
    private var jobs: [UUID: Task<String, Error>] = [:]

    /// Returns the stored copy, or downloads, extracts and stores it.
    func readerHTML(articleID: UUID, link: URL) async throws -> String {
        if let cached = ReaderStore.load(articleID) { return cached }
        if let running = jobs[articleID] { return try await running.value }

        let job: Task<String, Error> = Task { try await self.build(articleID: articleID, link: link) }
        jobs[articleID] = job
        defer { jobs[articleID] = nil }
        return try await job.value
    }

    private func build(articleID: UUID, link: URL) async throws -> String {
        let page: (html: String, url: URL) = try await ReaderFetcher.fetchPage(from: link)
        let extracted: String = try await ReaderExtractor.extract(pageHTML: page.html, baseURL: page.url)
        let finished: String = await ReaderFetcher.inlineImages(in: extracted)
        try? ReaderStore.save(finished, for: articleID)
        return finished
    }
}

// MARK: - Download (off the main actor)

nonisolated struct ReaderFetcher {
    private static let maxPageBytes: Int = 6_000_000
    private static let maxImageBytes: Int = 3_000_000
    private static let maxImages: Int = 15
    private static let imageBudget: Int = 8_000_000

    @concurrent
    static func fetchPage(from url: URL) async throws -> (html: String, url: URL) {
        var request: URLRequest = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) NewsFireApp/1.0", forHTTPHeaderField: "User-Agent")
        request.setValue("text/html,application/xhtml+xml;q=0.9,*/*;q=0.5", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 30

        let (data, response) = try await URLSession.shared.data(for: request)

        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw URLError(.badServerResponse)
        }
        if let mime = response.mimeType?.lowercased(), !(mime.contains("html") || mime.contains("xml") || mime.hasPrefix("text/")) {
            throw ReaderError.notAnArticle
        }
        guard data.count <= maxPageBytes else { throw ReaderError.notAnArticle }

        var encoding: String.Encoding = String.Encoding.utf8
        if let name = response.textEncodingName {
            let cf: CFStringEncoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
            if cf != CFStringEncoding(kCFStringEncodingInvalidId) {
                encoding = String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(cf))
            }
        }
        guard let html = String(data: data, encoding: encoding)
                ?? String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .isoLatin1) else {
            throw ReaderError.notAnArticle
        }
        return (html, response.url ?? url)
    }

    /// Replaces `<img src="https://…">` with data: URLs so the article also works offline.
    /// Images that cannot be downloaded keep their original URL.
    @concurrent
    static func inlineImages(in html: String) async -> String {
        guard let regex = try? NSRegularExpression(pattern: #"<img src="([^"]+)""#) else { return html }

        let ns: NSString = html as NSString
        let matches: [NSTextCheckingResult] = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))

        var urls: [String] = []                                   // as written in the HTML (&amp; escaped)
        for match in matches {
            let raw: String = ns.substring(with: match.range(at: 1))
            if !urls.contains(raw) { urls.append(raw) }
            if urls.count == maxImages { break }
        }
        guard !urls.isEmpty else { return html }

        let downloaded: [String: String] = await withTaskGroup(of: (String, String?).self) { group in
            for raw in urls {
                group.addTask { (raw, await downloadDataURI(raw.replacingOccurrences(of: "&amp;", with: "&"))) }
            }
            var result: [String: String] = [:]
            var budget: Int = imageBudget
            for await (raw, uri) in group {
                if let uri, uri.utf8.count <= budget {
                    budget -= uri.utf8.count
                    result[raw] = uri
                }
            }
            return result
        }

        var output: String = html
        for (raw, uri) in downloaded {
            output = output.replacingOccurrences(of: "<img src=\"\(raw)\"", with: "<img src=\"\(uri)\"")
        }
        return output
    }

    private static func downloadDataURI(_ urlString: String) async -> String? {
        guard let url = URL(string: urlString) else { return nil }
        var request: URLRequest = URLRequest(url: url)
        request.timeoutInterval = 20
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              data.count <= maxImageBytes,
              let mime = response.mimeType?.lowercased(), mime.hasPrefix("image/") else { return nil }
        return "data:\(mime);base64,\(data.base64EncodedString())"
    }
}

// MARK: - Extraction (WebKit, main actor)

@MainActor
enum ReaderExtractor {
    private struct Result: Decodable {
        let title      : String?
        let html       : String?
        let textLength : Int
    }

    /// Content-Security-Policy placed in front of the downloaded page so the hidden
    /// web view loads nothing but the document itself (no images, no frames, no scripts).
    private static let lockdown: String = #"<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'">"#

    static func extract(pageHTML: String, baseURL: URL) async throws -> String {
        let job: ExtractionJob = ExtractionJob()
        let json: String = try await job.run(pageHTML: lockdown + pageHTML, baseURL: baseURL)

        guard let data   = json.data(using: .utf8),
              let result = try? JSONDecoder().decode(Result.self, from: data),
              let html   = result.html, !html.isEmpty else {
            throw ReaderError.extractionFailed
        }
        return html
    }
}

@MainActor
private final class ExtractionJob: NSObject, WKNavigationDelegate {
    private var webView      : WKWebView?
    private var continuation : CheckedContinuation<Void, Error>?
    private var timeout      : Task<Void, Never>?

    func run(pageHTML: String, baseURL: URL) async throws -> String {
        let configuration: WKWebViewConfiguration = WKWebViewConfiguration()
        // Page scripts stay off. The extractor itself is run by the app via
        // evaluateJavaScript, which this setting does not affect.
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()

        let view: WKWebView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1000, height: 800), configuration: configuration)
        view.navigationDelegate = self
        webView = view
        defer { cleanUp() }

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            continuation = cont
            timeout = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 20_000_000_000)
                guard !Task.isCancelled else { return }
                self?.finish(with: ReaderError.timedOut)
            }
            view.loadHTMLString(pageHTML, baseURL: baseURL)
        }

        // callAsyncJavaScript has a real async/throws form (evaluateJavaScript(_:in:in:) only
        // has a completion handler, so awaiting it returned immediately with no result).
        let value: Any? = try await view.callAsyncJavaScript("return " + ReaderScript.source,
                                                       arguments: [:],
                                                       in: nil,
                                                       contentWorld: .defaultClient)
        guard let json = value as? String else { throw ReaderError.extractionFailed }
        return json
    }

    private func finish(with error: Error?) {
        timeout?.cancel()
        timeout = nil
        guard let continuation else { return }
        self.continuation = nil
        if let error { continuation.resume(throwing: error) } else { continuation.resume() }
    }

    private func cleanUp() {
        timeout?.cancel()
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView = nil
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(with: nil)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        finish(with: error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        finish(with: error)
    }
}

// MARK: - Offline archiver

/// Downloads full articles in the background for feeds that have "offline reading" enabled.
@MainActor
final class OfflineArchiver {
    static let shared: OfflineArchiver = OfflineArchiver()
    private init() {}

    private static let maxPerBatch: Int = 20

    /// Called when the queue is empty, to trim the offline copies to their limit.
    var onIdle: (() -> Void)?

    private var queue   : [(id: UUID, link: URL)] = []
    private var queued: Set<UUID> = Set<UUID>()
    private var running: Bool = false

    /// Queues the newest articles (that have a link and no offline copy yet).
    func enqueue(articles: [Article]) {
        let candidates: ArraySlice<(UUID, URL)> = articles
            .sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }
            .compactMap { article -> (UUID, URL)? in
                guard let link = article.link, !ReaderStore.exists(article.id), !queued.contains(article.id) else { return nil }
                return (article.id, link)
            }
            .prefix(Self.maxPerBatch)

        for item in candidates {
            queue.append((id: item.0, link: item.1))
            queued.insert(item.0)
        }
        startIfNeeded()
    }

    private func startIfNeeded() {
        guard !running, !queue.isEmpty else { return }
        running = true

        Task {
            while !queue.isEmpty {
                guard NetworkMonitor.shared.isOnline else { break }

                let next: (id: UUID, link: URL) = queue.removeFirst()
                queued.remove(next.id)
                _ = try? await ReaderService.shared.readerHTML(articleID: next.id, link: next.link)

                // Be gentle with the servers.
                try? await Task.sleep(nanoseconds: 700_000_000)
            }
            running = false
            onIdle?()
        }
    }
}
