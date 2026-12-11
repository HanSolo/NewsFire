//
//  ReaderStore.swift
//  NewsFire
//
//  Offline copies of full articles (cleaned HTML with images inlined as data: URLs),
//  stored as one file per article. Keeping them outside SwiftData means no schema change.
//

import Foundation

nonisolated enum ReaderStore {

    static var directory: URL {
        let base: URL = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let url: URL = base.appendingPathComponent("NewsFire", isDirectory: true)
            .appendingPathComponent("Reader", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func fileURL(for id: UUID) -> URL {
        directory.appendingPathComponent("\(id.uuidString).html")
    }

    static func exists(_ id: UUID) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: id).path)
    }

    static func load(_ id: UUID) -> String? {
        try? String(contentsOf: fileURL(for: id), encoding: .utf8)
    }

    static func save(_ html: String, for id: UUID) throws {
        try html.write(to: fileURL(for: id), atomically: true, encoding: .utf8)
    }

    static func remove(_ id: UUID) {
        try? FileManager.default.removeItem(at: fileURL(for: id))
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Deletes offline copies whose article no longer exists.
    static func removeOrphans(keeping ids: Set<UUID>) {
        let files: [URL] = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "html" {
            if let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent), !ids.contains(id) {
                try? FileManager.default.removeItem(at: file)
            }
        }
    }

    static func totalBytes() -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey]
        let files: [URL] = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys)) ?? []
        return files.reduce(0) { sum, url in
            sum + Int64((try? url.resourceValues(forKeys: Set(keys)).fileSize) ?? 0)
        }
    }
}

/// Which feeds download full articles for offline reading. Kept in UserDefaults
/// so that it needs no change to the SwiftData schema.
nonisolated enum OfflineFeeds {
    private static let key: String = "offlineFeedIDs"

    static func isEnabled(_ feedID: UUID) -> Bool {
        (UserDefaults.standard.stringArray(forKey: key) ?? []).contains(feedID.uuidString)
    }

    static func set(_ enabled: Bool, for feedID: UUID) {
        var ids: Set<String> = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        if enabled { ids.insert(feedID.uuidString) } else { ids.remove(feedID.uuidString) }
        UserDefaults.standard.set(Array(ids), forKey: key)
    }
}
