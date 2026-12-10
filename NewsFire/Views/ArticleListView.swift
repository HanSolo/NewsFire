//
//  ArticleListView.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftUI
import SwiftData

struct ArticleListView: View {
    @Environment(\.modelContext) private var context
    
    @Binding var selectedArticle: Article?
    
    @State private var showingAddFeed : Bool = false
    @State private var pendingFeedURL : String?
    @State private var isSyncing      : Bool = false
    
    
    let selection : SidebarSelection?
    let feedIDs   : Set<UUID>?
    var searchText: String = ""


    /// Actions owned by ContentView (folder creation / OPML import).
    var onNewFolder  : () -> Void = {}
    var onImportOPML : () -> Void = {}
    var onExportOPML : () -> Void = {}

    
    @Query(sort: \Article.published, order: .reverse)
    private var allArticles: [Article]
    @Query(sort: \Feed.title)
    private var feeds: [Feed]

    @AppStorage("rowDisplay") private var rowDisplayRaw: String = RowDisplay.detailed.rawValue

    private var rowDisplay: RowDisplay {
        RowDisplay(rawValue: rowDisplayRaw) ?? .detailed
    }
    
    
    private var articles: [Article] {
        var list = allArticles

        if let feedIDs {
            list = list.filter { article in
                guard let feedID = article.feed?.id else { return false }
                return feedIDs.contains(feedID)
            }
        }

        switch selection {
            case .unread    : list = list.filter { !$0.isRead }
            case .favorites : list = list.filter { $0.isFavorite }
            default         : break
        }

        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            list = list.filter { article in
                article.title.localizedStandardContains(query)
                    || (article.summary ?? "").localizedStandardContains(query)
                    || (article.author ?? "").localizedStandardContains(query)
            }
        }

        return list
    }

    var body: some View {
        List(selection: $selectedArticle) {
            Section {
                ForEach(articles) { article in
                    ArticleRow(article: article)
                        .tag(article)
                        .contextMenu {
                            Button(article.isRead ? "Mark as Unread" : "Mark as Read") {
                                article.isRead.toggle()
                                try? context.save()
                                SyncManager.shared.publishSnapshot(context: context)
                            }
                            Button(article.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                                article.isFavorite.toggle()
                                try? context.save()
                            }
                            Divider()
                            if let link = article.link {
                                Button("Open in Browser") {
                                    NSWorkspace.shared.open(link)
                                }
                            }
                            if let feed = article.feed {
                                Button("Copy Feed Link") {
                                    NSPasteboard.general.clearContents()
                                    NSPasteboard.general.setString(feed.feedURL.absoluteString, forType: .string)
                                }
                            }
                        }
                }
            }
        }
        .overlay {
            if articles.isEmpty {
                ContentUnavailableView("No Articles",systemImage: "tray",description: Text("Add a feed from the sidebar to get started."))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                SettingsLink {
                    Image(systemName: "gearshape")
                }
                .help("Settings")

                Button(action: onNewFolder) {
                    Image(systemName: "folder.badge.plus")
                }
                .help("New group")

                Button(action: onImportOPML) {
                    Image(systemName: "square.and.arrow.down")
                }
                .help("Import subscriptions from OPML…")

                Button(action: onExportOPML) {
                    Image(systemName: "square.and.arrow.up")
                }
                .help("Export subscriptions as OPML…")
                
                Button {
                    showingAddFeed = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("Add a feed")

                Button {
                    Task {
                        isSyncing = true
                        await SyncManager.shared.syncAll(feeds: feeds, context: context)
                        isSyncing = false
                    }
                } label: {
                    if isSyncing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.clockwise")
                    }
                }
                .disabled(isSyncing || feeds.isEmpty)
                .help("Sync all feeds")

                Button {
                    rowDisplayRaw = rowDisplay == .compact ? RowDisplay.detailed.rawValue : RowDisplay.compact.rawValue
                } label: {
                    Image(systemName: rowDisplay == .compact ? "text.alignleft" : "text.justify")
                }
                .help(rowDisplay == .compact ? "Show previews" : "Show titles only")
                
                
                Button {
                    markAllRead()
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .disabled(articles.allSatisfy(\.isRead))
                .help("Mark All as Read")
            }
        }
        .sheet(isPresented: $showingAddFeed, onDismiss: { pendingFeedURL = nil }) {
            AddFeedView(initialURL: pendingFeedURL)
        }
        .onReceive(NotificationCenter.default.publisher(for: .addFeedRequested)) { note in
            pendingFeedURL = note.userInfo?["url"] as? String
            FeedURL.pending = nil
            showingAddFeed = true
        }
        .task {
            // A feed:// link that launched the app arrives before this view exists.
            if let address = FeedURL.pending {
                FeedURL.pending = nil
                pendingFeedURL  = address
                showingAddFeed  = true
            }
        }
    }

    private func markAllRead() {
        for article in articles where !article.isRead {
            article.isRead = true
        }
        try? context.save()
        SyncManager.shared.publishSnapshot(context: context)
    }
}

// MARK: - Article row

struct ArticleRow: View {
    @AppStorage("rowDisplay")    private var rowDisplayRaw: String = RowDisplay.detailed.rawValue
    let article: Article

    private var rowDisplay: RowDisplay {
        RowDisplay(rawValue: rowDisplayRaw) ?? .detailed
    }

    
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            if !article.isRead {
                Circle()
                    .fill(Color.accentColor)
                    .frame(width: 8, height: 8)
                    .padding(.top, 6)
            } else {
                Color.clear.frame(width: 8, height: 8)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(article.title)
                    .font(.headline)
                    .fontWeight(article.isRead ? .regular : .semibold)
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(2)

                if rowDisplay == .detailed,
                   let summary = plainPreview(article), !summary.isEmpty {
                    Text(summary)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                HStack(spacing: 4) {
                    if let published = article.published {
                        Text(published,
                             format: Date.RelativeFormatStyle(
                                 presentation: .named))
                    }
                    if let author = article.author, !author.isEmpty {
                        Text("·")
                        Text(author)
                    }
                    if article.isFavorite {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                    }
                }
                .font(.caption)
                .foregroundStyle(.tertiary)
            }

            Spacer(minLength: 0)
        }
        .padding(.vertical, rowDisplay == .compact ? 2 : 4)
        .contentShape(Rectangle())
    }

    private func plainPreview(_ article: Article) -> String? {
        let source = article.summary ?? article.contentHTML ?? ""
        guard !source.isEmpty else { return nil }
        return HTMLText.plain(source, limit: 240)
    }
}

