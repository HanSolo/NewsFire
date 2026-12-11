//
//  ImageCache.swift
//  NewsFire
//
//  Small memory + disk cache for thumbnails and site icons.
//

import AppKit
import CryptoKit
import ImageIO

/// NSImage isn't Sendable; the images here are never mutated after creation.
nonisolated struct LoadedImage: @unchecked Sendable {
    let image: NSImage
}

nonisolated enum ImageCache {
    nonisolated(unsafe) private static let memory: NSCache<NSString, NSImage> = NSCache<NSString, NSImage>()
    nonisolated(unsafe) private static var failed: Set<String> = Set<String>()
    private static let lock: NSLock = NSLock()

    private static let maxBytes: Int = 8 * 1024 * 1024

    private static let directory: URL = {
        let base: URL = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir: URL = base.appendingPathComponent("NewsFire/Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    /// Instant lookup for images that were shown before in this session.
    static func cached(_ url: URL, maxPixel: Int) -> NSImage? {
        memory.object(forKey: memoryKey(secure(url), maxPixel))
    }

    /// App Transport Security blocks plain http, so try the https version of the same address.
    private static func secure(_ url: URL) -> URL {
        guard url.scheme?.lowercased() == "http",
              var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        parts.scheme = "https"
        return parts.url ?? url
    }

    @concurrent
    static func load(_ original: URL, maxPixel: Int) async -> LoadedImage? {
        let url: URL = secure(original)
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        let key = memoryKey(url, maxPixel)

        if let hit = memory.object(forKey: key) { return LoadedImage(image: hit) }
        if isKnownFailure(url) { return nil }

        let file: URL = directory.appendingPathComponent(hash(url.absoluteString))

        var data: Data? = try? Data(contentsOf: file)
        if data == nil {
            data = await download(url)
            if let data { try? data.write(to: file, options: .atomic) }
        }

        guard let data, let image = decode(data, maxPixel: maxPixel) else {
            markFailed(url)
            try? FileManager.default.removeItem(at: file)
            return nil
        }
        memory.setObject(image, forKey: key)
        return LoadedImage(image: image)
    }

    /// Total size of the cached pictures on disk.
    static func totalBytes() -> Int64 {
        let files: [URL] = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        var total: Int64 = 0
        for file in files {
            total += Int64((try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }

    /// Removes the oldest pictures until the total is at 80 % of `limit`. Does nothing below `limit`.
    static func trim(limit: Int64) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files: [URL] = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []

        var entries: [(url: URL, size: Int64, date: Date)] = []
        var total: Int64 = 0
        for file in files {
            let values: URLResourceValues? = try? file.resourceValues(forKeys: Set(keys))
            let size: Int64 = Int64(values?.fileSize ?? 0)
            total += size
            entries.append((url: file, size: size, date: values?.contentModificationDate ?? .distantPast))
        }
        guard total > limit else { return }

        entries.sort { (lhs: (url: URL, size: Int64, date: Date), rhs: (url: URL, size: Int64, date: Date)) -> Bool in
            lhs.date < rhs.date
        }
        let target: Int64 = limit / 10 * 8
        for entry in entries {
            if total <= target { break }
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }

    /// Frees disk space; used by "Remove all offline copies" if wanted.
    static func removeAll() {
        memory.removeAllObjects()
        try? FileManager.default.removeItem(at: directory)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    // MARK: Helpers

    private static func download(_ url: URL) async -> Data? {
        var request: URLRequest = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 15)
        request.setValue("image/*", forHTTPHeaderField: "Accept")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, http.statusCode == 200,
              !data.isEmpty, data.count <= maxBytes else { return nil }
        return data
    }

    private static func decode(_ data: Data, maxPixel: Int) -> NSImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways : true,
            kCGImageSourceCreateThumbnailWithTransform   : true,
            kCGImageSourceShouldCacheImmediately         : true,
            kCGImageSourceThumbnailMaxPixelSize          : maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }

    private static func memoryKey(_ url: URL, _ maxPixel: Int) -> NSString {
        "\(url.absoluteString)#\(maxPixel)" as NSString
    }

    private static func hash(_ string: String) -> String {
        SHA256.hash(data: Data(string.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func isKnownFailure(_ url: URL) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return failed.contains(url.absoluteString)
    }

    private static func markFailed(_ url: URL) {
        lock.lock(); defer { lock.unlock() }
        failed.insert(url.absoluteString)
    }
}

// MARK: - Site icons

nonisolated enum FaviconStore {
    /// Where a site's icon usually lives. No third-party icon service is used,
    /// so nothing about the user's subscriptions leaves the Mac except the request to the site itself.
    static func candidates(for site: URL) -> [URL] {
        guard site.scheme != nil, let host = site.host else { return [] }
        var origin = "https://\(host)"
        if let port = site.port { origin += ":\(port)" }
        return ["/apple-touch-icon.png", "/favicon.ico"].compactMap { URL(string: origin + $0) }
    }

    @concurrent
    static func icon(for site: URL, maxPixel: Int) async -> LoadedImage? {
        for url in candidates(for: site) {
            if let loaded = await ImageCache.load(url, maxPixel: maxPixel) { return loaded }
        }
        return nil
    }
}

// MARK: - First image of an article

nonisolated enum ArticleImage {
    private static let imgTag: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"<img\b[^>]*?\bsrc\s*=\s*["']([^"']+)["'][^>]*>"#,
        options: [.caseInsensitive])

    private static let skipHints: [String] = ["pixel", "tracker", "tracking", "feedburner", "emoji", "spacer", "1x1", "blank.gif"]

    static func firstURL(in html: String?, base: URL?) -> URL? {
        guard let html, !html.isEmpty, let imgTag else { return nil }
        let head = String(html.prefix(40_000))
        let range: NSRange = NSRange(head.startIndex..., in: head)

        for match in imgTag.matches(in: head, range: range) {
            guard let tagRange = Range(match.range, in: head),
                  let srcRange = Range(match.range(at: 1), in: head) else { continue }

            let tag: String = head[tagRange].lowercased()
            if skipHints.contains(where: { tag.contains($0) }) { continue }
            if tiny(tag, attribute: "width") || tiny(tag, attribute: "height") { continue }

            let raw: String = head[srcRange]
                .replacingOccurrences(of: "&amp;", with: "&")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.hasPrefix("data:") else { continue }

            let resolved: URL?
            if raw.hasPrefix("//") {
                resolved = URL(string: "https:" + raw)
            } else if let base {
                resolved = URL(string: raw, relativeTo: base)?.absoluteURL
            } else {
                resolved = URL(string: raw)
            }
            if let url = resolved, let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
                return url
            }
        }
        return nil
    }

    /// width="1" / height='16' style hints for tracking pixels and icons.
    private static func tiny(_ tag: String, attribute: String) -> Bool {
        guard let found = tag.range(of: attribute + "=") else { return false }
        let digits: Substring = tag[found.upperBound...]
            .drop(while: { $0 == "\"" || $0 == "'" })
            .prefix(while: { $0.isNumber })
        guard let value = Int(digits) else { return false }
        return value <= 48
    }
}
