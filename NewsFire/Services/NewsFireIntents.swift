//
//  NewsFireIntents.swift
//  NewsFire
//
//  Shortcuts / Siri / Spotlight actions.
//

import AppIntents
import Foundation
import SwiftData

struct AddFeedIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "Add Feed"
    nonisolated static let description: IntentDescription = IntentDescription("Subscribe to an RSS, Atom or JSON feed in NewsFire.")
    nonisolated static let openAppWhenRun: Bool = true

    @Parameter(title: "Feed URL")
    var url: URL

    @MainActor
    func perform() async throws -> some IntentResult {
        let address: String = url.absoluteString
        // Let the window come up first, then open the Add Feed sheet with the address filled in.
        try? await Task.sleep(nanoseconds: 800_000_000)
        NotificationCenter.default.post(name: .addFeedRequested, object: nil, userInfo: ["url": address])
        return .result()
    }
}

struct UnreadCountIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "Get Unread Count"
    nonisolated static let description: IntentDescription = IntentDescription("Returns how many articles are unread in NewsFire.")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        var count: Int = 0
        if let container = AppContainer.main {
            let descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(predicate: #Predicate { !$0.isRead })
            count = (try? container.mainContext.fetchCount(descriptor)) ?? 0
        }
        return .result(value: count, dialog: "You have \(count) unread articles.")
    }
}

struct RefreshFeedsIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "Refresh All Feeds"
    nonisolated static let description: IntentDescription = IntentDescription("Checks all feeds for new articles.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let container = AppContainer.main else {
            return .result(dialog: "NewsFire is not ready yet.")
        }
        let context: ModelContext = container.mainContext
        let feeds: [Feed] = (try? context.fetch(FetchDescriptor<Feed>())) ?? []
        await SyncManager.shared.syncAll(feeds: feeds, context: context)
        return .result(dialog: "Refreshed \(feeds.count) feeds.")
    }
}

struct NewsFireShortcuts: AppShortcutsProvider {
    nonisolated static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: UnreadCountIntent(),
            phrases: ["How many unread articles in \(.applicationName)",
                      "Unread count in \(.applicationName)"],
            shortTitle: "Unread Count",
            systemImageName: "newspaper")

        AppShortcut(
            intent: RefreshFeedsIntent(),
            phrases: ["Refresh \(.applicationName)",
                      "Check for new articles in \(.applicationName)"],
            shortTitle: "Refresh Feeds",
            systemImageName: "arrow.clockwise")
    }
}
