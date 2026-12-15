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
    @Environment(\.openSettings) private var openSettings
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
    var onFollow     : (Article) -> Void = { _ in }
    var onSaveSearch : (String) -> Void = { _ in }

    
    @Query(sort: \Article.published, order: .reverse)
    private var allArticles: [Article]
    @Query(sort: \Feed.title)
    private var feeds: [Feed]

    @AppStorage("rowDisplay") private var rowDisplayRaw: String = RowDisplay.detailed.rawValue
    @AppStorage("groupStories") private var groupStories: Bool = false
    /// Hides the read articles in every list but "Unread", which only shows unread articles anyway.
    @AppStorage("showOnlyUnread") private var onlyUnread: Bool = false
    // Read here so the list reacts when the digest engine settings change.
    @AppStorage("aiSummariesEnabled") private var aiEnabled  : Bool   = false
    @AppStorage("digestBackend")      private var backendRaw : String = ""

    private let aiStore: AIStoryStore = AIStoryStore.shared

    /// Stories by the id of their lead article, the ids hidden under a lead, and the stories shown open.
    @State private var stories         : [UUID: Story] = [:]
    @State private var hiddenIDs       : Set<UUID>     = []
    /// Exact duplicates by the id of the article that is shown instead.
    @State private var duplicates      : [UUID: [UUID]] = [:]
    @State private var expandedStories : Set<UUID>     = []
    /// In "Unread": the story you opened stays in the list, although it counts as read now, until you
    /// open something else or leave the view. Without this the story would vanish at the first click.
    @State private var pinnedIDs       : Set<UUID>     = []
    @State private var pendingGoto     : Date?
    @State private var showingShortcuts: Bool          = false
    @State private var showingDiagnostics: Bool        = false

    private var rowDisplay: RowDisplay {
        RowDisplay(rawValue: rowDisplayRaw) ?? .detailed
    }
    
    
    /// The unread filter does nothing in the "Unread" list, where every article is unread anyway.
    private var isUnreadList: Bool {
        if case .unread = selection { return true }
        return false
    }

    private var articles: [Article] {
        var list: [Article] = allArticles

        if let feedIDs {
            list = list.filter { article in
                guard let feedID = article.feed?.id else { return false }
                return feedIDs.contains(feedID)
            }
        }

        switch selection {
            case .unread    : list = list.filter { !$0.isRead || pinnedIDs.contains($0.id) }
            case .favorites : list = list.filter { $0.isFavorite }
            case .topic(let id):
                if let topic = TopicStore.topic(id) {
                    list = list.filter { TopicHaystacks.matches(topic, article: $0) }
                } else {
                    list = []
                }
            case .search(let id):
                if let saved = SavedSearchStore.search(id) {
                    let cutoff: Date? = SavedSearchMatcher.cutoff(for: saved)
                    list = list.filter { SavedSearchMatcher.matches(saved, article: $0, cutoff: cutoff) }
                } else {
                    list = []
                }
            default         : break
        }

        if onlyUnread && !isUnreadList {
            list = list.filter { !$0.isRead || pinnedIDs.contains($0.id) }
        }

        let query: String = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !query.isEmpty {
            list = list.filter { article in
                article.title.localizedStandardContains(query)
                    || (article.summary ?? "").localizedStandardContains(query)
                    || (article.author ?? "").localizedStandardContains(query)
            }
        }

        return list
    }

    /// One row of the list. The id is read once and kept here: `Article.id` goes through SwiftData and builds a
    /// key path every time, and the list asks for the id of each row again and again while it compares rows.
    private struct ListRow: Identifiable {
        let id      : UUID
        let article : Article
    }

    private struct DaySection {
        let day   : Date?
        var items : [ListRow]

        var title: String {
            guard let day else { return "Undated" }
            let calendar: Calendar = Calendar.current
            if calendar.isDateInToday(day)     { return "Today" }
            if calendar.isDateInYesterday(day) { return "Yesterday" }
            return day.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
    }

    /// Articles are already sorted newest first; group them by day.
    private func daySections(of list: [Article]) -> [DaySection] {
        let calendar: Calendar = Calendar.current
        var result: [DaySection] = []
        for article in list {
            let day: Date? = article.published.map { calendar.startOfDay(for: $0) }
            let row: ListRow = ListRow(id: article.id, article: article)
            if let last = result.last, last.day == day {
                result[result.count - 1].items.append(row)
            } else {
                result.append(DaySection(day: day, items: [row]))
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
        // `articles` goes through every article in the database; evaluate it once for each redraw.
        let list: [Article] = articles
        let unreadCount: Int = list.reduce(0) { (sum: Int, article: Article) -> Int in article.isRead ? sum : sum + 1 }
        let shown: [Article] = groupStories ? list.filter { !hiddenIDs.contains($0.id) } : list
        let sections: [DaySection] = daySections(of: shown)
        let lookup: [UUID: Article] = stories.isEmpty
            ? [UUID: Article]()
            : Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        ScrollViewReader { proxy in
        List(selection: $selectedArticle) {
            ForEach(Array(sections.enumerated()), id: \.offset) { _, section in
                Section {
                    ForEach(section.items) { (item: ListRow) in
                        let article: Article = item.article
                        row(article, lookup: lookup)

                        if groupStories, expandedStories.contains(article.id), let story = stories[article.id] {
                            ForEach(story.memberIDs, id: \.self) { memberID in
                                if let member = lookup[memberID] {
                                    row(member, lookup: lookup, indented: true)
                                }
                            }
                        }
                    }
                } header: {
                    Text(section.title)
                        .font(.subheadline.weight(.semibold))
                        .textCase(nil)
                }
            }
        }
        // Single-key shortcuts, like in many news readers. See KeyboardShortcutsView for the list.
        .onKeyPress(phases: .down) { (press: KeyPress) -> KeyPress.Result in
            handleKey(press)
        }
        .onChange(of: selectedArticle) { _, article in
            guard let article else { return }
            proxy.scrollTo(article.id)
        }
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .overlay {
            if list.isEmpty {
                if onlyUnread && !isUnreadList {
                    ContentUnavailableView("No Unread Articles", systemImage: "checkmark.circle",
                                           description: Text("Everything here has been read. Turn off the unread filter to see read articles."))
                } else {
                    ContentUnavailableView("No Articles",systemImage: "tray",description: Text("Add a feed from the sidebar to get started."))
                }
            }
        }
        .toolbar {
            // Feeds: add, refresh, mark as read.
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    showingAddFeed = true
                } label: {
                    Image(systemName: "plus")
                }
                .help("Add a feed")
                .accessibilityLabel("Add a feed")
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
                .accessibilityLabel("Sync all feeds")
                Button {
                    markAllRead()
                } label: {
                    Image(systemName: "checkmark.circle.fill")
                }
                .disabled(list.allSatisfy(\.isRead))
                .help("Mark All as Read")
                .accessibilityLabel("Mark All as Read")
            }

            ToolbarSpacer(.fixed, placement: .primaryAction)

            // How the list looks.
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    rowDisplayRaw = rowDisplay == .compact ? RowDisplay.detailed.rawValue : RowDisplay.compact.rawValue
                } label: {
                    Image(systemName: rowDisplay == .compact ? "text.alignleft" : "text.justify")
                }
                .help(rowDisplay == .compact ? "Show previews" : "Show titles only")
                .accessibilityLabel(rowDisplay == .compact ? "Show previews" : "Show titles only")
                Toggle(isOn: $onlyUnread) {
                    Image(systemName: onlyUnread ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
                .disabled(isUnreadList)
                .help(onlyUnread ? "Show read and unread articles" : "Show only unread articles")
                .accessibilityLabel(onlyUnread ? "Show read and unread articles" : "Show only unread articles")
                // The sparkles variant means that an AI engine is ready and also matches by meaning.
                Toggle(isOn: $groupStories) {
                    Image(systemName: aiReady ? "sparkles.rectangle.stack" : "square.stack.3d.up")
                }
                .help(groupToggleHelp)
                .accessibilityLabel(groupToggleHelp)
            }

            ToolbarSpacer(.fixed, placement: .primaryAction)

            // Language model: briefing and questions.
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    openWindow(id: "digest", value: digestScope)
                } label: {
                    Image(systemName: "sparkles")
                }
                .help("Summarize what's new…")
                .accessibilityLabel("Summarize what's new…")
                Button {
                    openWindow(id: "ask")
                } label: {
                    Image(systemName: "questionmark.bubble")
                }
                .help("Ask your feeds…")
                .accessibilityLabel("Ask your feeds…")
            }

            ToolbarSpacer(.fixed, placement: .primaryAction)

            // Things used rarely.
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("New Group…", systemImage: "folder.badge.plus", action: onNewFolder)
                    Divider()
                    Button("Import Subscriptions…", systemImage: "square.and.arrow.down", action: onImportOPML)
                    Button("Export Subscriptions…", systemImage: "square.and.arrow.up", action: onExportOPML)
                    Divider()
                    Button("Save Page…", systemImage: "arrow.down.doc") {
                        NotificationCenter.default.post(name: .savePageRequested, object: nil)
                    }
                    Button("Save Current Search…", systemImage: "magnifyingglass") { onSaveSearch(searchText) }
                        .disabled(searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Divider()
                    Button("Feed Diagnostics…", systemImage: "stethoscope") { showingDiagnostics = true }
                    Button("Settings…", systemImage: "gearshape") { openSettings() }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .help("More")
                .accessibilityLabel("More")
            }
        }
        .task(id: ClusterKey(enabled : groupStories,
                             count   : list.count,
                             first   : list.first?.id,
                             ai      : usesAI ? aiStore.revision : -1,
                             unread  : unreadCount,
                             open    : expandedStories.count,
                             chosen  : selectedArticle?.id)) {
            await recluster()
        }
        // Starts, or schedules, the language model's pass over new articles.
        .task(id: AIKey(enabled: groupStories && aiEnabled, backend: backendRaw,
                        count: allArticles.count, first: allArticles.first?.id)) {
            if groupStories && aiEnabled { aiStore.requestRun() } else { aiStore.cancel() }
        }
        .overlay(alignment: .bottom) {
            storyStatus
        }
        // Leaving the view, or switching grouping off, releases what was kept in place.
        .onChange(of: selection) { _, _ in pinnedIDs = [] }
        .onChange(of: groupStories) { _, _ in pinnedIDs = [] }
        // Opening the lead article of a collapsed story counts as reading the story.
        .onChange(of: selectedArticle) { _, article in
            guard groupStories, let article else { return }
            pinnedIDs = idsOfStory(containing: article)
            if expandedStories.contains(article.id) {
                markRead(duplicates[article.id] ?? [])     // the story is open: only the article's own duplicates
            } else {
                markRead(readTogether(with: article))
            }
        }
        .sheet(isPresented: $showingDiagnostics) {
            FeedDiagnosticsView(feeds: feeds)
        }
        .sheet(isPresented: $showingShortcuts) {
            KeyboardShortcutsView()
        }
        .onReceive(NotificationCenter.default.publisher(for: .showShortcutsRequested)) { (_: Notification) in
            showingShortcuts = true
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

    private struct ClusterKey: Hashable {
        let enabled : Bool
        let count   : Int
        let first   : UUID?
        let ai      : Int      // changes whenever the language model has decided about more articles
        let unread  : Int      // only unread articles are grouped, so reading changes the groups
        let open    : Int      // number of stories shown open
        let chosen  : UUID?    // the selected article keeps its story together while it is read
    }

    /// The language model is used when summaries are on and an engine is ready.
    /// "Write briefings with AI" is on and an engine is set up, so grouping can also match by meaning.
    private var aiReady: Bool {
        aiEnabled && DigestSettings.engine() != nil
    }

    private var groupToggleHelp: String {
        let action: String = groupStories ? "Show every article separately" : "Group articles about the same story"
        if aiReady { return "\(action) (AI also matches by meaning)" }
        return "\(action) (words only; turn on “Write briefings with AI” in Settings to match by meaning)"
    }

    private var usesAI: Bool {
        groupStories && aiEnabled && DigestSettings.engine() != nil
    }

    private struct AIKey: Hashable {
        let enabled : Bool
        let backend : String
        let count   : Int
        let first   : UUID?
    }

    @ViewBuilder
    private var storyStatus: some View {
        if groupStories, aiEnabled {
            if let progress = aiStore.progress {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Checking stories… \(progress.done)/\(progress.total)")
                        .font(.caption)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 10)
            } else if let notice = aiStore.notice {
                Text(notice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.bottom, 10)
            }
        }
    }

    private static func input(for article: Article, summaryLimit: Int) -> StoryInput {
        let summary: String = summaryLimit > 0 ? HTMLText.plain(article.summary ?? "", limit: summaryLimit) : ""
        return StoryInput(id      : article.id,
                          feedID  : article.feed?.id,
                          title   : article.title,
                          summary : summary,
                          date    : article.published,
                          link    : article.link)
    }

    private func recluster() async {
        guard groupStories else {
            stories    = [:]
            hiddenIDs  = []
            duplicates = [:]
            return
        }

        // Only unread articles are grouped, so a read article is never a "lead" that hides unread ones.
        // The exceptions are stories that are open or selected right now: they stay together until
        // you move on, so the list doesn't change under you while you read.
        let keep: Set<UUID> = idsKeptTogether()
        var current: [Article] = []
        for article in articles where !article.isRead || keep.contains(article.id) {
            current.append(article)
        }

        // 1. The same article seen twice (same address in two feeds, or the same headline in another
        //    feed on the same day) is folded into one. It is not counted as "more" in a story.
        var duplicateInputs: [StoryInput] = []
        for article in current {
            duplicateInputs.append(Self.input(for: article, summaryLimit: 0))
        }
        let duplicateMap: [UUID: [UUID]] = DuplicateFinder.find(duplicateInputs)
        var duplicateIDs: Set<UUID> = Set<UUID>()
        for ids in duplicateMap.values { duplicateIDs.formUnion(ids) }
        let distinct: [Article] = current.filter { !duplicateIDs.contains($0.id) }

        // 2. Articles the language model has already decided about are grouped by its answer.
        //    All others are grouped by words.
        var wordArticles: [Article] = distinct
        var aiStories: [Story] = []

        if usesAI {
            let decided: [UUID: UUID] = aiStore.assignments
            var byStory: [UUID: [Article]] = [:]
            wordArticles = []
            for article in distinct {
                if let story = decided[article.id] { byStory[story, default: []].append(article) }
                else                               { wordArticles.append(article) }
            }
            for members in byStory.values where members.count > 1 {
                var feedIDs: Set<UUID> = Set<UUID>()
                for member in members {
                    if let feedID = member.feed?.id { feedIDs.insert(feedID) }
                }
                var others: [UUID] = []
                for member in members.dropFirst() { others.append(member.id) }
                aiStories.append(Story(leadID: members[0].id, memberIDs: others, sourceCount: max(feedIDs.count, 1)))
            }
        }

        var inputs: [StoryInput] = []
        for article in wordArticles.prefix(StoryClusterer.maxInputs) {
            inputs.append(Self.input(for: article, summaryLimit: 200))
        }

        let wordStories: [Story] = await StoryClusterer.run(inputs)
        guard !Task.isCancelled else { return }

        var byLead: [UUID: Story] = [:]
        var hidden: Set<UUID>     = duplicateIDs
        for story in wordStories + aiStories {
            byLead[story.leadID] = story
            hidden.formUnion(story.memberIDs)
        }

        stories    = byLead
        hiddenIDs  = hidden
        duplicates = duplicateMap
        expandedStories.formIntersection(byLead.keys)
    }

    /// Articles of the stories that are shown open or contain the selected article, with their duplicates.
    private func idsKeptTogether() -> Set<UUID> {
        var keep: Set<UUID> = Set<UUID>()

        for story in stories.values {
            let isOpen: Bool     = expandedStories.contains(story.leadID)
            let hasChosen: Bool  = selectedArticle.map { story.leadID == $0.id || story.memberIDs.contains($0.id) } ?? false
            guard isOpen || hasChosen else { continue }

            keep.insert(story.leadID)
            keep.formUnion(story.memberIDs)
        }

        // The article you opened and what was kept in place for it (see `pinnedIDs`) is still clustered,
        // read or not. Otherwise an exact duplicate of it would stop being folded into it and show up
        // as a second identical row.
        keep.formUnion(pinnedIDs)
        if let selected = selectedArticle { keep.insert(selected.id) }

        let base: [UUID] = Array(keep)
        for id in base {
            if let copies = duplicates[id] { keep.formUnion(copies) }
        }
        return keep
    }

    /// The article with its duplicates and, if it belongs to a story, the whole story.
    private func idsOfStory(containing article: Article) -> Set<UUID> {
        var ids: Set<UUID> = Set<UUID>([article.id])
        for story in stories.values where story.leadID == article.id || story.memberIDs.contains(article.id) {
            ids.insert(story.leadID)
            ids.formUnion(story.memberIDs)
        }
        let base: [UUID] = Array(ids)
        for id in base {
            if let copies = duplicates[id] { ids.formUnion(copies) }
        }
        return ids
    }

    /// Ids that count as read together with `article`: its exact duplicates and, for the lead of a
    /// story, the other articles of the story with their duplicates.
    private func readTogether(with article: Article) -> [UUID] {
        var ids: [UUID] = duplicates[article.id] ?? []
        if let story = stories[article.id] {
            for memberID in story.memberIDs {
                ids.append(memberID)
                ids.append(contentsOf: duplicates[memberID] ?? [])
            }
        }
        return ids
    }

    private func markRead(_ ids: [UUID]) {
        let wanted: Set<UUID> = Set(ids)
        var changed: Bool = false
        for article in allArticles where wanted.contains(article.id) && !article.isRead {
            article.isRead = true
            changed = true
        }
        if changed {
            try? context.save()
            SyncManager.shared.publishSnapshot(context: context)
        }
    }

    /// Marks everything above or below an article, in the order the list shows it, as read.
    private func markRows(above: Bool, of article: Article) {
        let rows: [Article] = visibleArticles()
        guard let index = rows.firstIndex(where: { $0.id == article.id }) else { return }
        let part: [Article] = above ? Array(rows[..<index]) : Array(rows[(index + 1)...])
        markRead(part.map { (item: Article) -> UUID in item.id })
    }

    private func toggleStory(_ leadID: UUID) {
        if expandedStories.contains(leadID) { expandedStories.remove(leadID) }
        else                                { expandedStories.insert(leadID) }
    }

    private func row(_ article: Article, lookup: [UUID: Article], indented: Bool = false) -> some View {
        let story: Story? = groupStories && !indented ? stories[article.id] : nil

        return ArticleRow(article        : article,
                          moreCount      : story?.memberIDs.count ?? 0,
                          moreSources    : story?.sourceCount ?? 0,
                          isExpanded     : expandedStories.contains(article.id),
                          onToggleStory  : story == nil ? nil : { toggleStory(article.id) })
            .padding(.leading, indented ? 22 : 0)
            .tag(article)
            .listRowSeparator(.hidden)
            .contextMenu {
                if story != nil {
                    Button(expandedStories.contains(article.id) ? "Hide Related Articles" : "Show Related Articles") {
                        toggleStory(article.id)
                    }
                    Button("Mark Story as Read") {
                        article.isRead = true
                        markRead(readTogether(with: article))
                    }
                    Divider()
                }
                Button(article.isRead ? "Mark as Unread" : "Mark as Read") {
                    article.isRead.toggle()
                    try? context.save()
                    if article.isRead, groupStories { markRead(duplicates[article.id] ?? []) }
                    SyncManager.shared.publishSnapshot(context: context)
                }
                Button(article.isFavorite ? "Remove from Favorites" : "Add to Favorites") {
                    article.isFavorite.toggle()
                    try? context.save()
                    CloudSync.shared.noteFavoritesChanged()
                }
                Button("Mark Articles Above as Read") { markRows(above: true, of: article) }
                Button("Mark Articles Below as Read") { markRows(above: false, of: article) }
                Button("Follow This Story…") {
                    onFollow(article)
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

    /// The articles in the order they are shown, with the members of open stories.
    private func visibleArticles() -> [Article] {
        let shown: [Article] = groupStories ? articles.filter { !hiddenIDs.contains($0.id) } : articles
        guard groupStories, !expandedStories.isEmpty else { return shown }

        var byID: [UUID: Article] = [:]
        for article in articles { byID[article.id] = article }

        var rows: [Article] = []
        for article in shown {
            rows.append(article)
            guard expandedStories.contains(article.id), let story = stories[article.id] else { continue }
            for memberID in story.memberIDs {
                if let member = byID[memberID] { rows.append(member) }
            }
        }
        return rows
    }

    /// Moves the selection down (1) or up (-1). Without a selection, or if the selected article is no
    /// longer listed (read articles leave "Unread"), it starts at the first article.
    private func moveSelection(_ step: Int) {
        let rows: [Article] = visibleArticles()
        guard !rows.isEmpty else { return }

        var target: Int = 0
        if let current = selectedArticle, let index = rows.firstIndex(where: { $0.id == current.id }) {
            target = min(max(index + step, 0), rows.count - 1)
        }
        selectedArticle = rows[target]
    }

    // MARK: Keyboard

    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        let blocked: EventModifiers = [.command, .control, .option]
        guard press.modifiers.intersection(blocked).isEmpty else { return .ignored }

        let key: String = press.characters

        // "g" starts a two-key jump: g u (Unread), g f (Favorites), g a (All Articles).
        if let started = pendingGoto {
            pendingGoto = nil
            if Date.now.timeIntervalSince(started) < 1.5 {
                let targets: [String: String] = ["u": "unread", "f": "favorites", "a": "all"]
                if let target = targets[key] {
                    NotificationCenter.default.post(name: .goToRequested, object: nil, userInfo: ["target": target])
                    return .handled
                }
            }
        }

        switch key {
            case "j":
                moveSelection(1)
            case "k":
                moveSelection(-1)
            case "m":
                toggleSelectedRead()
            case "s":
                toggleSelectedFavorite()
            case "o", "v":
                if let link = selectedArticle?.link { NSWorkspace.shared.open(link) }
            case "r":
                NotificationCenter.default.post(name: .readerCommandRequested, object: nil, userInfo: ["command": "toggleReader"])
            case " ":
                if press.modifiers.contains(.shift) {
                    ReaderScroller.shared.scroll(forward: false, atEnd: { })
                } else {
                    ReaderScroller.shared.scroll(forward: true, atEnd: { moveSelection(1) })
                }
            case "/":
                NotificationCenter.default.post(name: .focusSearchRequested, object: nil)
            case "?":
                showingShortcuts = true
            case "g":
                pendingGoto = Date.now
            default:
                return .ignored
        }
        return .handled
    }

    private func toggleSelectedRead() {
        guard let article = selectedArticle else { return }
        article.isRead.toggle()
        try? context.save()
        SyncManager.shared.publishSnapshot(context: context)
    }

    private func toggleSelectedFavorite() {
        guard let article = selectedArticle else { return }
        article.isFavorite.toggle()
        try? context.save()
        CloudSync.shared.noteFavoritesChanged()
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
    @AppStorage("listTitleSize")   private var titleSize : Double = 13
    @AppStorage("listTextSize")    private var textSize  : Double = 11
    let article: Article

    /// Set for the lead article of a story: how many articles are collapsed under it.
    var moreCount     : Int = 0
    var moreSources   : Int = 0
    var isExpanded    : Bool = false
    var onToggleStory : (() -> Void)? = nil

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
                            .accessibilityLabel("Unread")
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
                            .accessibilityLabel("Favorite")
                    }
                    if moreCount > 0, let onToggleStory {
                        Button(action: onToggleStory) {
                            HStack(spacing: 3) {
                                Text("+\(moreCount) more")
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 8, weight: .bold))
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Color.accentColor.opacity(0.15)))
                            .foregroundStyle(Color.accentColor)
                        }
                        .buttonStyle(.plain)
                        .help("\(moreCount) more article\(moreCount == 1 ? "" : "s") about this story from \(moreSources) source\(moreSources == 1 ? "" : "s")")
                        .accessibilityLabel(isExpanded ? "Hide \(moreCount) related articles" : "Show \(moreCount) related articles")
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)

                Text(article.title)
                    .font(ReaderFonts.swiftUI(titleFont, size: CGFloat(titleSize)).weight(article.isRead ? .semibold : .bold))
                    .foregroundStyle(article.isRead ? .secondary : .primary)
                    .lineLimit(3)

                if rowDisplay == .detailed,
                   let summary = plainPreview(article), !summary.isEmpty {
                    Text(summary)
                        .font(ReaderFonts.swiftUI(textFont, size: CGFloat(textSize)).weight(.light))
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
        PreviewCache.text(for: article)
    }
}

/// The plain-text preview of an article. Cleaning the HTML takes a while, and every row of the list
/// asks for it each time the list is drawn, so the result is kept.
enum PreviewCache {
    private static let cache: NSCache<NSUUID, NSString> = {
        let created: NSCache<NSUUID, NSString> = NSCache<NSUUID, NSString>()
        created.countLimit = 6000
        return created
    }()

    static func text(for article: Article) -> String? {
        let key: NSUUID = article.id as NSUUID
        if let hit = cache.object(forKey: key) {
            return hit.length == 0 ? nil : (hit as String)
        }
        let source: String = article.summary ?? article.contentHTML ?? ""
        let text: String = source.isEmpty ? "" : HTMLText.plain(source, limit: 240)
        cache.setObject(text as NSString, forKey: key)
        return text.isEmpty ? nil : text
    }
}
