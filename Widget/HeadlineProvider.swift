//
//  HeadlineProvider.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//
//  The data side of the three widgets: what the user can choose in the widget settings, and
//  the providers that turn the snapshot file into widget entries.
//

import Foundation
import WidgetKit
import AppIntents

// MARK: - Reading the snapshot

nonisolated enum WidgetLoader {
    /// The snapshot, or the reason why there is none.
    static func load() -> (snapshot: WidgetSnapshot?, note: String?) {
        switch WidgetSnapshotStore.status {
            case .noContainer:
                return (nil, "The widget can't reach NewsFire's shared storage (App Groups).")
            case .noFile:
                return (nil, "Open NewsFire once to load your headlines.")
            case .ready:
                guard let snapshot = WidgetSnapshotStore.load() else {
                    return (nil, "The widget found NewsFire's data file but couldn't read it.")
                }
                return (snapshot, nil)
        }
    }

    /// The same data as one list, for a file written by an older version that has no lists yet.
    static func allUnread(_ snapshot: WidgetSnapshot) -> WidgetSection {
        WidgetSection(id: "unread", kind: "unread", targetID: nil, name: "All unread",
                      unread: snapshot.totalUnread ?? snapshot.articles.count,
                      articles: Array(snapshot.articles.prefix(8)))
    }
}

// MARK: - What the user can choose

/// One list for the "Unread" widget: all unread articles, a group, a topic or a saved search.
nonisolated struct WidgetSourceEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = TypeDisplayRepresentation(name: "List")
    static let defaultQuery: WidgetSourceQuery = WidgetSourceQuery()

    var id   : String
    var name : String
    var kind : String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(kindLabel)")
    }

    private var kindLabel: String {
        switch kind {
            case "folder" : "Group"
            case "topic"  : "Topic"
            case "search" : "Saved search"
            default       : "Everything"
        }
    }
}

nonisolated struct WidgetSourceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetSourceEntity] {
        var result: [WidgetSourceEntity] = []
        for entity in Self.all() where identifiers.contains(entity.id) { result.append(entity) }
        return result
    }

    func suggestedEntities() async throws -> [WidgetSourceEntity] {
        Self.all()
    }

    func defaultResult() async -> WidgetSourceEntity? {
        Self.all().first
    }

    static func all() -> [WidgetSourceEntity] {
        var result: [WidgetSourceEntity] = []
        let sections: [WidgetSection] = WidgetSnapshotStore.load()?.sections ?? []
        for section in sections {
            result.append(WidgetSourceEntity(id: section.id, name: section.name, kind: section.kind))
        }
        if result.isEmpty {
            result.append(WidgetSourceEntity(id: "unread", name: "All unread", kind: "unread"))
        }
        return result
    }
}

struct SourceWidgetIntent: WidgetConfigurationIntent {
    static let title       : LocalizedStringResource = "Unread"
    static let description : IntentDescription       = IntentDescription("Choose which unread articles the widget shows.")

    @Parameter(title: "List")
    var source: WidgetSourceEntity?

    init() {}
}

nonisolated enum CountKindOption: String, AppEnum {
    case groups
    case topics
    case searches
    case feeds

    static let typeDisplayRepresentation: TypeDisplayRepresentation = TypeDisplayRepresentation(name: "Counters")
    static let caseDisplayRepresentations: [CountKindOption: DisplayRepresentation] = [
        .groups   : DisplayRepresentation(title: "Groups"),
        .topics   : DisplayRepresentation(title: "Topics"),
        .searches : DisplayRepresentation(title: "Saved searches"),
        .feeds    : DisplayRepresentation(title: "Feeds")
    ]

    /// The `kind` of the counters in the snapshot.
    var snapshotKind: String {
        switch self {
            case .groups   : "folder"
            case .topics   : "topic"
            case .searches : "search"
            case .feeds    : "feed"
        }
    }

    var title: String {
        switch self {
            case .groups   : "Groups"
            case .topics   : "Topics"
            case .searches : "Searches"
            case .feeds    : "Feeds"
        }
    }
}

struct CountsWidgetIntent: WidgetConfigurationIntent {
    static let title       : LocalizedStringResource = "Counters"
    static let description : IntentDescription       = IntentDescription("Choose what the widget counts.")

    @Parameter(title: "Show", default: .groups)
    var kind: CountKindOption

    init() {}
}

// MARK: - Unread widget

struct SourceProvider: AppIntentTimelineProvider {
    typealias Entry  = SourceEntry
    typealias Intent = SourceWidgetIntent

    func placeholder(in context: Context) -> SourceEntry {
        SourceEntry(date: .now, section: Self.sample)
    }

    func snapshot(for configuration: SourceWidgetIntent, in context: Context) async -> SourceEntry {
        if context.isPreview { return SourceEntry(date: .now, section: Self.sample) }
        return Self.makeEntry(for: configuration)
    }

