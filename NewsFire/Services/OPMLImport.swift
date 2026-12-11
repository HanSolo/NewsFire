//
//  OPMLImport.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation

// MARK: - Parsed result types

struct OPMLFeed {
    let title   : String
    let feedURL : URL
    let siteURL : URL?
}

final class OPMLGroupNode {
    var name      : String?
    var feeds     : [OPMLFeed]      = []
    var subgroups : [OPMLGroupNode] = []
}

// MARK: - Parser

final class OPMLParser: NSObject, XMLParserDelegate {
    private(set) var root       : OPMLGroupNode = OPMLGroupNode()
    private(set) var parseError : (any Error)?

    private var stack : [StackEntry] = []

    private enum StackEntry {
        case group(OPMLGroupNode)
        case feed
    }

    /// The innermost open group, or the root.
    private var currentGroup: OPMLGroupNode {
        for case .group(let node) in stack.reversed() {
            return node
        }
        return root
    }

    func parse(data: Data) -> Bool {
        let parser: XMLParser = XMLParser(data: data)
        parser.delegate                      = self
        parser.shouldProcessNamespaces       = false
        parser.shouldResolveExternalEntities = false

        let success: Bool = parser.parse()
        if !success && parseError == nil {
            parseError = parser.parserError
        }
        return success
    }

    private func localName(_ element: String) -> String {
        if let colon = element.firstIndex(of: ":") {
            return String(element[element.index(after: colon)...])
        }
        return element
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName qName: String?, attributes: [String: String] = [:]) {

        guard localName(element) == "outline" else { return }

        // Prefer `title`, fall back to `text` (older OPML exports).
        let title: String? = (attributes["title"] ?? attributes["text"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let urlString = attributes["xmlUrl"], !urlString.isEmpty,
           let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
           url.scheme == "http" || url.scheme == "https" {

            let siteURL: URL? = attributes["htmlUrl"]
                            .flatMap { URL(string: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }

            currentGroup.feeds.append(OPMLFeed(title: title ?? url.host ?? urlString, feedURL: url, siteURL: siteURL))
            stack.append(.feed)
        } else {
            // An outline with no xmlUrl is a group/folder.
            let group: OPMLGroupNode = OPMLGroupNode()
            group.name = title ?? "Group"
            currentGroup.subgroups.append(group)
            stack.append(.group(group))
        }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName qName: String?) {
        guard localName(element) == "outline" else { return }
        if !stack.isEmpty {
            stack.removeLast()
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: any Error) {
        if self.parseError == nil {
            self.parseError = parseError
        }
    }
}

