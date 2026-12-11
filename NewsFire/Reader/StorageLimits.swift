//
//  StorageLimits.swift
//  NewsFire
//
//  Keeps the disk space used by offline copies and cached pictures within limits.
//
//  Offline copies (saved reader pages): one cap, chosen in Settings. When it is exceeded, copies are
//  removed until the total is at 90 % of the cap, in this order: copies whose article is gone, then
//  copies of read articles, then of unread ones, and favorites last. The oldest go first within each group.
//
//  Cached pictures: a fixed cap, the oldest files are removed first. They are downloaded again if needed.
//

import Foundation
import SwiftData

nonisolated enum OfflineLimit {
    static let key: String = "offlineLimitMB"

    /// Megabytes; 0 means no limit.
    static var megabytes: Int {
        (UserDefaults.standard.object(forKey: key) as? Int) ?? 1024
    }

    static var bytes: Int64? {
        let mb: Int = megabytes
        return mb > 0 ? Int64(mb) * 1_048_576 : nil
    }

    /// Pictures: independent of the setting above.
    static let pictureBytes: Int64 = 300 * 1_048_576

    static let choices: [(label: String, megabytes: Int)] = [
        ("250 MB", 250), ("500 MB", 500), ("1 GB", 1024), ("2 GB", 2048), ("5 GB", 5120), ("No limit", 0)
    ]

    @MainActor private static var lastRun: Date = .distantPast

    /// Removes orphaned offline copies, trims both stores to their limits. Without `force`, at most every 5 minutes.
    @MainActor
    static func enforce(context: ModelContext, force: Bool = false) {
        if !force, Date.now.timeIntervalSince(lastRun) < 300 { return }
        lastRun = .now

        var descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>()
        descriptor.propertiesToFetch = [\Article.id, \Article.isRead, \Article.isFavorite]
        guard let articles = try? context.fetch(descriptor) else { return }

        // Lower number = removed earlier.
        var priorities: [UUID: Int] = [:]
        for article in articles {
            priorities[article.id] = article.isFavorite ? 2 : (article.isRead ? 0 : 1)
        }
        let ids   : Set<UUID> = Set(priorities.keys)
        let limit : Int64?    = bytes

        Task.detached {
            ReaderStore.removeOrphans(keeping: ids)
            if let limit { ReaderStore.trim(limit: limit, priorities: priorities) }
            ImageCache.trim(limit: pictureBytes)
        }
    }

    /// The Articles database, in bytes (with its journal files).
    static func databaseBytes(at base: URL) -> Int64 {
        var total: Int64 = 0
        for suffix in ["", "-wal", "-shm"] {
            let url: URL = URL(fileURLWithPath: base.path + suffix)
            total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        return total
    }
}

nonisolated extension ReaderStore {

    /// Removes offline copies until the total is at 90 % of `limit`. Does nothing if the total is below `limit`.
    static func trim(limit: Int64, priorities: [UUID: Int]) {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        let files: [URL] = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []

        struct Entry {
            let url      : URL
            let size     : Int64
            let date     : Date
            let priority : Int
        }

        var entries: [Entry] = []
        var total: Int64 = 0
        for file in files where file.pathExtension == "html" {
            let values: URLResourceValues? = try? file.resourceValues(forKeys: Set(keys))
            let size: Int64 = Int64(values?.fileSize ?? 0)
            total += size
            let id: UUID? = UUID(uuidString: file.deletingPathExtension().lastPathComponent)
            let priority: Int = id.flatMap { priorities[$0] } ?? -1
            entries.append(Entry(url: file, size: size, date: values?.contentModificationDate ?? .distantPast, priority: priority))
        }
        guard total > limit else { return }

        entries.sort { (lhs: Entry, rhs: Entry) -> Bool in
            lhs.priority != rhs.priority ? lhs.priority < rhs.priority : lhs.date < rhs.date
        }

        let target: Int64 = limit / 10 * 9
        for entry in entries {
            if total <= target { break }
            try? FileManager.default.removeItem(at: entry.url)
            total -= entry.size
        }
    }
}
