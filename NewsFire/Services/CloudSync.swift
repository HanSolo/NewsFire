//
//  CloudSync.swift
//  NewsFire
//
//  Syncs the feeds (address, name, group) and which articles are read between the Macs of one
//  iCloud account, with CKSyncEngine and the private CloudKit database. Articles themselves are not
//  synced: every Mac downloads them from the feeds.
//
//  Two kinds of records live in one zone:
//    "feed-<key>"  address, name and group of a feed. The key is a hash of the feed address, so the
//                  same feed added on two Macs becomes one record, not two feeds.
//    "read-<key>"  the read articles of that feed, as 64-bit hashes of their guids, oldest first.
//
//  Read state only grows: an article that is read on one Mac is read on all. Marking an article
//  as unread again is not synced. Feeds and groups are matched by address and by name.
//

import Foundation
import SwiftData
import CloudKit
import CryptoKit
import Observation
import AppKit
import os

// MARK: - Names and hashes

nonisolated enum CloudKeys {
    static let containerID : String = "iCloud.eu.hansolo.NewsFire"
    static let zoneName    : String = "NewsFire"
    static let feedPrefix  : String = "feed-"
    static let readPrefix  : String = "read-"
    static let feedType    : String = "Feed"
    static let readType    : String = "ReadState"
    static let favPrefix   : String = "fav-"
    static let favType     : String = "Favorite"
    /// How much of the summary of a favorite is kept in the cloud.
    static let maxSummary  : Int    = 20_000

    /// Record name of a favorite: the feed key and the hash of the article's identifier.
    static func favoriteName(feedKey: String, hash: Int64) -> String {
        favPrefix + feedKey + "-" + String(format: "%016llx", UInt64(bitPattern: hash))
    }

    static func parseFavorite(_ name: String) -> (feedKey: String, hash: Int64)? {
        guard name.hasPrefix(favPrefix) else { return nil }
        let parts: [Substring] = name.dropFirst(favPrefix.count).split(separator: "-")
        guard parts.count == 2, let value = UInt64(parts[1], radix: 16) else { return nil }
        return (String(parts[0]), Int64(bitPattern: value))
    }
    /// How many read articles are kept per feed in the cloud.
    static let maxHashes   : Int    = 2000

    /// The same feed gets the same key on every Mac: lower case, https, no trailing slash.
    static func feedKey(_ url: URL) -> String {
        var text: String = url.absoluteString.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if text.hasPrefix("http://") { text = "https://" + String(text.dropFirst("http://".count)) }
        while text.hasSuffix("/") { text.removeLast() }
        let digest: SHA256.Digest = SHA256.hash(data: Data(text.utf8))
        var hex: String = ""
        for byte in digest.prefix(16) { hex += String(format: "%02x", byte) }
        return hex
    }

    static func articleHash(_ guid: String) -> Int64 {
        let digest: SHA256.Digest = SHA256.hash(data: Data(guid.utf8))
        let bytes: Data = Data(digest.prefix(8))
        return bytes.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Int64 in
            raw.loadUnaligned(as: Int64.self)
        }
    }

    static func encode(_ hashes: [Int64]) -> Data {
        var data: Data = Data()
        data.reserveCapacity(hashes.count * 8)
        for hash in hashes {
            withUnsafeBytes(of: hash) { (raw: UnsafeRawBufferPointer) in data.append(contentsOf: raw) }
        }
        return data
    }

    static func decode(_ data: Data) -> [Int64] {
        let count: Int = data.count / 8
        var result: [Int64] = []
        result.reserveCapacity(count)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for index in 0..<count {
                result.append(raw.loadUnaligned(fromByteOffset: index * 8, as: Int64.self))
            }
        }
        return result
    }
}

