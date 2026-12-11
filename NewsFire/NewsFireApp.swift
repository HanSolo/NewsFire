//
//  NewsFireApp.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import SwiftUI
import SwiftData
import AppKit

@main
struct NewsFireApp: App {
    let container: ModelContainer

    @AppStorage("showMenuBarExtra") private var showMenuBarExtra: Bool = false

    init() {
        do {
            container = try Storage.makeContainer()
        } catch {
            container = Storage.makeFallbackContainer()
        }
        AppContainer.main = container

        // The notification permission is requested later, when the user first turns on
        // notifications for a feed (see FeedSettingsView). Touching the shared instance
        // here installs its delegate.
        _ = NotificationManager.shared
        _ = NetworkMonitor.shared

        // Version 2 of the parser reads pictures and video pages. Forget the "not modified" markers
        // once, so every feed is downloaded in full again and fills in what older articles lack.
        if UserDefaults.standard.integer(forKey: "feedParserVersion") < 2 {
            FeedValidators.reset()
            UserDefaults.standard.set(2, forKey: "feedParserVersion")
        }

        let context = container.mainContext
        NotificationManager.shared.modelContext = context
        Task { @MainActor in
            SyncManager.shared.publishSnapshot(context: context)
            Self.removeOrphanedOfflineCopies(context: context)
        }
    }


    var body: some Scene {
        WindowGroup(id: "main") {
            ContentView()
                .frame(minWidth: 900, minHeight: 560)
                // Safety net: recount the Dock badge and widget data whenever the app comes to the front.
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    SyncManager.shared.publishSnapshot(context: container.mainContext)
                }
                // feed://example.com/rss and feeds:// links open the Add Feed sheet.
                .onOpenURL { url in
                    let scheme = url.scheme?.lowercased() ?? ""

                    // newsfire://article/<id> comes from the widget and opens that article.
                    if scheme == "newsfire" {
                        if url.host == "article", let id = url.pathComponents.dropFirst().first {
                            Task {
                                try? await Task.sleep(for: .milliseconds(300))
                                NotificationCenter.default.post(name: .openArticleRequested, object: nil, userInfo: ["articleID": id])
                            }
                        }
                        return
                    }

                    // Only feed links are feed addresses. Plain http(s) links (older widget
                    // versions sent article addresses this way) must not open "Add Feed".
                    guard scheme != "http", scheme != "https" else { return }
                    guard let address = FeedURL.normalized(from: url) else { return }
                    FeedURL.pending = address
                    NotificationCenter.default.post(name: .addFeedRequested, object: nil, userInfo: ["url": address])
                }
        }
        .modelContainer(container)
        // One window; further feed:// links reuse it instead of opening new ones.
        .handlesExternalEvents(matching: ["*"])
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Feed…") {
                    NotificationCenter.default.post(name: .addFeedRequested, object: nil)
                }
                    .keyboardShortcut("n", modifiers: .command)
            }
            DigestCommands()
        }

        WindowGroup("Digest", id: "digest", for: DigestScope.self) { $scope in
            DigestView(scope: scope ?? .all)
                .modelContainer(container)
        }
        .modelContainer(container)
        .defaultSize(width: 640, height: 640)

        Settings {
            SettingsView()
        }
        .modelContainer(container)

        MenuBarExtra("NewsFire", image: "MenuBarIcon", isInserted: $showMenuBarExtra) {
            MenuBarContentView()
                .modelContainer(container)
        }
        .modelContainer(container)
    }

    /// Offline copies of articles that were deleted (unsubscribed feeds, pruning) are removed at launch.
    @MainActor
    private static func removeOrphanedOfflineCopies(context: ModelContext) {
        var descriptor = FetchDescriptor<Article>()
        descriptor.propertiesToFetch = [\Article.id]
        guard let articles = try? context.fetch(descriptor) else { return }
        let ids = Set(articles.map(\.id))
        Task.detached {
            ReaderStore.removeOrphans(keeping: ids)
        }
    }
}
