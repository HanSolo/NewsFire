//
//  SuggestedFeedsView.swift
//  NewsFire
//
//  Shown instead of "No Article Selected" while there are no subscriptions at all.
//  Nothing is added unless the user ticks it.
//

import SwiftUI
import SwiftData

struct SuggestedFeed: Identifiable, Hashable {
    let title  : String
    let detail : String
    let url    : URL

    var id: String { url.absoluteString }

    static let all: [SuggestedFeed] = [
        SuggestedFeed(title: "Apple Newsroom", detail: "Press releases and news from Apple", url: URL(string: "https://www.apple.com/newsroom/rss-feed.rss")!),
        SuggestedFeed(title: "9to5Mac",        detail: "Daily Apple news and rumors",        url: URL(string: "https://9to5mac.com/feed/")!)
    ]
}

struct SuggestedFeedsView: View {
    @Environment(\.modelContext) private var context

    @State private var selection    : Set<String> = []
    @State private var isAdding     : Bool        = false
    @State private var errorMessage : String?

    var body: some View {
        VStack(spacing: 18) {
            AppIconTile(size: 84)
                .shadow(color: .black.opacity(0.25), radius: 12, y: 6)

            VStack(spacing: 6) {
                Text("Welcome to NewsFire")
                    .font(.title2.bold())
                Text("Pick a few feeds to start with, or add your own with the + button in the toolbar.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(spacing: 0) {
                ForEach(Array(SuggestedFeed.all.enumerated()), id: \.element.id) { index, item in
                    if index > 0 { Divider() }
                    Toggle(isOn: binding(for: item)) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.title).font(.headline)
                            Text(item.detail)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Text(item.url.absoluteString)
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .toggleStyle(.checkbox)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
            .frame(maxWidth: 420)
            .disabled(isAdding)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            HStack(spacing: 10) {
                Button("Add Selected Feeds") { addSelected() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(selection.isEmpty || isAdding)
                if isAdding { ProgressView().controlSize(.small) }
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func binding(for item: SuggestedFeed) -> Binding<Bool> {
        Binding(
            get: { selection.contains(item.id) },
            set: { isOn in
                if isOn { selection.insert(item.id) } else { selection.remove(item.id) }
            }
        )
    }

    private func addSelected() {
        isAdding     = true
        errorMessage = nil

        Task {
            var failed: [String] = []
            for item in SuggestedFeed.all where selection.contains(item.id) {
                do {
                    let parsed: ParsedFeed = try await FeedService.fetch(url: item.url)
                    let feed: Feed = Feed(title: parsed.title, feedURL: item.url, siteURL: parsed.siteURL)
                    context.insert(feed)
                    try context.save()
                    // Monitoring is started by ContentView once the feed list changes.
                    await SyncManager.shared.sync(feed: feed, context: context)
                } catch {
                    failed.append(item.title)
                }
            }
            SyncManager.shared.publishSnapshot(context: context)
            isAdding = false

            // If at least one feed was added, this view is replaced by the article list.
            if !failed.isEmpty {
                errorMessage = "Couldn't load \(failed.joined(separator: " and ")). Check your connection and try again."
            }
        }
    }
}
