//
//  MenuBarContentView.swift
//  NewsFire
//

import SwiftUI
import SwiftData
import AppKit

/// Content of the optional menu bar item: the newest unread headlines.
struct MenuBarContentView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow)   private var openWindow

    @Query(MenuBarContentView.latestUnread) private var articles: [Article]

    private static var latestUnread: FetchDescriptor<Article> {
        var descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(
            predicate: #Predicate { !$0.isRead },
            sortBy: [SortDescriptor(\Article.published, order: .reverse)])
        descriptor.fetchLimit = 10
        return descriptor
    }

    var body: some View {
        if articles.isEmpty {
            Text("All caught up")
        } else {
            ForEach(articles) { article in
                Button(String(article.title.prefix(70))) {
                    open(article)
                }
            }
        }

        Divider()

        Button("Open NewsFire") {
            showMainWindow()
        }
        Button("Today's Digest") {
            NSApplication.shared.activate(ignoringOtherApps: true)
            openWindow(id: "digest", value: DigestScope.all)
        }
        Button("Refresh All") {
            Task {
                let feeds: [Feed] = (try? context.fetch(FetchDescriptor<Feed>())) ?? []
                await SyncManager.shared.syncAll(feeds: feeds, context: context)
            }
        }
        Divider()
        Button("Quit NewsFire") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    private func showMainWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if !NSApplication.shared.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) {
            openWindow(id: "main")
        }
    }

    private func open(_ article: Article) {
        showMainWindow()
        let id: String = article.id.uuidString
        // Give a freshly opened window a moment to set up before it is told what to show.
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            NotificationCenter.default.post(name: .openArticleRequested, object: nil, userInfo: ["articleID": id])
        }
    }
}
