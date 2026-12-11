//
//  StaleFeedsView.swift
//  NewsFire
//
//  Offers to remove feeds that have not worked for three days or more.
//

import SwiftUI
import SwiftData

struct StaleFeedsView: View {
    @Environment(\.dismiss) private var dismiss

    let feeds    : [Feed]
    let onRemove : ([Feed]) -> Void

    @State private var selected: Set<UUID>

    init(feeds: [Feed], onRemove: @escaping ([Feed]) -> Void) {
        self.feeds    = feeds
        self.onRemove = onRemove
        _selected = State(initialValue: Set(feeds.map { (feed: Feed) -> UUID in feed.id }))
    }

    private var chosen: [Feed] {
        feeds.filter { (feed: Feed) -> Bool in selected.contains(feed.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Feeds that stopped working")
                .font(.title3.weight(.semibold))

            Text("These feeds have not been updated for at least three days. Remove the ones you don't need. Removing a feed also deletes its saved articles, favorites included.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            List(feeds) { feed in
                Toggle(isOn: Binding(
                    get: { selected.contains(feed.id) },
                    set: { (isOn: Bool) in
                        if isOn { selected.insert(feed.id) } else { selected.remove(feed.id) }
                    })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feed.title)
                        if let issue = SyncIssues.shared.issues[feed.id] {
                            Text(issue.message)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text("Failing since \(issue.since.formatted(date: .abbreviated, time: .omitted))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            .frame(minHeight: 160)

            HStack {
                Button("Keep for Now") {
                    SyncIssues.shared.snooze(feedIDs: feeds.map { (feed: Feed) -> UUID in feed.id })
                    dismiss()
                }
                .help("Ask again in two weeks")

                Spacer()

                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Remove \(chosen.count) Feed\(chosen.count == 1 ? "" : "s")", role: .destructive) {
                    onRemove(chosen)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(chosen.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
