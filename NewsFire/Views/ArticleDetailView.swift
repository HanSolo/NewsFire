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

    @AppStorage("alwaysReader") private var alwaysReader : Bool    = false

    @State private var showingReader : Bool    = false
    @State private var readerHTML    : String?
    @State private var isLoading     : Bool    = false
    @State private var readerError   : String?
    @State private var isSavedOffline: Bool    = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 12)

            Divider()

            content

            Divider()

            footer
                .padding(.horizontal, 28)
                .padding(.vertical, 10)
        }
        .frame(minWidth: 420, minHeight: 300)
        // Runs again for every newly selected article.
        .task(id: article.id) {
            await prepare()
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(article.title)
                .font(.largeTitle.bold())
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                if let author = article.author, !author.isEmpty {
                    Text(author)
                }
                if let published = article.published {
                    Text(published,
                         format: Date.FormatStyle(date: .abbreviated, time: .omitted))
                    Text(published,
                         format: Date.FormatStyle(time: .shortened))
                }
                if let feedTitle = article.feed?.title {
                    Text(feedTitle)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private var content: some View {
        if showingReader {
            if let html = readerHTML {
                HTMLContentView(html: html, baseURL: article.link)
            } else {
                VStack(spacing: 12) {
                    ProgressView()
                    Text("Loading full article…")
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if let html = article.contentHTML, !html.isEmpty {
            HTMLContentView(html: html, baseURL: article.feed?.siteURL)
        } else if let summary = article.summary, !summary.isEmpty {
            // Many feeds only publish a summary — render it as HTML too,
            // since it's frequently markup rather than plain text.
            HTMLContentView(html: summary, baseURL: article.feed?.siteURL)
                .frame(minHeight: 80)
        } else {
            Text("This feed did not include article content.")
                .foregroundStyle(.secondary)
                .padding(28)
        }
    }

    @ViewBuilder
    private var footer: some View {
        HStack(spacing: 12) {
            if article.link != nil {
                Button {
                    toggleReader()
                } label: {
                    Label(showingReader ? "Feed View" : "Reader View",
                          systemImage: showingReader ? "list.bullet.rectangle" : "doc.plaintext")
                }
                .buttonStyle(.bordered)
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .help(showingReader ? "Show the content from the feed" : "Load the full article and show it without clutter")

                if let link = article.link {
                    Link(destination: link) {
                        Label("Open Original Article", systemImage: "safari")
                    }
                    .buttonStyle(.bordered)
                }
            }

            if isSavedOffline {
                Label("Saved offline", systemImage: "arrow.down.circle.fill")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let readerError {
                Label(readerError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            Spacer()
        }
    }

    // MARK: Reader

    private func prepare() async {
        readerHTML    = nil
        readerError   = nil
        isLoading     = false
        isSavedOffline = ReaderStore.exists(article.id)

        // Use the Reader View when the user always wants it, or when a full
        // offline copy already exists (it is instant and shows more than the feed).
        showingReader = article.link != nil && (alwaysReader || isSavedOffline)
        if showingReader {
            await loadReader()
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
        let id = article.id

        if let cached = ReaderStore.load(id) {
            readerHTML     = cached
            isSavedOffline = true
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let html = try await ReaderService.shared.readerHTML(articleID: id, link: link)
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