    func timeline(for configuration: SourceWidgetIntent, in context: Context) async -> Timeline<SourceEntry> {
        let entry: SourceEntry = Self.makeEntry(for: configuration)
        return Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60)))
    }

    private static let sample: WidgetSection = WidgetSection(
        id: "unread", kind: "unread", targetID: nil, name: "All unread", unread: 42,
        articles: [
            WidgetArticle(id: "a", title: "Your newest unread headline appears here", feedTitle: "Example Feed", linkString: nil),
            WidgetArticle(id: "b", title: "Pick a group, topic or saved search", feedTitle: "NewsFire", linkString: nil),
            WidgetArticle(id: "c", title: "Each headline opens the article", feedTitle: "Another Feed", linkString: nil)
        ])

    private static func makeEntry(for configuration: SourceWidgetIntent) -> SourceEntry {
        let loaded: (snapshot: WidgetSnapshot?, note: String?) = WidgetLoader.load()
        guard let snapshot = loaded.snapshot else {
            return SourceEntry(date: .now, section: nil, note: loaded.note)
        }

        let wanted   : String          = configuration.source?.id ?? "unread"
        var sections : [WidgetSection] = snapshot.sections ?? []
        if sections.isEmpty { sections = [WidgetLoader.allUnread(snapshot)] }

        for section in sections where section.id == wanted {
            return SourceEntry(date: .now, section: section)
        }
        return SourceEntry(date: .now, section: nil, note: "This list no longer exists. Edit the widget to choose another.")
    }
}

// MARK: - Counters widget

struct CountsProvider: AppIntentTimelineProvider {
    typealias Entry  = CountsEntry
    typealias Intent = CountsWidgetIntent

    func placeholder(in context: Context) -> CountsEntry {
        Self.sampleEntry
    }

    func snapshot(for configuration: CountsWidgetIntent, in context: Context) async -> CountsEntry {
        if context.isPreview { return Self.sampleEntry }
        return Self.makeEntry(for: configuration)
    }

    func timeline(for configuration: CountsWidgetIntent, in context: Context) async -> Timeline<CountsEntry> {
        let entry: CountsEntry = Self.makeEntry(for: configuration)
        return Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60)))
    }

    private static let sampleEntry: CountsEntry = CountsEntry(
        date: .now, title: "Groups",
        rows: [
            WidgetCount(id: "1", kind: "folder", targetID: nil, name: "News", unread: 18),
            WidgetCount(id: "2", kind: "folder", targetID: nil, name: "Tech", unread: 12),
            WidgetCount(id: "3", kind: "folder", targetID: nil, name: "Java", unread: 7),
            WidgetCount(id: "4", kind: "folder", targetID: nil, name: "Apple", unread: 5)
        ],
        total: 42)

    private static func makeEntry(for configuration: CountsWidgetIntent) -> CountsEntry {
        let option: CountKindOption = configuration.kind
        let loaded: (snapshot: WidgetSnapshot?, note: String?) = WidgetLoader.load()
        guard let snapshot = loaded.snapshot else {
            return CountsEntry(date: .now, title: option.title, rows: [], total: 0, note: loaded.note)
        }

        let all: [WidgetCount] = snapshot.counts ?? []
        var ofKind: [WidgetCount] = []
        for count in all where count.kind == option.snapshotKind { ofKind.append(count) }

        var rows: [WidgetCount] = []
        for count in ofKind where count.unread > 0 { rows.append(count) }
        rows.sort { (lhs: WidgetCount, rhs: WidgetCount) -> Bool in
            if lhs.unread != rhs.unread { return lhs.unread > rhs.unread }
            return lhs.name < rhs.name
        }

        var note: String? = nil
        if ofKind.isEmpty {
            switch option {
                case .groups   : note = "No groups yet. Create groups in NewsFire, or show feeds."
                case .topics   : note = "No followed topics yet."
                case .searches : note = "No saved searches yet."
                case .feeds    : note = nil
            }
        }

        let total: Int = snapshot.totalUnread ?? snapshot.articles.count
        return CountsEntry(date: .now, title: option.title, rows: rows, total: total, note: note)
    }
}

// MARK: - Top Stories widget

struct StoriesProvider: TimelineProvider {
    typealias Entry = StoriesEntry

    func placeholder(in context: Context) -> StoriesEntry {
        Self.sampleEntry
    }

    func getSnapshot(in context: Context, completion: @escaping (StoriesEntry) -> Void) {
        completion(context.isPreview ? Self.sampleEntry : Self.makeEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<StoriesEntry>) -> Void) {
        let entry: StoriesEntry = Self.makeEntry()
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(15 * 60))))
    }

    private static let sampleEntry: StoriesEntry = StoriesEntry(date: .now, stories: [
        WidgetStory(id: "a", title: "The story most sources report on", feedTitle: "Example Feed", articleCount: 9, sourceCount: 7),
        WidgetStory(id: "b", title: "Similar articles are grouped into one story", feedTitle: "NewsFire", articleCount: 5, sourceCount: 4),
        WidgetStory(id: "c", title: "A tap opens the lead article", feedTitle: "Another Feed", articleCount: 3, sourceCount: 3)
    ])

    private static func makeEntry() -> StoriesEntry {
        let loaded: (snapshot: WidgetSnapshot?, note: String?) = WidgetLoader.load()
        guard let snapshot = loaded.snapshot else {
            return StoriesEntry(date: .now, stories: [], note: loaded.note)
        }
        guard let stories = snapshot.stories else {
            return StoriesEntry(date: .now, stories: [], note: "Open NewsFire to find the top stories.")
        }
        return StoriesEntry(date: .now, stories: stories, note: nil)
    }
}
