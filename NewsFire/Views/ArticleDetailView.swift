//
//  ArticleDetailView.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftUI
import SwiftData


struct ArticleDetailView: View {
    let article: Article

    @Environment(\.modelContext) private var context

    @AppStorage("alwaysReader") private var alwaysReader : Bool    = false

    @State private var showingReader : Bool    = false
    @State private var readerHTML    : String?
    @State private var isLoading     : Bool    = false
    @State private var readerError   : String?
    @State private var isSavedOffline: Bool    = false
    @State private var showingStyle  : Bool    = false
    @State private var speaker       : DigestSpeaker = DigestSpeaker()

    @AppStorage(ReaderStyle.themeKey) private var themeRaw : String = ReaderTheme.system.rawValue

    private var theme: ReaderTheme { ReaderTheme(rawValue: themeRaw) ?? .system }

    var body: some View {
        ZStack(alignment: .bottom) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    if let color = theme.backgroundColor {
                        color.ignoresSafeArea()
                    }
                }

            footer
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .padding(.bottom, 16)
        }
        .frame(minWidth: 420, minHeight: 300)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showingStyle.toggle()
                } label: {
                    Label("Text and Colors", systemImage: "textformat.size")
                }
                .help("Text and colors of the reader")
                .popover(isPresented: $showingStyle, arrowEdge: .bottom) {
                    Form {
                        ReaderStyleControls()
                    }
                    .formStyle(.grouped)
                    .frame(width: 380, height: 520)
                }
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    toggleFavorite()
                } label: {
                    Label(article.isFavorite ? "Remove from Favorites" : "Add to Favorites",
                          systemImage: article.isFavorite ? "star.fill" : "star")
                }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .foregroundStyle(article.isFavorite ? Color.yellow : Color.primary)
                .help(article.isFavorite ? "Remove from Favorites (⇧⌘F)" : "Add to Favorites (⇧⌘F)")
            }
        }
        // Keyboard commands from the article list (r: reader view, o: open the original).
        .onReceive(NotificationCenter.default.publisher(for: .readerCommandRequested)) { (note: Notification) in
            let command: String = (note.userInfo?["command"] as? String) ?? ""
            switch command {
                case "toggleReader":
                    if article.link != nil { toggleReader() }
                case "openOriginal":
                    if let link = article.link { NSWorkspace.shared.open(link) }
                default:
                    break
            }
        }
        // Runs again for every newly selected article.
        .task(id: article.id) {
            speaker.stop()
            await prepare()
        }
        .onDisappear { speaker.stop() }
    }

    private func toggleFavorite() {
        article.isFavorite.toggle()
        try? context.save()
        CloudSync.shared.noteFavoritesChanged()
    }

    // MARK: Page

    /// Title and byline are part of the page, so they scroll with the article.
    private func page(_ body: String) -> String {
        var meta: [String] = []
        if let author = article.author, !author.isEmpty { meta.append(Self.escape(author)) }
        if let published = article.published {
            meta.append(Self.escape(published.formatted(date: .long, time: .shortened)))
        }
        let source: String = Self.escape(article.feed?.title ?? "")

        return """
        <header class="nf-head">
          <div class="nf-source">\(source)</div>
          <h1>\(Self.escape(article.title))</h1>
          <div class="nf-meta">\(meta.joined(separator: " · "))</div>
        </header>
        \(body)
        """
    }

    private static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    @ViewBuilder
    private var content: some View {
        if showingReader {
            if let html = readerHTML {
                HTMLContentView(html: page(html), baseURL: article.link)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading full article…")
                        .foregroundStyle(.secondary)
                }
            }
        } else if let html = article.contentHTML, !html.isEmpty {
            HTMLContentView(html: page(html), baseURL: article.feed?.siteURL)
        } else if let summary = article.summary, !summary.isEmpty {
            // Many feeds only publish a summary — render it as HTML too,
            // since it's frequently markup rather than plain text.
            HTMLContentView(html: page(summary), baseURL: article.feed?.siteURL)
        } else {
            HTMLContentView(html: page("<p class=\"nf-empty\">This feed did not include article content.</p>"),
                            baseURL: article.feed?.siteURL)
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 14) {
            if article.link != nil {
                Button {
                    toggleReader()
                } label: {
                    Label(showingReader ? "Feed View" : "Reader View",
                          systemImage: showingReader ? "list.bullet.rectangle" : "doc.plaintext")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .help(showingReader ? "Show the content from the feed" : "Load the full article and show it without clutter")

                if let link = article.link {
                    Link(destination: link) {
                        Label("Open Original", systemImage: "safari")
                    }
                    .buttonStyle(.borderless)
                }
            }

            Button {
                toggleSpeech()
            } label: {
                Label(speaker.state == .idle ? "Read Aloud" : "Stop Reading",
                      systemImage: speaker.state == .idle ? "speaker.wave.2" : "stop.fill")
            }
            .buttonStyle(.borderless)
            .help(speaker.state == .idle ? "Read the article aloud" : "Stop reading aloud")

            if isSavedOffline {
                Label("Saved offline", systemImage: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let readerError {
                Label(readerError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    // MARK: Reader

    private func prepare() async {
        readerHTML    = nil
        readerError   = nil
        isLoading     = false
        isSavedOffline = ReaderStore.exists(article.id)

        // The feed can decide how its articles open; saved pages have no feed content at all.
        var mode: FeedViewMode = article.feed.map { (feed: Feed) -> FeedViewMode in FeedViewMode.mode(for: feed.id) } ?? .standard
        if article.feed?.isSavedPages == true { mode = .reader }

        switch mode {
            case .reader:
                showingReader = article.link != nil
            case .feedContent:
                showingReader = false
            case .standard:
                // Use the Reader View when the user always wants it, or when a full
                // offline copy already exists (it is instant and shows more than the feed).
                showingReader = article.link != nil && (alwaysReader || isSavedOffline)
        }
        if showingReader {
            await loadReader()
        }
    }

    /// The HTML that is on screen, as the source of the spoken text.
    private var shownHTML: String {
        if showingReader { return readerHTML ?? "" }
        if let content = article.contentHTML, !content.isEmpty { return content }
        return article.summary ?? ""
    }

    private func toggleSpeech() {
        if speaker.state == .idle {
            speaker.speak(ArticleSpeech.text(title: article.title, html: shownHTML))
        } else {
            speaker.stop()
        }
    }

    private func toggleReader() {
        if showingReader {
            showingReader = false
        } else {
            showingReader = true
            readerError   = nil
            if readerHTML == nil {
                Task { await loadReader() }
            }
        }
    }

    private func loadReader() async {
        guard let link = article.link else { return }
        let id: UUID = article.id

        if let cached = ReaderStore.load(id) {
            readerHTML     = cached
            isSavedOffline = true
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let html: String = try await ReaderService.shared.readerHTML(articleID: id, link: link)
            // The user may have selected another article while this was loading.
            guard id == article.id else { return }
            readerHTML     = html
            isSavedOffline = ReaderStore.exists(id)
        } catch {
            guard id == article.id else { return }
            // Fall back to the feed's own content and say why.
            showingReader = false
            readerError   = error.localizedDescription
        }
    }
}
