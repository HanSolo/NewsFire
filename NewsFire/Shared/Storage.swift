//
//  Storage.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftData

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

    /// Falls back to an in-memory store rather than crashing if the
    /// on-disk store cannot be created (corrupt file, permissions, etc.).
    static func makeContainer() throws -> ModelContainer {
        let config = ModelConfiguration(url: storeURL)
        return try ModelContainer(for: Feed.self, Article.self, Folder.self, configurations: config)
    }

    static func makeFallbackContainer() -> ModelContainer {
            let docs   = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            let url    = docs.appendingPathComponent("NewsFire-fallback.store")
            let config = ModelConfiguration(url: url)
            // swiftlint:disable:next force_try
        return try! ModelContainer(for: Feed.self, Article.self, Folder.self, configurations: config)
        }
}

