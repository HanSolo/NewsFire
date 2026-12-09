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
// Every future change to Feed / Article / Folder must be expressed as a new
// VersionedSchema (V2, V3 …) plus a stage in NewsFireMigrationPlan.
// Never edit V1 after the first App Store release.

enum NewsFireSchemaV1: VersionedSchema {
    nonisolated static let versionIdentifier = Schema.Version(1, 0, 0)

    nonisolated static var models: [any PersistentModel.Type] {
        [Feed.self, Article.self, Folder.self]
    }
}

enum NewsFireMigrationPlan: SchemaMigrationPlan {
    nonisolated static var schemas: [any VersionedSchema.Type] {
        [NewsFireSchemaV1.self]
    }

    nonisolated static var stages: [MigrationStage] { [] }
}

// MARK: - Storage

enum Storage {
    /// Must match the App Group configured in BOTH targets'
    /// Signing & Capabilities exactly.
    static let appGroupID = "group.eu.hansolo.NewsFire"

    static var appGroupContainer: URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroupID)
    }

    /// Always returns a usable URL, creating the parent directory if needed.
    static var storeURL: URL {
        let url: URL
        if let container = appGroupContainer {
            url = container.appendingPathComponent("NewsFire.store")
        } else {
            let base = FileManager.default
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
        let config = ModelConfiguration(url: storeURL)
        return try ModelContainer(for: Schema(versionedSchema: NewsFireSchemaV1.self),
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
        let fm    = FileManager.default
        let url   = storeURL
        let stamp = ISO8601DateFormatter().string(from: .now)
            .replacingOccurrences(of: ":", with: "-")

        for suffix in ["", "-wal", "-shm"] {
            let source = URL(fileURLWithPath: url.path + suffix)
            guard fm.fileExists(atPath: source.path) else { continue }
            let target = URL(fileURLWithPath: url.path + ".broken-\(stamp)" + suffix)
            try? fm.moveItem(at: source, to: target)
        }

        if let fresh = try? makeContainer() {
            return fresh
        }

        do {
            let memory = ModelConfiguration(isStoredInMemoryOnly: true)
            return try ModelContainer(for: Schema(versionedSchema: NewsFireSchemaV1.self),
                                      configurations: memory)
        } catch {
            fatalError("Could not create any model container: \(error)")
        }
    }
}
