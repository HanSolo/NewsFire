//
//  Folder.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftData

@Model
final class Folder {
    @Attribute(.unique) var id: UUID
    var name: String

    /// .nullify — deleting a folder leaves its feeds intact, just unfiled.
    @Relationship(deleteRule: .nullify, inverse: \Feed.folder)
    var feeds: [Feed] = []

    init(name: String) {
        self.id   = UUID()
        self.name = name
    }

    var unreadCount: Int {
        feeds.reduce(0) { $0 + $1.unreadCount }
    }
}

extension Folder: Identifiable {}

