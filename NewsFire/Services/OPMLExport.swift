//
//  OPMLExport.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import AppKit
import Foundation

// MARK: - OPML generation

struct OPMLExport {

    /// Builds OPML 2.0 text from folders and feeds.
    /// Nested folders are flattened (the app's schema doesn't nest).
    static func opmlText(folders: [Folder], feeds: [Feed]) -> String {
        func escape(_ string: String) -> String {
            string
                .replacingOccurrences(of: "&", with: "&amp;")
                .replacingOccurrences(of: "<", with: "&lt;")
                .replacingOccurrences(of: ">", with: "&gt;")
                .replacingOccurrences(of: "\"", with: "&quot;")
        }

        func outline(for feed: Feed, indent: String) -> String {
            """
            \(indent)<outline text="\(escape(feed.title))" \
            title="\(escape(feed.title))" \
            type="rss" \
            xmlUrl="\(escape(feed.feedURL.absoluteString))"\(feed.siteURL.map { " htmlUrl=\"\(escape($0.absoluteString))\"" } ?? "") />

            """
        }

        var lines: [String] = [
            """
            <?xml version="1.0" encoding="UTF-8"?>
            <opml version="2.0">
              <head>
                <title>NewsFire Subscriptions</title>
                <dateCreated>\(ISO8601DateFormatter().string(from: .now))</dateCreated>
              </head>
              <body>
            """
        ]

        // Filed feeds: one category outline per group, feeds nested inside.
        // (OPML 2.0 allows only <outline> elements in <body>.)
        let filed: [Feed] = feeds.filter { $0.folder != nil }
        for folder in folders {
            lines.append("    <outline text=\"\(escape(folder.name))\" title=\"\(escape(folder.name))\">")
            for feed in filed where feed.folder?.id == folder.id {
                lines.append(outline(for: feed, indent: "      "))
            }
            lines.append("    </outline>")
        }

        // Unfiled feeds
        for feed in feeds where feed.folder == nil {
            lines.append(outline(for: feed, indent: "    "))
        }

        lines.append("  </body>")
        lines.append("</opml>")
        return lines.joined(separator: "\n")
    }

    // MARK: Save panel

    /// Shows a save panel and writes the OPML. Returns true on success.
    @MainActor
    static func exportToDisk(folders: [Folder], feeds: [Feed]) -> Bool {
        let panel: NSSavePanel = NSSavePanel()
        panel.nameFieldStringValue = "NewsFire-Subscriptions.opml"
        panel.canCreateDirectories = true

        guard panel.runModal() == .OK, let url = panel.url else {
            return false
        }

        let text: String = opmlText(folders: folders, feeds: feeds)
        do {
            try text.data(using: .utf8)?.write(to: url, options: .atomic)
            return true
        } catch {
            let alert: NSAlert = NSAlert()
            alert.messageText = "Export failed"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            return false
        }
    }
}

