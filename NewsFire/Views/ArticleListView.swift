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
    @Environment(\.openWindow)   private var openWindow
    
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

    private struct DaySection {
        let day   : Date?
        var items : [Article]

        var title: String {
            guard let day else { return "Undated" }
            let calendar = Calendar.current
            if calendar.isDateInToday(day)     { return "Today" }
            if calendar.isDateInYesterday(day) { return "Yesterday" }
            return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
    }

    /// Articles are already sorted newest first; group them by day.
    private func daySections(of list: [Article]) -> [DaySection] {
        let calendar = Calendar.current
        var result: [DaySection] = []
        for article in list {
            let day = article.published.map { calendar.startOfDay(for: $0) }
            if let last = result.last, last.day == day {
                result[result.count - 1].items.append(article)
            } else {
                result.append(DaySection(day: day, items: [article]))
            }
        }
        return result
    }

    /// The digest window opens for whatever is selected in the sidebar.
    private var digestScope: DigestScope {
        switch selection {
            case .feed(let id)   : return .feed(id)
            case .folder(let id) : return .folder(id)
            default              : return .all
        }
    }

    var body: some View {
        let sections = daySections(of: articles)

        List(selection: $selectedArticle) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                Section {
                    ForEach(section.items) { article in
                        row(article)
                    }
                } header: {
                    Text(section.title)
                        .font(.subheadline.weight(.semibold))
                        .textCase(nil)
                }
            }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if articles.isEmpty {
                ContentUnavailableView("No Articles",systemImage: "tray",description: Text("Add a feed from the sidebar to get started."))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    openWindow(id: "digest", value: digestScope)
                } label: {
                    Image(systemName: "sparkles")
                }
                .help("Summarize what's new…")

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

    private func row(_ article: Article) -> some View {
        ArticleRow(article: article)
            .tag(article)
            .listRowSeparator(.hidden)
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
    @AppStorage("rowDisplay") private var rowDisplayRaw: String = RowDisplay.detailed.rawValue
    @AppStorage("readerTitleFont") private var titleFont : String = "sans"
    @AppStorage("readerFont")      private var textFont  : String = "serif"
    let article: Article

    @State private var thumbnail: URL?

    private var rowDisplay: RowDisplay {
        RowDisplay(rawValue: rowDisplayRaw) ?? .detailed
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    if !article.isRead {
                        Circle()
                            .fill(Color.accentColor)
                            .frame(width: 7, height: 7)
                    }
                    if let feed = article.feed {
                        FeedIcon(feed: feed, size: 14)
                        Text(feed.title)
                            .lineLimit(1)
                    }
                    if let published = article.published {
                        Text("·")
                        Text(published, format: Date.RelativeFormatStyle(presentation: .named))
                            .lineLimit(1)
                    }
                    if article.isFavorite {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Text(article.title)
                    .font(ReaderFonts.swiftUI(titleFont, size: 13).weight(article.isRead ? .semibold : .bold))
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(3)

                if rowDisplay == .detailed,
                   let summary = plainPreview(article), !summary.isEmpty {
                    Text(summary)
                        .font(ReaderFonts.swiftUI(textFont, size: 11).weight(.light))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            Spacer(minLength: 0)

            if rowDisplay == .detailed, let thumbnail {
                RemoteImage(url: thumbnail, width: 92, height: 68)
            }
        }
        .padding(.vertical, rowDisplay == .compact ? 3 : 6)
        .contentShape(Rectangle())
        .task(id: article.id) {
            thumbnail = article.imageURL
                ?? ArticleImage.firstURL(in: article.contentHTML ?? article.summary,
                                         base: article.link ?? article.feed?.siteURL)
        }
    }

    private func plainPreview(_ article: Article) -> String? {
        let source = article.summary ?? article.contentHTML ?? ""
        guard !source.isEmpty else { return nil }
        return HTMLText.plain(source, limit: 240)
    }
}
