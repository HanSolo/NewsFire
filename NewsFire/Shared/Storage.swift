//
//  Storage.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftData

// MARK: - Versioned schema
//
// V1 is a frozen copy of the models as they were in the first builds. V2 uses the live
// models (Feed, Article, Folder) and adds Article.imageURL, which is a lightweight migration.
//
// The next time a model changes: copy the CURRENT live models into NewsFireSchemaV2 as
// nested classes (as V1 does below), change the live ones, add NewsFireSchemaV3 and a stage.
// Never edit a frozen copy.

enum NewsFireSchemaV1: VersionedSchema {
    nonisolated static let versionIdentifier: Schema.Version = Schema.Version(1, 0, 0)

    nonisolated static var models: [any PersistentModel.Type] {
        [Feed.self, Article.self, Folder.self]
    }

    @Model
    final class Feed {
        @Attribute(.unique) var id: UUID
        var title                : String
        var feedURL              : URL
        var siteURL              : URL?
        var lastSync             : Date?
        var notificationsEnabled : Bool
        var notificationSound    : String?
        var refreshInterval      : TimeInterval
        var folder               : Folder?

        @Relationship(deleteRule : .cascade, inverse: \Article.feed)
        var articles: [Article] = []

        init() {
            id                   = UUID()
            title                = ""
            feedURL              = URL(string: "about:blank")!
            notificationsEnabled = false
            refreshInterval      = 900
        }
    }

    @Model
    final class Article {
        @Attribute(.unique) var id: UUID
        var guid        : String
        var title       : String
        var summary     : String?
        var contentHTML : String?
        var author      : String?
        var published   : Date?
        var link        : URL?
        var isRead      : Bool
        var isFavorite  : Bool
        var feed        : Feed?

        init() {
            id         = UUID()
            guid       = ""
            title      = ""
            isRead     = false
            isFavorite = false
        }
    }

    @Model
    final class Folder {
        @Attribute(.unique) var id: UUID
        var name: String

        @Relationship(deleteRule: .nullify, inverse: \Feed.folder)
        var feeds: [Feed] = []

        init() {
            id   = UUID()
            name = ""
        }
    }
}

enum NewsFireSchemaV2: VersionedSchema {
    nonisolated static let versionIdentifier: Schema.Version = Schema.Version(2, 0, 0)

    nonisolated static var models: [any PersistentModel.Type] {
        [Feed.self, Article.self, Folder.self]
    }
}

enum NewsFireMigrationPlan: SchemaMigrationPlan {
    nonisolated static var schemas: [any VersionedSchema.Type] {
        [NewsFireSchemaV1.self, NewsFireSchemaV2.self]
    }

    nonisolated static var stages: [MigrationStage] {
        [.lightweight(fromVersion: NewsFireSchemaV1.self, toVersion: NewsFireSchemaV2.self)]
    }
}

// MARK: - Storage

enum Storage {
    /// Must match the App Group configured in BOTH targets'
    /// Signing & Capabilities exactly.
    nonisolated static let appGroupID: String = "group.eu.hansolo.NewsFire"

    /// `nonisolated`: the widget's configuration queries read the snapshot file off the main actor.
    nonisolated static var appGroupContainer: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID)
    }

    /// Always returns a usable URL, creating the parent directory if needed.
    static var storeURL: URL {
        let url: URL
        if let container = appGroupContainer {
            url = container.appendingPathComponent("NewsFire.store")
        } else {
            let base: URL = FileManager.default
                .urls(for: .applicationSupportDirectory,
                      in: .userDomainMask)[0]
            url = base.appendingPathComponent("NewsFire", isDirectory: true)
                .appendingPathComponent("NewsFire.store")
        }
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true)
        return url
    }

    static func makeContainer() throws -> ModelContainer {
        // With the iCloud capability SwiftData would otherwise try to mirror the whole database into CloudKit
        // (`.automatic`), which the model cannot do (unique attributes). The sync is done by CloudSync instead.
        let config: ModelConfiguration = ModelConfiguration(url: storeURL, cloudKitDatabase: .none)
        return try ModelContainer(for: Schema(versionedSchema: NewsFireSchemaV2.self),
                                  migrationPlan: NewsFireMigrationPlan.self,
                                  configurations: config)
    }

    /// Used when the on-disk store cannot be opened (corrupt file, failed migration).
    ///
    /// The unreadable store is *moved aside* (never deleted) as
    /// `NewsFire.store.broken-<timestamp>`, so it can be recovered by hand, and a
    /// fresh store is created at the normal location. If even that fails, the app
    /// runs from an in-memory store instead of crashing.
    static func makeFallbackContainer() -> ModelContainer {
        let fm: FileManager = FileManager.default
        let url: URL = storeURL
        let stamp: String = ISO8601DateFormatter().string(from: .now)
            .replacingOccurrences(of: ":", with: "-")

        for suffix in ["", "-wal", "-shm"] {
            let source: URL = URL(fileURLWithPath: url.path + suffix)
            guard fm.fileExists(atPath: source.path) else { continue }
            let target: URL = URL(fileURLWithPath: url.path + ".broken-\(stamp)" + suffix)
            try? fm.moveItem(at: source, to: target)
        }

        if let fresh = try? makeContainer() {
            return fresh
        }

        do {
            let memory: ModelConfiguration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
            return try ModelContainer(for: Schema(versionedSchema: NewsFireSchemaV2.self),
                                      configurations: memory)
        } catch {
            fatalError("Could not create any model container: \(error)")
        }
    }
}
