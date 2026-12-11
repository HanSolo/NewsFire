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

    private static let allowedImportTypes  : [UTType]          = {
        var types: [UTType] = [.xml, .text]
        if let opml = UTType(filenameExtension: "opml") {
            types.append(opml)
        }
        return types
    }()
    
    private var unfiledFeeds: [Feed] {
        feeds.filter { $0.folder == nil }
    }

    
    var body: some View {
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
                                        })
            .navigationTitle(listTitle)
            .navigationSplitViewColumnWidth(min: 340, ideal: 420, max: 560)
        } detail: {
            detailPane
        }
        .sheet(item: $settingsFeed) { feed in
            FeedSettingsView(feed: feed)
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
        .searchable(text: $searchText, prompt: "Search articles")
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !NetworkMonitor.shared.isOnline {
                Label("Offline — showing saved articles", systemImage: "wifi.slash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(.bar)
            }
        }
        // Catch up as soon as the connection is back.
        .onReceive(NotificationCenter.default.publisher(for: .networkReconnected)) { _ in
            Task { await SyncManager.shared.syncAll(feeds: feeds, context: context) }
        }
        .task { restartMonitoring() }
        .onChange(of: feeds.map(\.id)) { _, _ in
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

    /// Selects the article a clicked notification refers to.
    private func openArticle(from note: Notification) {
        guard let idString = note.userInfo?["articleID"] as? String,
              let id       = UUID(uuidString: idString) else { return }

        var descriptor = FetchDescriptor<Article>(predicate: #Predicate { $0.id == id })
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
            let ids = droppedStrings.compactMap { UUID(uuidString: $0) }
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
            case .none         : return "Items"
        }
    }
    
    // MARK: OPML import

    private func countFeeds(in node: OPMLGroupNode) -> Int {
        node.feeds.count + node.subgroups.reduce(0) { $0 + countFeeds(in: $1) }
    }

    private func importOPML(from url: URL) {
        // Sandboxed apps must begin accessing the security-scoped
        // resource before reading the picked file.
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed { url.stopAccessingSecurityScopedResource() }
        }

        guard let data = try? Data(contentsOf: url) else {
            importMessage = "Could not read that file."
            return
        }

        let parser = OPMLParser()
        _ = parser.parse(data: data)

        guard countFeeds(in: parser.root) > 0 else {
            if let parseError = parser.parseError {
                importMessage = "Not a valid OPML file: \(parseError.localizedDescription)"
            } else {
                importMessage = "No feeds were found in that file."
            }
            return
        }

        var added   = 0
        var skipped = 0
        var known   = Set(feeds.map { $0.feedURL.absoluteString })

        // Reuse groups that already exist (by name) instead of creating duplicates.
        var foldersByName: [String: Folder] = [:]
        for folder in folders where foldersByName[folder.name] == nil {
            foldersByName[folder.name] = folder
        }

        func insert(node: OPMLGroupNode, into parentFolder: Folder?) {
            for feed in node.feeds {
                let key = feed.feedURL.absoluteString
                guard !known.contains(key) else {
                    skipped += 1
                    continue
                }
                let newFeed = Feed(title: feed.title, feedURL: feed.feedURL, siteURL: feed.siteURL)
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
                        let folder = Folder(name: name)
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

        var summary = "Imported \(added) feed\(added == 1 ? "" : "s")."
        if skipped > 0 {
            summary += " Skipped \(skipped) duplicate\(skipped == 1 ? "" : "s")."
        }
        importMessage = summary
    }
    
    private func exportOPML() {
        let success = OPMLExport.exportToDisk(folders: folders, feeds: feeds)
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
        let name = folderNameDraft.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        context.insert(Folder(name: name))
        try? context.save()
    }

    private func renameFolder() {
        guard let folder = renamingFolder else { return }
        let name = folderNameDraft.trimmingCharacters(in: .whitespaces)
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
            if feed.notificationsEnabled {
                Image(systemName: "bell.fill")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            CountBadge(count: feed.unreadCount)
        }
    }
}
