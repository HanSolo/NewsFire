//
//  ContentView.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftUI
import SwiftData
import UniformTypeIdentifiers


enum SidebarSelection: Hashable {
    case all
    case unread
    case favorites
    case feed(UUID)
    case folder(UUID)
    case topic(UUID)
    case search(UUID)
}

struct ContentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow)   private var openWindow
    @Query(sort: \Feed.title)    private var feeds   : [Feed]
    @Query(sort: \Folder.name)   private var folders : [Folder]

    @State private var selection           : SidebarSelection? = .unread
    @State private var selectedArticle     : Article?
    @State private var settingsFeed        : Feed?
    @State private var showingNewFolder    : Bool              = false
    @State private var renamingFolder      : Folder?
    @State private var folderNameDraft     : String            = ""
    @State private var showingOPMLImporter : Bool              = false
    @State private var importMessage       : String?
    /// Groups are closed at every start; only the ones opened in this session are listed here.
    @State private var expandedFolderIDs   : Set<UUID>         = []
    @State private var searchText          : String            = ""
    @FocusState private var searchFocused  : Bool
    @State private var showingSyncProblems : Bool              = false
    @State private var showingStaleFeeds   : Bool              = false

    /// Followed topics, their editor and how many unread articles each has.
    @State private var topics              : [FollowedTopic]   = TopicStore.load()
    @State private var editingTopic        : FollowedTopic?
    @State private var editingTopicIsNew   : Bool              = false
    @State private var topicUnread         : [UUID: Int]       = [:]
    /// Saved searches, their editor and how many unread articles each has.
    @State private var searches            : [SavedSearch]     = SavedSearchStore.load()
    @State private var editingSearch       : SavedSearch?
    @State private var editingSearchIsNew  : Bool              = false
    @State private var searchUnread        : [UUID: Int]       = [:]
    @State private var showingSavePage     : Bool              = false
    @Query(filter: #Predicate<Article> { $0.isRead == false })
    private var unreadArticles: [Article]

    private static let allowedImportTypes  : [UTType]          = {
        var types: [UTType] = [.xml, .text]
        if let opml = UTType(filenameExtension: "opml") {
            types.append(opml)
        }
        return types
    }()
    
    private var allFeedIDs: [UUID] {
        feeds.map { (feed: Feed) -> UUID in feed.id }
    }

    private var unfiledFeeds: [Feed] {
        feeds.filter { $0.folder == nil }
    }

    
    /// The three columns and the sheets. `body` is split into four parts, because one long chain of
    /// modifiers is too much for the type checker.
    private var layout: some View {
        NavigationSplitView {
            sidebar
        } content: {
            ArticleListView(selectedArticle: $selectedArticle, selection: selection, feedIDs: visibleFeedIDs, searchText: searchText,
                                        onNewFolder: {
                                            folderNameDraft = ""
                                            showingNewFolder = true
                                        },
                                        onImportOPML: {
                                            showingOPMLImporter = true
                                        },
                                        onExportOPML: {
                                            exportOPML()
                                        },
                                        onFollow: { article in
                                            followStory(of: article)
                                        },
                                        onSaveSearch: { (text: String) in
                                            saveCurrentSearch(text)
                                        })
            .navigationTitle(listTitle)
            .navigationSplitViewColumnWidth(min: 340, ideal: 420, max: 560)
        } detail: {
            detailPane
        }
        .sheet(item: $settingsFeed) { feed in
            FeedSettingsView(feed: feed)
        }
        .sheet(isPresented: $showingStaleFeeds) {
            StaleFeedsView(feeds: staleFeeds) { (removed: [Feed]) in
                for feed in removed { unsubscribe(feed) }
            }
        }
        .sheet(item: $editingTopic) { topic in
            TopicEditorView(topic: topic, feeds: feeds, isNew: editingTopicIsNew) { saved in
                saveTopic(saved)
            }
        }
        .sheet(item: $editingSearch) { search in
            SavedSearchEditorView(search: search, feeds: feeds, isNew: editingSearchIsNew) { saved in
                saveSearch(saved)
            }
        }
        .sheet(isPresented: $showingSavePage) {
            SavePageView { (article: Article) in
                if let feed = article.feed { selection = .feed(feed.id) }
                selectedArticle = article
            }
        }
    }

    /// Alerts, the file importer and the counters.
    private var dialogs: some View {
        layout
        .onReceive(NotificationCenter.default.publisher(for: .savePageRequested)) { (_: Notification) in
            showingSavePage = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .showSelectionRequested)) { (note: Notification) in
            showSelection(from: note)
        }
        // The sidebar numbers wait until the clicks stop; a new change cancels the waiting task.
        .task(id: TopicCountKey(unread: unreadArticles.count, topics: topics)) {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            refreshTopicCounts()
        }
        .task(id: SearchCountKey(unread: unreadArticles.count, searches: searches)) {
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            refreshSearchCounts()
        }
        .alert("New Group", isPresented: $showingNewFolder) {
            TextField("Group name", text: $folderNameDraft)
            Button("Create") { createFolder() }
            Button("Cancel", role: .cancel) { }
        } message: {
            Text("Feeds can be dragged onto a group, or moved via the context menu.")
        }
        .alert("Rename Group", isPresented: Binding(
            get: { renamingFolder != nil },
            set: { if !$0 { renamingFolder = nil } }
        )) {
            TextField("Group name", text: $folderNameDraft)
            Button("Rename") { renameFolder() }
            Button("Cancel", role: .cancel) { }
        }
        .fileImporter(isPresented: $showingOPMLImporter, allowedContentTypes: Self.allowedImportTypes, allowsMultipleSelection: false) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    importOPML(from: url)
                }
            case .failure(let error):
                importMessage = "Import failed: \(error.localizedDescription)"
            }
        }
        .alert("OPML Import", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(importMessage ?? "")
        }
    }

    /// Search field, keyboard targets and the status bar at the bottom.
    private var searchArea: some View {
        dialogs
        .searchable(text: $searchText, prompt: "Search articles")
        .searchFocused($searchFocused)
        .onReceive(NotificationCenter.default.publisher(for: .focusSearchRequested)) { (_: Notification) in
            searchFocused = true
        }
        .onReceive(NotificationCenter.default.publisher(for: .goToRequested)) { (note: Notification) in
            switch note.userInfo?["target"] as? String {
                case "unread"    : selection = .unread
                case "favorites" : selection = .favorites
                case "all"       : selection = .all
                default          : break
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !NetworkMonitor.shared.isOnline {
                Label("Offline — showing saved articles", systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(.bar)
            } else if !failingFeeds.isEmpty || !staleFeeds.isEmpty {
                syncProblemBar
            }
        }
    }

    var body: some View {
        searchArea
        // Catch up as soon as the connection is back.
        .onReceive(NotificationCenter.default.publisher(for: .networkReconnected)) { _ in
            Task { await SyncManager.shared.syncAll(feeds: feeds, context: context) }
        }
        .task { restartMonitoring() }
        .onChange(of: allFeedIDs) { (_: [UUID], _: [UUID]) in
            restartMonitoring()
        }
        // Opening an article marks it as read, whether it was picked with the
        // mouse, the keyboard or from a notification.
        .onChange(of: selectedArticle) { _, article in
            guard let article, !article.isRead else { return }
            article.isRead = true
            try? context.save()
            SyncManager.shared.publishSnapshot(context: context)
        }
        .onReceive(NotificationCenter.default.publisher(for: .openArticleRequested)) { note in
            openArticle(from: note)
        }
    }

    /// Shows the list a widget link points at.
    private func showSelection(from note: Notification) {
        let kind : String = note.userInfo?["kind"] as? String ?? ""
        let id   : UUID?  = UUID(uuidString: note.userInfo?["id"] as? String ?? "")

        switch kind {
            case "unread" : selection = .unread
            case "folder" : if let id { selection = .folder(id) }
            case "topic"  : if let id { selection = .topic(id) }
            case "search" : if let id { selection = .search(id) }
            case "feed"   : if let id { selection = .feed(id) }
            default       : break
        }
    }

    /// Selects the article a clicked notification refers to.
    private func openArticle(from note: Notification) {
        guard let idString = note.userInfo?["articleID"] as? String,
              let id       = UUID(uuidString: idString) else { return }

        var descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1

        guard let article = try? context.fetch(descriptor).first else { return }
        searchText      = ""
        selection       = .all
        selectedArticle = article
    }

    // MARK: Sidebar

    private var totalUnread: Int {
        feeds.reduce(0) { $0 + $1.unreadCount }
    }

    private var sidebar: some View {
        List(selection: $selection) {
            HStack(spacing: 10) {
                AppIconTile(size: 30)
                Text("NewsFire")
                    .font(.title3.weight(.bold))
            }
            .padding(.vertical, 4)
            .selectionDisabled()
            .listRowSeparator(.hidden)

            Section {
                Label {
                    Text("All Articles")
                } icon: {
                    Image(systemName: "tray.full.fill").foregroundStyle(.blue)
                }
                .tag(SidebarSelection.all)

                Label {
                    HStack {
                        Text("Unread")
                        Spacer(minLength: 8)
                        CountBadge(count: totalUnread)
                    }
                } icon: {
                    Image(systemName: "circle.inset.filled").foregroundStyle(.orange)
                }
                .tag(SidebarSelection.unread)

                Label {
                    Text("Favorites")
                } icon: {
                    Image(systemName: "star.fill").foregroundStyle(.yellow)
                }
                .tag(SidebarSelection.favorites)
            }

            Section {
                ForEach(topics) { topic in
                    Label {
                        HStack {
                            Text(topic.name).lineLimit(1)
                            Spacer(minLength: 8)
                            if topic.notify {
                                Image(systemName: "bell.fill")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .accessibilityLabel("Notifications on")
                            }
                            CountBadge(count: topicUnread[topic.id] ?? 0)
                        }
                    } icon: {
                        Image(systemName: "binoculars.fill").foregroundStyle(.purple)
                    }
                    .tag(SidebarSelection.topic(topic.id))
                    .contextMenu {
                        Button("Edit…") {
                            editingTopicIsNew = false
                            editingTopic      = topic
                        }
                        Button("Mark All as Read") { markTopicRead(topic) }
                        Divider()
                        Button("Stop Following", role: .destructive) { deleteTopic(topic) }
                    }
                }
            } header: {
                HStack {
                    Text("Topics")
                    Spacer()
                    Button {
                        editingTopicIsNew = true
                        editingTopic      = FollowedTopic()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.plain)
                    .help("Follow a topic")
                    .accessibilityLabel("Follow a topic")
                }
            }

            Section {
                ForEach(searches) { search in
                    Label {
                        HStack {
                            Text(search.name).lineLimit(1)
                            Spacer(minLength: 8)
                            CountBadge(count: searchUnread[search.id] ?? 0)
                        }
                    } icon: {
                        Image(systemName: "magnifyingglass.circle.fill").foregroundStyle(.teal)
                    }
                    .tag(SidebarSelection.search(search.id))
                    .contextMenu {
                        Button("Edit…") {
                            editingSearchIsNew = false
                            editingSearch      = search
                        }
                        Button("Mark All as Read") { markSearchRead(search) }
                        Divider()
                        Button("Delete Search", role: .destructive) { deleteSearch(search) }
                    }
                }
            } header: {
                HStack {
                    Text("Searches")
                    Spacer()
                    Button {
                        editingSearchIsNew = true
                        editingSearch      = SavedSearch()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.plain)
                    .help("Save a search")
                    .accessibilityLabel("Save a search")
                }
            }

            Section("Groups") {
                ForEach(folders) { folder in
                    folderRow(folder)

                    if expandedFolderIDs.contains(folder.id) {
                        ForEach(folder.feeds) { feed in
                            feedRow(feed)
                                .padding(.leading, 18)   // ← the indent
                        }
                    }
                }
            }

            if !unfiledFeeds.isEmpty {
                Section("Feeds") {
                    ForEach(unfiledFeeds) { feed in
                        feedRow(feed)
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 190, ideal: 240, max: 320)
    }

    private func folderRow(_ folder: Folder) -> some View {
        Label {
            HStack(spacing: 6) {
                Button {
                    toggleFolder(folder)
                } label: {
                    Image(systemName: expandedFolderIDs.contains(folder.id) ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14)   // fixed width keeps text aligned
                }
                .buttonStyle(.plain)
                .accessibilityLabel(expandedFolderIDs.contains(folder.id) ? "Collapse group" : "Expand group")

                Text(folder.name)
                    .lineLimit(1)

                Spacer(minLength: 8)

                CountBadge(count: folder.unreadCount)
            }
        } icon: {
            Image(systemName: expandedFolderIDs.contains(folder.id) ? "folder.fill" : "folder")
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
        }
        .tag(SidebarSelection.folder(folder.id))
        .dropDestination(for: String.self) { droppedStrings, _ in
            let ids: [UUID] = droppedStrings.compactMap { UUID(uuidString: $0) }
            moveFeeds(ids, to: folder)
            return !ids.isEmpty
        }
        .contextMenu {
            Button("Summarize…") {
                openWindow(id: "digest", value: DigestScope.folder(folder.id))
            }
            Divider()
            Button("Rename…") {
                folderNameDraft = folder.name
                renamingFolder  = folder
            }
            Divider()
            Button("Delete Group", role: .destructive) {
                deleteFolder(folder)
            }
        }
    }

    private func toggleFolder(_ folder: Folder) {
        if expandedFolderIDs.contains(folder.id) {
            expandedFolderIDs.remove(folder.id)
        } else {
            expandedFolderIDs.insert(folder.id)
        }
    }

    private func feedRow(_ feed: Feed) -> some View {
        FeedRow(feed: feed)
            .tag(SidebarSelection.feed(feed.id))
            .draggable(feed.id.uuidString)          // ← String, not UUID
            .contextMenu {
                Group {
                    Button("Settings…") { settingsFeed = feed }
                    Button("Sync Now") {
                        Task { await SyncManager.shared.sync(feed: feed, context: context) }
                    }

                    Menu("Move to Group") {
                        Button("Unfiled") { moveFeeds([feed.id], to: nil) }
                        Divider()
                        ForEach(folders) { folder in
                            Button(folder.name) {
                                moveFeeds([feed.id], to: folder)
                            }
                        }
                    }
                }
                Divider()
                Button("Unsubscribe", role: .destructive) {
                    unsubscribe(feed)
                }
            }
    }

    private func unsubscribe(_ feed: Feed) {
        SyncManager.shared.stopMonitoring(feedID: feed.id)

        // Explicitly remove the feed's articles. The .cascade delete
        // rule is unreliable here, so do it manually.
        for article in feed.articles {
            ReaderStore.remove(article.id)
            context.delete(article)
        }
        OfflineFeeds.set(false, for: feed.id)

        context.delete(feed)
        try? context.save()
        // The deleted feed's unread articles are gone: refresh Dock badge, widget and menu bar.
        SyncManager.shared.publishSnapshot(context: context)

        // Reset any UI state that pointed at the deleted feed.
        switch selection {
            case .feed(let id) where id == feed.id                                  : selection = .all
            case .folder(let folderID) where folders.contains { $0.id == folderID } : selection = .all
            default                                                                 : break
        }
        selectedArticle = nil
    }

    // Title for the middle (article list) column's header.
    private var listTitle: String {
        if case .folder(let id) = selection,
           let folder = folders.first(where: { $0.id == id }) {
               return folder.name
           }
        switch selection {
            case .all          : return "Items"
            case .unread       : return "Unread"
            case .favorites    : return "Favorites"
            case .feed(let id) : return feeds.first(where: { $0.id == id })?.title ?? "Feed"
            case .folder       : return "Group"
            case .topic(let id): return topics.first(where: { $0.id == id })?.name ?? "Topic"
            case .search(let id): return searches.first(where: { $0.id == id })?.name ?? "Search"
            case .none         : return "Items"
        }
    }

    // MARK: Feeds that can't be updated

    /// Feeds that failed at least twice in a row; a single failure is often just a hiccup.
    private var failingFeeds: [Feed] {
        feeds.filter { (feed: Feed) -> Bool in
            (SyncIssues.shared.issues[feed.id]?.failures ?? 0) >= 2
        }
    }

    /// Feeds that have not worked for three days or more, offered for removal.
    private var staleFeeds: [Feed] {
        feeds.filter { (feed: Feed) -> Bool in SyncIssues.shared.isStale(feedID: feed.id) }
    }

    private var syncProblemBar: some View {
        let failing: [Feed] = failingFeeds
        let stale  : [Feed] = staleFeeds
        return HStack(spacing: 10) {
            if failing.isEmpty {
                Label(stale.count == 1 ? "1 feed hasn't worked for days" : "\(stale.count) feeds haven't worked for days",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Label(failing.count == 1 ? "1 feed couldn't be updated" : "\(failing.count) feeds couldn't be updated",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if !stale.isEmpty {
                Button("Review…") { showingStaleFeeds = true }
                    .buttonStyle(.link)
                    .font(.caption)
            }

            Button("Details") { showingSyncProblems = true }
                .buttonStyle(.link)
                .font(.caption)
                .popover(isPresented: $showingSyncProblems, arrowEdge: .top) {
                    syncProblemList(failing)
                }

            Button("Try Again") {
                Task {
                    for feed in failing { await SyncManager.shared.sync(feed: feed, context: context) }
                }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(.bar)
    }

    private func syncProblemList(_ failing: [Feed]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(failing) { feed in
                VStack(alignment: .leading, spacing: 2) {
                    Text(feed.title).font(.body.weight(.semibold))
                    Text(SyncIssues.shared.issues[feed.id]?.message ?? "")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let since = SyncIssues.shared.issues[feed.id]?.since {
                        Text("Since \(since.formatted(date: .omitted, time: .shortened))")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            Text("A feed address that no longer works can be changed or removed in its settings (right-click the feed).")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .frame(width: 340, alignment: .leading)
    }

    // MARK: Saved searches

    private struct SearchCountKey: Hashable {
        let unread   : Int
        let searches : [SavedSearch]
    }

    private func refreshSearchCounts() {
        var counts: [UUID: Int] = [:]
        for search in searches {
            let cutoff: Date? = SavedSearchMatcher.cutoff(for: search)
            var count: Int = 0
            for article in unreadArticles where SavedSearchMatcher.matches(search, article: article, cutoff: cutoff) { count += 1 }
            counts[search.id] = count
        }
        searchUnread = counts
    }

    private func saveSearch(_ search: SavedSearch) {
        if let index = searches.firstIndex(where: { $0.id == search.id }) {
            searches[index] = search
        } else {
            searches.append(search)
        }
        SavedSearchStore.save(searches)
        selection = .search(search.id)
    }

    private func deleteSearch(_ search: SavedSearch) {
        searches.removeAll { $0.id == search.id }
        SavedSearchStore.save(searches)
        if selection == .search(search.id) { selection = .unread }
    }

    private func markSearchRead(_ search: SavedSearch) {
        let cutoff: Date? = SavedSearchMatcher.cutoff(for: search)
        for article in unreadArticles where SavedSearchMatcher.matches(search, article: article, cutoff: cutoff) {
            article.isRead = true
        }
        try? context.save()
        SyncManager.shared.publishSnapshot(context: context)
    }

    /// "Save Current Search…": opens the editor with what is typed in the search field.
    private func saveCurrentSearch(_ text: String) {
        var search: SavedSearch = SavedSearch()
        search.query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        search.name  = search.query
        if case .feed(let id) = selection { search.feedID = id }
        editingSearchIsNew = true
        editingSearch      = search
    }

    // MARK: Followed topics

    private struct TopicCountKey: Hashable {
        let unread : Int
        let topics : [FollowedTopic]
    }

    private func refreshTopicCounts() {
        var counts: [UUID: Int] = [:]
        for topic in topics {
            var count: Int = 0
            for article in unreadArticles where TopicHaystacks.matches(topic, article: article) { count += 1 }
            counts[topic.id] = count
        }
        topicUnread = counts
    }

    private func saveTopic(_ topic: FollowedTopic) {
        if let index = topics.firstIndex(where: { $0.id == topic.id }) {
            topics[index] = topic
        } else {
            topics.append(topic)
        }
        TopicStore.save(topics)
        selection = .topic(topic.id)
    }

    private func deleteTopic(_ topic: FollowedTopic) {
        topics.removeAll { $0.id == topic.id }
        TopicStore.save(topics)
        if selection == .topic(topic.id) { selection = .unread }
    }

    private func markTopicRead(_ topic: FollowedTopic) {
        for article in unreadArticles where TopicHaystacks.matches(topic, article: article) {
            article.isRead = true
        }
        try? context.save()
        SyncManager.shared.publishSnapshot(context: context)
    }

    /// "Follow This Story…" in the article list: opens the editor with words taken from the headline.
    private func followStory(of article: Article) {
        let words: [String] = TopicSuggester.terms(from: article.title)
        var topic: FollowedTopic = FollowedTopic()
        topic.name     = words.prefix(3).joined(separator: " ")
        topic.terms    = words.joined(separator: ", ")
        topic.matchAll = words.count > 1
        editingTopicIsNew = true
        editingTopic      = topic
    }
    
    // MARK: OPML import

    private func countFeeds(in node: OPMLGroupNode) -> Int {
        node.feeds.count + node.subgroups.reduce(0) { $0 + countFeeds(in: $1) }
    }

    private func importOPML(from url: URL) {
        // Sandboxed apps must begin accessing the security-scoped
        // resource before reading the picked file.
        let accessed: Bool = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        guard let data = try? Data(contentsOf: url) else {
            importMessage = "Could not read that file."
            return
        }

        let parser: OPMLParser = OPMLParser()
        _ = parser.parse(data: data)

        guard countFeeds(in: parser.root) > 0 else {
            if let parseError = parser.parseError {
                importMessage = "Not a valid OPML file: \(parseError.localizedDescription)"
            } else {
                importMessage = "No feeds were found in that file."
            }
            return
        }

        var added: Int = 0
        var skipped: Int = 0
        var known: Set<String> = Set(feeds.map { $0.feedURL.absoluteString })

        // Reuse groups that already exist (by name) instead of creating duplicates.
        var foldersByName: [String: Folder] = [:]
        for folder in folders where foldersByName[folder.name] == nil {
            foldersByName[folder.name] = folder
        }

        func insert(node: OPMLGroupNode, into parentFolder: Folder?) {
            for feed in node.feeds {
                let key: String = feed.feedURL.absoluteString
                guard !known.contains(key) else {
                    skipped += 1
                    continue
                }
                let newFeed: Feed = Feed(title: feed.title, feedURL: feed.feedURL, siteURL: feed.siteURL)
                newFeed.folder = parentFolder
                context.insert(newFeed)
                known.insert(key)
                added += 1
            }
            for subgroup in node.subgroups {
                // Folders can't nest in this schema, so nested groups
                // are flattened into sibling folders.
                let target: Folder?
                if let name = subgroup.name {
                    if let existing = foldersByName[name] {
                        target = existing
                    } else {
                        let folder: Folder = Folder(name: name)
                        context.insert(folder)
                        foldersByName[name] = folder
                        target = folder
                    }
                } else {
                    target = parentFolder
                }
                insert(node: subgroup, into: target)
            }
        }

        insert(node: parser.root, into: nil)

        do {
            try context.save()
        } catch {
            importMessage = "Import failed: \(error.localizedDescription)"
            return
        }

        SyncManager.shared.publishSnapshot(context: context)

        var summary: String = "Imported \(added) feed\(added == 1 ? "" : "s")."
        if skipped > 0 {
            summary += " Skipped \(skipped) duplicate\(skipped == 1 ? "" : "s")."
        }
        importMessage = summary
    }
    
    private func exportOPML() {
        let success: Bool = OPMLExport.exportToDisk(folders: folders, feeds: feeds.filter { (feed: Feed) -> Bool in !feed.isSavedPages })
        if success {
            importMessage = "Subscriptions exported."
        }
    }
    
    
    // MARK: Detail

    @ViewBuilder
    private var detailPane: some View {
        if let article = selectedArticle {
            ArticleDetailView(article: article)
        } else if feeds.isEmpty {
            SuggestedFeedsView()
        } else {
            VStack(spacing: 14) {
                AppIconTile(size: 96)
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 6)
                Text("No Article Selected")
                    .font(.title3.weight(.semibold))
                Text("Choose an article from the list.")
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Selection → filter

    private var visibleFeedIDs: Set<UUID>? {
        switch selection {
            case .feed(let id)   : return Set([id])
            case .folder(let id) : return Set(folders.first { $0.id == id }?.feeds.map(\.id) ?? [])
            default              : return nil
        }
    }

    // MARK: Folder operations

    private func createFolder() {
        let name: String = folderNameDraft.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        context.insert(Folder(name: name))
        try? context.save()
    }

    private func renameFolder() {
        guard let folder = renamingFolder else { return }
        let name: String = folderNameDraft.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        folder.name = name
        try? context.save()
        renamingFolder = nil
    }

    private func deleteFolder(_ folder: Folder) {
        // .nullify delete rule unfiles the feeds automatically.
        context.delete(folder)
        try? context.save()
    }

    private func moveFeeds(_ feedIDs: [UUID], to folder: Folder?) {
        for id in feedIDs {
            if let feed = feeds.first(where: { $0.id == id }) {
                feed.folder = folder
            }
        }
        // Show where the feeds went.
        if let folder { expandedFolderIDs.insert(folder.id) }
        try? context.save()
    }

    /// Starts monitoring for new feeds and stops it for removed ones.
    /// Feeds that are already monitored are not touched (no refetch).
    private func restartMonitoring() {
        SyncManager.shared.reconcile(feeds: feeds, context: context)
    }
}

// MARK: - Feed row

struct FeedRow: View {
    let feed: Feed

    var body: some View {
        HStack(spacing: 8) {
            FeedIcon(feed: feed, size: 18)
            Text(feed.title)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let issue = SyncIssues.shared.issues[feed.id] {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .help("Couldn't update this feed: \(issue.message)")
                    .accessibilityLabel("Couldn't update this feed: \(issue.message)")
            } else if feed.feedURL.scheme?.lowercased() == "http" {
                Image(systemName: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.yellow)
                    .help("This feed uses an unencrypted http address, which macOS blocks. Open the feed's settings (right-click ▸ Settings…) to try the https address.")
                    .accessibilityLabel("Unencrypted http address. Open the feed's settings to try https.")
            }
            if feed.notificationsEnabled {
                Image(systemName: "bell.fill")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel("Notifications on")
            }
            CountBadge(count: feed.unreadCount)
        }
    }
}
