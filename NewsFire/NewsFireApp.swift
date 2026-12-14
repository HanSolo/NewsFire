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
            AppContainer.isFallback = true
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

        let context: ModelContext = container.mainContext
        NotificationManager.shared.modelContext = context
        Task { @MainActor in
            SyncManager.shared.publishSnapshot(context: context)
            OfflineLimit.enforce(context: context)
            OfflineArchiver.shared.onIdle = { OfflineLimit.enforce(context: context) }

            CloudSync.shared.startIfEnabled(context: context)

            // Started as a Login Item the app may have no window, so nothing else would update the feeds.
            // Start the background updates here; the window asks for the same and finds them running.
            let feeds: [Feed] = (try? context.fetch(FetchDescriptor<Feed>())) ?? []
            SyncManager.shared.reconcile(feeds: feeds, context: context)

            // The Dock badge set during launch can be lost, so set it again once the app is running.
            try? await Task.sleep(for: .seconds(2))
            SyncManager.shared.publishSnapshot(context: context)
        }

        // After a start without network, the first updates wait for the connection; catch up when it returns.
        Task { @MainActor in
            for await _ in NotificationCenter.default.notifications(named: .networkReconnected) {
                let feeds: [Feed] = (try? context.fetch(FetchDescriptor<Feed>())) ?? []
                await SyncManager.shared.syncAll(feeds: feeds, context: context)
            }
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
                    let scheme: String = url.scheme?.lowercased() ?? ""

                    // newsfire://article/<id> comes from the widget and opens that article.
                    if scheme == "newsfire" {
                        if url.host == "article", let id = url.pathComponents.dropFirst().first {
                            Task {
                                try? await Task.sleep(for: .milliseconds(300))
                                NotificationCenter.default.post(name: .openArticleRequested, object: nil, userInfo: ["articleID": id])
                            }
                        }

                        // newsfire://show/<kind>[/<id>] comes from the widgets and opens a list.
                        if url.host == "show" {
                            let parts: [String] = url.pathComponents.filter { (part: String) -> Bool in part != "/" }
                            if let kind = parts.first {
                                var info: [String: String] = ["kind": kind]
                                if parts.count > 1 { info["id"] = parts[1] }
                                Task {
                                    try? await Task.sleep(for: .milliseconds(300))
                                    NotificationCenter.default.post(name: .showSelectionRequested, object: nil, userInfo: info)
                                }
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
                Button("Save Page…") {
                    NotificationCenter.default.post(name: .savePageRequested, object: nil)
                }
                    .keyboardShortcut("s", modifiers: [.command, .option])
            }
            DigestCommands()
            ReaderCommands()
            HelpCommands()
        }

        WindowGroup("Digest", id: "digest", for: DigestScope.self) { $scope in
            DigestView(scope: scope ?? .all)
                .modelContainer(container)
        }
        .modelContainer(container)
        .defaultSize(width: 640, height: 640)

        Window("Ask Your Feeds", id: "ask") {
            AskView()
                .modelContainer(container)
        }
        .modelContainer(container)
        .defaultSize(width: 620, height: 640)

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
}