/// Everything the sync keeps between two launches.
nonisolated struct CloudSyncFile: Codable {
    var engineState  : Data?             = nil
    /// Change tags of the records, by record name, so a save is not taken for a conflict.
    var systemFields : [String: Data]    = [:]
    /// Feed key -> signature of the feed at the last upload or download.
    var pushedFeeds  : [String: String]  = [:]
    /// Feed key -> hashes of the read articles, oldest first.
    var read         : [String: [Int64]] = [:]
    /// Record names of the favorites that are in iCloud. Optional, so files written before this existed still load.
    var favorites    : [String]?         = nil

    static var fileURL: URL {
        let base: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder: URL = base.appendingPathComponent("NewsFire", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("CloudSync.json")
    }
}

// MARK: - The sync

/// What is kept of a favorite article in iCloud, so another Mac can show it even when the feed no longer lists it.
fileprivate struct FavoriteSnapshot {
    let feedKey   : String
    let guid      : String
    let title     : String
    let link      : String
    let published : Date?
    let summary   : String
    let author    : String
    let imageURL  : String
}

@MainActor
@Observable
final class CloudSync: CKSyncEngineDelegate {
    static let shared: CloudSync = CloudSync()
    static let enabledKey: String = "iCloudSyncEnabled"

    /// What the settings show.
    private(set) var status   : String = "Off"
    private(set) var lastSync : Date?  = nil
    /// Counters and the last problem, so a test on two Macs shows what happened.
    private(set) var detail   : String = ""
    @ObservationIgnored private var sentCount     : Int     = 0
    @ObservationIgnored private var receivedFeeds : Int     = 0
    @ObservationIgnored private var receivedReads : Int     = 0
    @ObservationIgnored private var lastError     : String? = nil
    @ObservationIgnored private var retryIDs      : Set<CKRecord.ID> = Set<CKRecord.ID>()
    @ObservationIgnored private var retryTask     : Task<Void, Never>?
    @ObservationIgnored private let log           : Logger  = Logger(subsystem: "eu.hansolo.NewsFire", category: "CloudSync")

    @ObservationIgnored private var engine        : CKSyncEngine?
    @ObservationIgnored private var starting      : Bool                  = false
    @ObservationIgnored private var modelContext  : ModelContext?
    @ObservationIgnored private var file          : CloudSyncFile         = CloudSyncFile()
    @ObservationIgnored private var readSets      : [String: Set<Int64>]  = [:]

    @ObservationIgnored private var feedsDirty        : Bool            = false
    @ObservationIgnored private var dirtyReadFeeds    : Set<UUID>       = Set<UUID>()
    @ObservationIgnored private var allReadDirty      : Bool            = false
    @ObservationIgnored private var favoritesDirty    : Bool            = false
    @ObservationIgnored private var pushedFavorites   : Set<String>     = Set<String>()
    @ObservationIgnored private var favoriteSnapshots : [String: FavoriteSnapshot] = [:]
    @ObservationIgnored private var deferredFavorites : [String: CKRecord]         = [:]
    @ObservationIgnored private var receivedFavorites : Int             = 0
    @ObservationIgnored private var scanning          : Bool            = false
    @ObservationIgnored private var scanAgain         : Bool            = false
    @ObservationIgnored private var scannedReadIDs    : Set<UUID>       = Set<UUID>()
    @ObservationIgnored private var lastReadCount     : Int             = -1
    @ObservationIgnored private var reconcileTask     : Task<Void, Never>?
    @ObservationIgnored private var reconcileSince    : Date?
    @ObservationIgnored private var saveTask          : Task<Void, Never>?
    @ObservationIgnored private var timerTask         : Task<Void, Never>?
    @ObservationIgnored private var lastSyncRequest   : Date            = .distantPast
    @ObservationIgnored private var saveObserver      : NSObjectProtocol?
    @ObservationIgnored private var activeObserver    : NSObjectProtocol?

    private var zoneID: CKRecordZone.ID {
        CKRecordZone.ID(zoneName: CloudKeys.zoneName, ownerName: CKCurrentUserDefaultName)
    }

    private init() {}

    var isOn: Bool { engine != nil }

    // MARK: Switching on and off

    /// Called once at launch.
    func startIfEnabled(context: ModelContext) {
        modelContext = context
        guard UserDefaults.standard.bool(forKey: Self.enabledKey) else { return }
        start()
    }

    func setEnabled(_ enabled: Bool, context: ModelContext) {
        modelContext = context
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if enabled { start() } else { stop(forgetState: true); status = "Off" }
    }

    private func start() {
        guard engine == nil, !starting, modelContext != nil else { return }
        if AppContainer.isFallback {
            status = "Paused: NewsFire had to start with an empty database, so nothing is synced."
            return
        }

        starting = true
        status   = "Connecting to iCloud…"

        Task { @MainActor in
            defer { starting = false }

            let container: CKContainer = CKContainer(identifier: CloudKeys.containerID)
            let account: CKAccountStatus
            do {
                account = try await container.accountStatus()
            } catch {
                status = "iCloud is not available: \(error.localizedDescription)"
                return
            }
            guard account == .available else {
                status = Self.message(for: account)
                return
            }

            loadFile()
            let state: CKSyncEngine.State.Serialization? = decodeState(file.engineState)
            let configuration: CKSyncEngine.Configuration = CKSyncEngine.Configuration(
                database: container.privateCloudDatabase, stateSerialization: state, delegate: self)
            let created: CKSyncEngine = CKSyncEngine(configuration)
            engine = created

            created.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            observe()
            markEverythingDirty()
            scheduleReconcile(delay: 1)
            startTimer()
            status = "Syncing…"
        }
    }

    private func stop(forgetState: Bool) {
        engine = nil
        reconcileTask?.cancel()
        saveTask?.cancel()
        timerTask?.cancel()
        retryTask?.cancel()
        retryIDs = Set<CKRecord.ID>()
        if let saveObserver   { NotificationCenter.default.removeObserver(saveObserver) }
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        saveObserver   = nil
        activeObserver = nil
        feedsDirty     = false
        dirtyReadFeeds = Set<UUID>()
        scannedReadIDs = Set<UUID>()
        lastReadCount  = -1
        scanAgain      = false
        favoritesDirty    = false
        favoriteSnapshots = [:]
        deferredFavorites = [:]
        if forgetState {
            file     = CloudSyncFile()
            readSets = [:]
            pushedFavorites = Set<String>()
            try? FileManager.default.removeItem(at: CloudSyncFile.fileURL)
        }
    }

    private func refreshDetail() {
        var text: String = "sent \(sentCount), received \(receivedFeeds) feeds, \(receivedReads) read lists and \(receivedFavorites) favorites"
        if let lastError { text += ". Last problem: \(lastError)" }
        detail = text
    }

    private func scheduleRetry(of id: CKRecord.ID) {
        retryIDs.insert(id)
        retryTask?.cancel()
        retryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, let self, let engine = self.engine else { return }
            var changes: [CKSyncEngine.PendingRecordZoneChange] = []
            for retryID in self.retryIDs { changes.append(.saveRecord(retryID)) }
            self.retryIDs = Set<CKRecord.ID>()
            engine.state.add(pendingRecordZoneChanges: changes)
        }
    }

    private func report(_ error: String) {
        lastError = error
        status    = "Problem: \(error)"
        log.error("\(error, privacy: .public)")
        refreshDetail()
    }

    private static func message(for account: CKAccountStatus) -> String {
        switch account {
            case .noAccount            : "Sign in to iCloud in System Settings to sync."
            case .restricted           : "iCloud is restricted on this Mac."
            case .temporarilyUnavailable: "iCloud is temporarily unavailable. It will be tried again."
            default                    : "iCloud is not available."
        }
    }

    // MARK: Triggers

    private func observe() {
        saveObserver = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: .main) { [weak self] (note: Notification) in
            let updated  : [PersistentIdentifier] = note.userInfo?[ModelContext.NotificationKey.updatedIdentifiers.rawValue]  as? [PersistentIdentifier] ?? []
            let inserted : [PersistentIdentifier] = note.userInfo?[ModelContext.NotificationKey.insertedIdentifiers.rawValue] as? [PersistentIdentifier] ?? []
            let deleted  : [PersistentIdentifier] = note.userInfo?[ModelContext.NotificationKey.deletedIdentifiers.rawValue]  as? [PersistentIdentifier] ?? []
            MainActor.assumeIsolated {
                self?.contextSaved(updated: updated, inserted: inserted, deleted: deleted)
            }
        }
        activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] (_: Notification) in
            MainActor.assumeIsolated { self?.syncNow(minimumGap: 30) }
        }
    }

    /// Fetches and sends now, unless that happened a moment ago.
    func syncNow(minimumGap: TimeInterval = 0) {
        guard let engine, Date().timeIntervalSince(lastSyncRequest) >= minimumGap else { return }
        lastSyncRequest = .now
        Task { @MainActor in
            do {
                try await engine.fetchChanges()
                try await engine.sendChanges()
            } catch {
                report("Sync failed: \(error.localizedDescription)")
            }
        }
    }

    /// Without push messages (or when one is missed) the changes of the other Macs are fetched now and then.
    private func startTimer() {
        timerTask?.cancel()
        timerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(600))
                guard !Task.isCancelled else { return }
                self?.syncNow(minimumGap: 300)
            }
        }
    }

    private func contextSaved(updated: [PersistentIdentifier], inserted: [PersistentIdentifier], deleted: [PersistentIdentifier]) {
        guard engine != nil, let modelContext else { return }

        if !inserted.isEmpty || !deleted.isEmpty { feedsDirty = true }
        for identifier in updated {
            if let article = modelContext.model(for: identifier) as? Article {
                if let feedID = article.feed?.id { dirtyReadFeeds.insert(feedID) }
            } else {
                feedsDirty = true      // a feed or a group changed
            }
        }
        if feedsDirty || !dirtyReadFeeds.isEmpty { scheduleReconcile() }
    }

    /// Called whenever the read state may have changed (from `SyncManager.publishSnapshot`, which every way of
    /// marking articles as read ends in). This does not depend on what the save notification contains.
    func noteLocalChange() {
        guard engine != nil else { return }
        allReadDirty = true
        scheduleReconcile()
    }

    /// Called when an article was marked or unmarked as a favorite.
    func noteFavoritesChanged() {
        guard engine != nil else { return }
        favoritesDirty = true
        scheduleReconcile()
    }

    private func markEverythingDirty() {
        guard let modelContext else { return }
        feedsDirty     = true
        favoritesDirty = true
        let feeds: [Feed] = (try? modelContext.fetch(FetchDescriptor<Feed>())) ?? []
        for feed in feeds where !feed.isSavedPages { dirtyReadFeeds.insert(feed.id) }
    }

    /// Looks at the local changes once things have been quiet for a few seconds, at the latest after a minute.
    private func scheduleReconcile(delay: Double = 4) {
        let now: Date = .now
        if reconcileSince == nil { reconcileSince = now }
        let waited: TimeInterval = now.timeIntervalSince(reconcileSince ?? now)
        let wait: Double = waited >= 60 ? 0.1 : delay

        reconcileTask?.cancel()
        reconcileTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            self.reconcileSince = nil
            self.reconcileLocal()
        }
    }

    // MARK: Local changes -> cloud

    private func signature(of feed: Feed) -> String {
        "\(feed.feedURL.absoluteString)|\(feed.title)|\(feed.siteURL?.absoluteString ?? "")|\(feed.folder?.name ?? "")"
    }

    private func feedRecordID(_ key: String) -> CKRecord.ID {
        CKRecord.ID(recordName: CloudKeys.feedPrefix + key, zoneID: zoneID)
    }

    private func readRecordID(_ key: String) -> CKRecord.ID {
        CKRecord.ID(recordName: CloudKeys.readPrefix + key, zoneID: zoneID)
    }

    private func feedsByKey() -> [String: Feed] {
        guard let modelContext else { return [:] }
        let feeds: [Feed] = (try? modelContext.fetch(FetchDescriptor<Feed>())) ?? []
        var result: [String: Feed] = [:]
        for feed in feeds where !feed.isSavedPages { result[CloudKeys.feedKey(feed.feedURL)] = feed }
        return result
    }

    private func reconcileLocal() {
        guard let engine, !AppContainer.isFallback else { return }

        let local: [String: Feed] = feedsByKey()
        var changes: [CKSyncEngine.PendingRecordZoneChange] = []

        if feedsDirty {
            feedsDirty     = false
            favoritesDirty = true      // the favorites of a feed that is gone go with it

            for (key, feed) in local {
                let current: String = signature(of: feed)
                if file.pushedFeeds[key] != current {
                    file.pushedFeeds[key] = current
                    changes.append(.saveRecord(feedRecordID(key)))
                }
            }

            // Feeds that were synced before and are gone now. If every feed is gone, that is more likely a
            // problem with the database than a decision, so nothing is deleted in the cloud then.
            var gone: [String] = []
            for key in file.pushedFeeds.keys where local[key] == nil { gone.append(key) }
            let looksLikeLoss: Bool = local.isEmpty && file.pushedFeeds.count > 3
            if !looksLikeLoss {
                for key in gone {
                    file.pushedFeeds[key]   = nil
                    file.read[key]          = nil
                    readSets[key]           = nil
                    file.systemFields[CloudKeys.feedPrefix + key] = nil
                    file.systemFields[CloudKeys.readPrefix + key] = nil
                    engine.state.remove(pendingRecordZoneChanges: [.saveRecord(feedRecordID(key)), .saveRecord(readRecordID(key))])
                    changes.append(.deleteRecord(feedRecordID(key)))
                    changes.append(.deleteRecord(readRecordID(key)))
                }
            }
        }

        let readDirty: Bool = allReadDirty || !dirtyReadFeeds.isEmpty
        allReadDirty   = false
        dirtyReadFeeds = Set<UUID>()

        if favoritesDirty {
            favoritesDirty = false
            changes.append(contentsOf: reconcileFavorites(engine: engine))
        }

        log.info("Local check: \(changes.count) records to send")
        if !changes.isEmpty {
            engine.state.add(pendingRecordZoneChanges: changes)
            scheduleFileSave()
        }
        if readDirty { startReadScan() }
    }

    // MARK: Favorites

    private func favoriteRecordID(_ name: String) -> CKRecord.ID {
        CKRecord.ID(recordName: name, zoneID: zoneID)
    }

    /// The favorites of this Mac, by record name.
    private func currentFavorites() -> [String: FavoriteSnapshot] {
        guard let modelContext else { return [:] }
        let descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(predicate: #Predicate<Article> { $0.isFavorite == true })
        let articles: [Article] = (try? modelContext.fetch(descriptor)) ?? []

        var result: [String: FavoriteSnapshot] = [:]
        for article in articles {
            guard let feed = article.feed, !feed.isSavedPages else { continue }
            let key: String  = CloudKeys.feedKey(feed.feedURL)
            let name: String = CloudKeys.favoriteName(feedKey: key, hash: CloudKeys.articleHash(article.guid))
            result[name] = FavoriteSnapshot(feedKey   : key,
                                            guid      : article.guid,
                                            title     : article.title,
                                            link      : article.link?.absoluteString ?? "",
                                            published : article.published,
                                            summary   : String((article.summary ?? "").prefix(CloudKeys.maxSummary)),
                                            author    : article.author ?? "",
                                            imageURL  : article.imageURL?.absoluteString ?? "")
        }
        return result
    }

    /// Compares the favorites with what was sent before: new ones are saved, removed ones are deleted in the cloud.
    private func reconcileFavorites(engine: CKSyncEngine) -> [CKSyncEngine.PendingRecordZoneChange] {
        let current: [String: FavoriteSnapshot] = currentFavorites()
        var changes: [CKSyncEngine.PendingRecordZoneChange] = []

        for (name, snapshot) in current where !pushedFavorites.contains(name) {
            favoriteSnapshots[name] = snapshot
            pushedFavorites.insert(name)
            changes.append(.saveRecord(favoriteRecordID(name)))
        }

        // Without any favorite, but with several in the cloud, the database is more likely damaged than emptied.
        let looksLikeLoss: Bool = current.isEmpty && pushedFavorites.count > 3
        if !looksLikeLoss {
            var gone: [String] = []
            for name in pushedFavorites where current[name] == nil { gone.append(name) }
            for name in gone {
                pushedFavorites.remove(name)
                favoriteSnapshots[name]  = nil
                file.systemFields[name]  = nil
                engine.state.remove(pendingRecordZoneChanges: [.saveRecord(favoriteRecordID(name))])
                changes.append(.deleteRecord(favoriteRecordID(name)))
            }
        }
        scheduleFileSave()
        return changes
    }

    // MARK: Read state scan

    /// Looks for articles that were read since the last look. Every article is looked at once only, and the work
    /// is done in small slices, so the app stays responsive even with thousands of articles.
    private func startReadScan() {
        if scanning {
            scanAgain = true
            return
        }
        scanning = true
        Task { @MainActor [weak self] in
            guard let self else { return }
            await self.scanRead()
            self.scanning = false
            if self.scanAgain {
                self.scanAgain = false
                self.startReadScan()
            }
        }
    }

    private func scanRead() async {
        guard let modelContext, engine != nil, !AppContainer.isFallback else { return }

        // One cheap count first: nothing changed, nothing to do.
        let readPredicate: Predicate<Article> = #Predicate<Article> { $0.isRead }
        let total: Int = (try? modelContext.fetchCount(FetchDescriptor<Article>(predicate: readPredicate))) ?? 0
        if total == lastReadCount { return }

        // Only id and guid are loaded, not the (large) article texts.
        var descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(predicate: readPredicate)
        descriptor.propertiesToFetch = [\Article.id, \Article.guid]
        let readArticles: [Article] = (try? modelContext.fetch(descriptor)) ?? []

        var added: [String: [Int64]] = [:]
        var keysByFeed: [UUID: String] = [:]
        var handled: Int = 0

        for article in readArticles {
            handled += 1
            if handled % 250 == 0 { await Task.yield() }
            if scannedReadIDs.contains(article.id) { continue }
            scannedReadIDs.insert(article.id)

            guard let feed = article.feed, !feed.isSavedPages else { continue }
            let key: String
            if let cached = keysByFeed[feed.id] {
                key = cached
            } else {
                key = CloudKeys.feedKey(feed.feedURL)
                keysByFeed[feed.id] = key
            }
            let hash: Int64 = CloudKeys.articleHash(article.guid)
            if readSets[key, default: Set<Int64>()].insert(hash).inserted {
                added[key, default: [Int64]()].append(hash)
            }
        }
        lastReadCount = total

        guard let engine, !added.isEmpty else { return }
        var changes: [CKSyncEngine.PendingRecordZoneChange] = []
        for (key, hashes) in added {
            var list: [Int64] = file.read[key] ?? []
            list.append(contentsOf: hashes)
            if list.count > CloudKeys.maxHashes {
                list.removeFirst(list.count - CloudKeys.maxHashes)
                readSets[key] = Set<Int64>(list)
            }
            file.read[key] = list
            changes.append(.saveRecord(readRecordID(key)))
        }
        engine.state.add(pendingRecordZoneChanges: changes)
        scheduleFileSave()
        log.info("Read scan: \(added.count) feeds with new read articles")
    }

    // MARK: Read state for new articles

    /// The hashes of the articles that are known to be read on another Mac. Empty when sync is off.
    func syncedRead(for feed: Feed) -> Set<Int64> {
        guard engine != nil, !readSets.isEmpty else { return Set<Int64>() }
        return readSets[CloudKeys.feedKey(feed.feedURL)] ?? Set<Int64>()
    }

    // MARK: Building records

    private func encodedSystemFields(_ record: CKRecord) -> Data {
        let coder: NSKeyedArchiver = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    private func baseRecord(type: String, id: CKRecord.ID) -> CKRecord {
        if let data = file.systemFields[id.recordName],
           let coder = try? NSKeyedUnarchiver(forReadingFrom: data) {
            coder.requiresSecureCoding = true
            let restored: CKRecord? = CKRecord(coder: coder)
            coder.finishDecoding()
            if let restored { return restored }
        }
        return CKRecord(recordType: type, recordID: id)
    }

    private func buildRecord(_ id: CKRecord.ID, feeds: [String: Feed]) -> CKRecord? {
        let name: String = id.recordName

        if name.hasPrefix(CloudKeys.feedPrefix) {
            let key: String = String(name.dropFirst(CloudKeys.feedPrefix.count))
            guard let feed = feeds[key] else { return nil }
            let record: CKRecord = baseRecord(type: CloudKeys.feedType, id: id)
            record["url"]     = feed.feedURL.absoluteString as CKRecordValue
            record["title"]   = feed.title as CKRecordValue
            record["siteURL"] = (feed.siteURL?.absoluteString ?? "") as CKRecordValue
            record["folder"]  = (feed.folder?.name ?? "") as CKRecordValue
            return record
        }

        if name.hasPrefix(CloudKeys.readPrefix) {
            let key: String = String(name.dropFirst(CloudKeys.readPrefix.count))
            guard let hashes = file.read[key], !hashes.isEmpty else { return nil }
            let record: CKRecord = baseRecord(type: CloudKeys.readType, id: id)
            record["read"] = CloudKeys.encode(hashes) as CKRecordValue
            return record
        }

        if name.hasPrefix(CloudKeys.favPrefix) {
            if favoriteSnapshots[name] == nil {
                let fresh: [String: FavoriteSnapshot] = currentFavorites()
                for (key, value) in fresh { favoriteSnapshots[key] = value }
            }
            guard let snapshot = favoriteSnapshots[name] else { return nil }
            let record: CKRecord = baseRecord(type: CloudKeys.favType, id: id)
            record["feed"]      = snapshot.feedKey as CKRecordValue
            record["guid"]      = snapshot.guid as CKRecordValue
            record["title"]     = snapshot.title as CKRecordValue
            record["link"]      = snapshot.link as CKRecordValue
            record["summary"]   = snapshot.summary as CKRecordValue
            record["author"]    = snapshot.author as CKRecordValue
            record["imageURL"]  = snapshot.imageURL as CKRecordValue
            record["published"] = snapshot.published as CKRecordValue?
            return record
        }
        return nil
    }

    // MARK: CKSyncEngineDelegate

    func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
        switch event {
            case .stateUpdate(let update):
                file.engineState = try? JSONEncoder().encode(update.stateSerialization)
                scheduleFileSave()

            case .accountChange(let change):
                handleAccount(change)

            case .fetchedDatabaseChanges(let changes):
                handleDatabaseChanges(changes, engine: syncEngine)

            case .fetchedRecordZoneChanges(let changes):
                handleFetched(changes)

            case .sentRecordZoneChanges(let sent):
                handleSent(sent, engine: syncEngine)

            case .willFetchChanges, .willSendChanges:
                status = "Syncing…"

            case .didFetchChanges, .didSendChanges:
                lastSync = .now
                if let lastError { status = "Problem: \(lastError)" } else { status = "Up to date" }
                refreshDetail()

            default:
                break
        }
    }

    func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext, syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        let scope: CKSyncEngine.SendChangesOptions.Scope = context.options.scope
        var changes: [CKSyncEngine.PendingRecordZoneChange] = []
        for change in syncEngine.state.pendingRecordZoneChanges where scope.contains(change) {
            changes.append(change)
            if changes.count >= 50 { break }
        }
        guard !changes.isEmpty else { return nil }

        let feeds: [String: Feed] = feedsByKey()
        var toSave   : [CKRecord]    = []
        var toDelete : [CKRecord.ID] = []
        for change in changes {
            switch change {
                case .saveRecord(let id):
                    if let record = buildRecord(id, feeds: feeds) {
                        toSave.append(record)
                    } else {
                        syncEngine.state.remove(pendingRecordZoneChanges: [change])   // nothing left to send
                    }
                case .deleteRecord(let id):
                    toDelete.append(id)
                @unknown default:
                    break
            }
        }

        if toSave.isEmpty && toDelete.isEmpty {
            return await nextRecordZoneChangeBatch(context, syncEngine: syncEngine)
        }
        return CKSyncEngine.RecordZoneChangeBatch(recordsToSave: toSave, recordIDsToDelete: toDelete, atomicByZone: false)
    }

    // MARK: Events

    private func handleAccount(_ change: CKSyncEngine.Event.AccountChange) {
        switch change.changeType {
            case .signIn:
                break
            case .signOut, .switchAccounts:
                // The data of the old account must not end up in the new one.
                stop(forgetState: true)
                UserDefaults.standard.set(false, forKey: Self.enabledKey)
                status = "The iCloud account changed. Turn sync on again to start over."
            @unknown default:
                break
        }
    }

    private func handleDatabaseChanges(_ changes: CKSyncEngine.Event.FetchedDatabaseChanges, engine: CKSyncEngine) {
        for deletion in changes.deletions where deletion.zoneID == zoneID {
            // The data in iCloud was deleted (or reset): upload everything again.
            file.systemFields = [:]
            file.pushedFeeds  = [:]
            pushedFavorites   = Set<String>()
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
            markEverythingDirty()
            scheduleReconcile(delay: 1)
        }
    }

    private func handleFetched(_ changes: CKSyncEngine.Event.FetchedRecordZoneChanges) {
        guard let modelContext else { return }
        var feeds: [String: Feed] = feedsByKey()
        var readChanged: Bool = false
        var feedsChanged: Bool = false
        var favChanged: Bool = false
        var favoriteRecords: [CKRecord] = []

        log.info("Fetched \(changes.modifications.count) changed and \(changes.deletions.count) deleted records")
        for modification in changes.modifications {
            let record: CKRecord = modification.record
            file.systemFields[record.recordID.recordName] = encodedSystemFields(record)
            if record.recordType == CloudKeys.feedType { receivedFeeds += 1 }
            if record.recordType == CloudKeys.readType { receivedReads += 1 }

            switch record.recordType {
                case CloudKeys.feedType:
                    if applyRemoteFeed(record, feeds: &feeds, context: modelContext) { feedsChanged = true }
                case CloudKeys.readType:
                    if applyRemoteRead(record, feeds: feeds) { readChanged = true }
                case CloudKeys.favType:
                    receivedFavorites += 1
                    favoriteRecords.append(record)
                default:
                    break
            }
        }

        // Favorites come last, so the feeds they belong to are there. Those whose feed is missing wait for the next batch.
        var waiting: [CKRecord] = Array(deferredFavorites.values)
        waiting.append(contentsOf: favoriteRecords)
        deferredFavorites = [:]
        for record in waiting {
            let handled: Bool = applyRemoteFavorite(record, feeds: feeds, context: modelContext, changed: &favChanged)
            if !handled { deferredFavorites[record.recordID.recordName] = record }
        }

        for deletion in changes.deletions {
            let name: String = deletion.recordID.recordName
            file.systemFields[name] = nil

            if name.hasPrefix(CloudKeys.favPrefix) {
                pushedFavorites.remove(name)
                favoriteSnapshots[name] = nil
                deferredFavorites[name] = nil
                if let parsed = CloudKeys.parseFavorite(name), let feed = feeds[parsed.feedKey] {
                    for article in feed.articles where article.isFavorite && CloudKeys.articleHash(article.guid) == parsed.hash {
                        article.isFavorite = false
                        favChanged = true
                    }
                }
                continue
            }
            guard name.hasPrefix(CloudKeys.feedPrefix) else { continue }
            let key: String = String(name.dropFirst(CloudKeys.feedPrefix.count))
            if let feed = feeds[key] {
                removeLocal(feed, context: modelContext)
                feeds[key] = nil
                feedsChanged = true
            }
            file.pushedFeeds[key] = nil
            file.read[key]        = nil
            readSets[key]         = nil
        }

        if feedsChanged || readChanged || favChanged {
            try? modelContext.save()
            if feedsChanged {
                let all: [Feed] = (try? modelContext.fetch(FetchDescriptor<Feed>())) ?? []
                SyncManager.shared.reconcile(feeds: all, context: modelContext)   // start the updates of new feeds
            }
            SyncManager.shared.publishSnapshot(context: modelContext)
        }
        scheduleFileSave()
    }

    private func handleSent(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) {
        log.info("Sent \(sent.savedRecords.count) records, \(sent.failedRecordSaves.count) failed")
        sentCount += sent.savedRecords.count
        if sent.failedRecordSaves.isEmpty { lastError = nil }
        for saved in sent.savedRecords {
            file.systemFields[saved.recordID.recordName] = encodedSystemFields(saved)
        }
        for id in sent.deletedRecordIDs {
            file.systemFields[id.recordName] = nil
        }

        var readChanged: Bool = false
        for failure in sent.failedRecordSaves {
            let id: CKRecord.ID = failure.record.recordID
            let name: String = id.recordName

            switch failure.error.code {
                case .serverRecordChanged:
                    guard let server = failure.error.serverRecord, let modelContext else { break }
                    file.systemFields[name] = encodedSystemFields(server)
                    var feeds: [String: Feed] = feedsByKey()
                    if name.hasPrefix(CloudKeys.readPrefix) {
                        // Read state is merged, then sent again with the articles of both Macs.
                        if applyRemoteRead(server, feeds: feeds) { readChanged = true }
                        engine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
                    } else if name.hasPrefix(CloudKeys.favPrefix) {
                        // The same favorite was sent from two Macs: send it again with the new change tag.
                        engine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])
                    } else if server.recordType == CloudKeys.feedType {
                        // Same feed on two Macs: what is in iCloud counts.
                        _ = applyRemoteFeed(server, feeds: &feeds, context: modelContext)
                        try? modelContext.save()
                    }

                case .zoneNotFound:
                    engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zoneID))])
                    engine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])

                case .unknownItem:
                    file.systemFields[name] = nil
                    engine.state.add(pendingRecordZoneChanges: [.saveRecord(id)])

                default:
                    // The engine drops a record that failed; try it again in two minutes (for example after
                    // the CloudKit schema has been deployed), instead of treating it as uploaded.
                    report("\(failure.error.code.rawValue) \(failure.error.localizedDescription)")
                    scheduleRetry(of: id)
            }
        }

        if readChanged, let modelContext {
            try? modelContext.save()
            SyncManager.shared.publishSnapshot(context: modelContext)
        }
        scheduleFileSave()
    }

    // MARK: Cloud -> local

    private func folderName(of feed: Feed) -> String { feed.folder?.name ?? "" }

    private func setFolder(of feed: Feed, to name: String, context: ModelContext) {
        if name.isEmpty {
            feed.folder = nil
            return
        }
        let folders: [Folder] = (try? context.fetch(FetchDescriptor<Folder>())) ?? []
        for folder in folders where folder.name == name {
            feed.folder = folder
            return
        }
        let created: Folder = Folder(name: name)
        context.insert(created)
        feed.folder = created
    }

    /// Returns true if a feed was added or moved.
    private func applyRemoteFeed(_ record: CKRecord, feeds: inout [String: Feed], context: ModelContext) -> Bool {
        let name: String = record.recordID.recordName
        guard name.hasPrefix(CloudKeys.feedPrefix),
              let urlText = record["url"] as? String,
              let url = URL(string: urlText) else { return false }

        let key: String = String(name.dropFirst(CloudKeys.feedPrefix.count))
        let remoteFolder: String = record["folder"] as? String ?? ""
        var changed: Bool = false

        if let feed = feeds[key] {
            // A feed that exists here keeps its name; only the group follows.
            if folderName(of: feed) != remoteFolder {
                setFolder(of: feed, to: remoteFolder, context: context)
                changed = true
            }
            file.pushedFeeds[key] = signature(of: feed)
        } else {
            let remoteTitle: String = record["title"] as? String ?? ""
            let title: String = remoteTitle.isEmpty ? (url.host ?? urlText) : remoteTitle
            var siteURL: URL? = nil
            if let siteText = record["siteURL"] as? String, !siteText.isEmpty { siteURL = URL(string: siteText) }

            let feed: Feed = Feed(title: title, feedURL: url, siteURL: siteURL)
            context.insert(feed)
            setFolder(of: feed, to: remoteFolder, context: context)
            feeds[key] = feed
            file.pushedFeeds[key] = signature(of: feed)
            changed = true
        }
        return changed
    }

    /// Takes over the read articles of another Mac. Returns true if an article was marked as read here.
    private func applyRemoteRead(_ record: CKRecord, feeds: [String: Feed]) -> Bool {
        let name: String = record.recordID.recordName
        guard name.hasPrefix(CloudKeys.readPrefix), let data = record["read"] as? Data else { return false }

        let key: String = String(name.dropFirst(CloudKeys.readPrefix.count))
        var known: Set<Int64> = readSets[key] ?? Set<Int64>()
        var list: [Int64] = file.read[key] ?? []
        var fresh: Set<Int64> = Set<Int64>()

        for hash in CloudKeys.decode(data) where known.insert(hash).inserted {
            fresh.insert(hash)
            list.append(hash)
        }
        if list.count > CloudKeys.maxHashes { list.removeFirst(list.count - CloudKeys.maxHashes) }
        file.read[key] = list
        readSets[key]  = known

        // Only what is new is applied, so an article that was marked as unread here stays unread.
        guard !fresh.isEmpty, let feed = feeds[key] else { return false }
        var marked: Bool = false
        for article in feed.articles where !article.isRead {
            if fresh.contains(CloudKeys.articleHash(article.guid)) {
                article.isRead = true
                marked = true
            }
        }
        return marked
    }

    /// Marks the article as a favorite, or creates it from what is in the cloud. Returns false when the feed is not
    /// here (yet); `changed` is set when something in the database changed.
    private func applyRemoteFavorite(_ record: CKRecord, feeds: [String: Feed], context: ModelContext, changed: inout Bool) -> Bool {
        let name: String = record.recordID.recordName
        guard let feedKey = record["feed"] as? String,
              let guid = record["guid"] as? String, !guid.isEmpty else { return true }     // nothing usable: drop it
        guard let feed = feeds[feedKey] else { return false }

        pushedFavorites.insert(name)      // it is in the cloud already, so it is not sent back
        scheduleFileSave()

        let wanted: String = guid
        let descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(predicate: #Predicate<Article> { $0.guid == wanted })
        let matches: [Article] = (try? context.fetch(descriptor)) ?? []
        for article in matches where article.feed?.id == feed.id {
            if !article.isFavorite {
                article.isFavorite = true
                changed = true
            }
            return true
        }

        let linkText: String  = record["link"] as? String ?? ""
        let imageText: String = record["imageURL"] as? String ?? ""
        let summary: String   = record["summary"] as? String ?? ""
        let author: String    = record["author"] as? String ?? ""
        let article: Article  = Article(guid        : guid,
                                        title       : record["title"] as? String ?? guid,
                                        link        : linkText.isEmpty ? nil : URL(string: linkText),
                                        published   : record["published"] as? Date,
                                        summary     : summary.isEmpty ? nil : summary,
                                        contentHTML : nil,
                                        author      : author.isEmpty ? nil : author,
                                        imageURL    : imageText.isEmpty ? nil : URL(string: imageText))
        article.feed       = feed
        article.isFavorite = true
        article.isRead     = readSets[feedKey]?.contains(CloudKeys.articleHash(guid)) ?? false
        context.insert(article)
        changed = true
        return true
    }

    private func removeLocal(_ feed: Feed, context: ModelContext) {
        SyncManager.shared.stopMonitoring(feedID: feed.id)
        for article in feed.articles {
            ReaderStore.remove(article.id)
            context.delete(article)
        }
        OfflineFeeds.set(false, for: feed.id)
        context.delete(feed)
    }

    // MARK: Saved state

    private func decodeState(_ data: Data?) -> CKSyncEngine.State.Serialization? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
    }

    private func loadFile() {
        if let data = try? Data(contentsOf: CloudSyncFile.fileURL),
           let loaded = try? JSONDecoder().decode(CloudSyncFile.self, from: data) {
            file = loaded
        } else {
            file = CloudSyncFile()
        }
        readSets = [:]
        for (key, list) in file.read { readSets[key] = Set<Int64>(list) }
        pushedFavorites = Set<String>(file.favorites ?? [])
    }

    private func scheduleFileSave() {
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self else { return }
            self.file.favorites = Array(self.pushedFavorites)
            if let data = try? JSONEncoder().encode(self.file) {
                try? data.write(to: CloudSyncFile.fileURL, options: .atomic)
            }
        }
    }
}
