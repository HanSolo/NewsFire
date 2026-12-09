//
//  Article.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftData

@Model
final class Article {
    @Attribute(.unique) var id: UUID

    /// Feed-supplied identifier, used to deduplicate across syncs.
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

    
    init(guid: String, title: String, link: URL?, published: Date?, summary: String?, contentHTML: String?, author: String?) {
        self.id          = UUID()
        self.guid        = guid
        self.title       = title
        self.link        = link
        self.published   = published
        self.summary     = summary
        self.contentHTML = contentHTML
        self.author      = author
        self.isRead      = false
        self.isFavorite  = false
    }
}

extension Article: Identifiable {}

