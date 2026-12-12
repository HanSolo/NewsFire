//
//  FeedDiagnosticsView.swift
//  NewsFire
//
//  Which feeds are slow or failing: the time of the last update in this session, the result and the reason.
//

import SwiftUI

struct FeedDiagnosticsView: View {
    @Environment(\.dismiss) private var dismiss

    let feeds: [Feed]

    private var rows: [Feed] {
        let regular: [Feed] = feeds.filter { !$0.isSavedPages }
        return regular.sorted { (a: Feed, b: Feed) -> Bool in
            let first: Double  = SyncStats.shared.entries[a.id]?.seconds ?? -1
            let second: Double = SyncStats.shared.entries[b.id]?.seconds ?? -1
            return first > second
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Feed Diagnostics")
                .font(.title3.weight(.semibold))
            Text("Slowest first. Times are from the updates in this session; a feed that has not been updated yet shows a dash.")
                .font(.caption)
                .foregroundStyle(.secondary)

            List(rows) { feed in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Image(systemName: icon(for: feed))
                        .foregroundStyle(color(for: feed))
                        .frame(width: 18)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feed.title).lineLimit(1)
                        Text(detail(for: feed))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    Text(duration(for: feed))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .frame(minHeight: 320)

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 560, height: 500)
    }

    private func duration(for feed: Feed) -> String {
        guard let entry = SyncStats.shared.entries[feed.id] else { return "–" }
        return entry.seconds < 10 ? String(format: "%.1f s", entry.seconds) : String(format: "%.0f s", entry.seconds)
    }

    private func icon(for feed: Feed) -> String {
        if SyncIssues.shared.issues[feed.id] != nil { return "exclamationmark.triangle.fill" }
        if feed.feedURL.scheme == "http"            { return "exclamationmark.circle" }
        if let entry = SyncStats.shared.entries[feed.id], entry.seconds >= 10 { return "tortoise.fill" }
        return "checkmark.circle"
    }

    private func color(for feed: Feed) -> Color {
        if SyncIssues.shared.issues[feed.id] != nil { return .orange }
        if feed.feedURL.scheme == "http"            { return .yellow }
        if let entry = SyncStats.shared.entries[feed.id], entry.seconds >= 10 { return .yellow }
        return .green
    }

    private func detail(for feed: Feed) -> String {
        if let issue = SyncIssues.shared.issues[feed.id] {
            return "\(issue.message) Failed \(issue.failures) times in a row."
        }
        if feed.feedURL.scheme == "http" {
            return "Plain http address; macOS may block it. Open the feed's settings to try https."
        }
        if let entry = SyncStats.shared.entries[feed.id], entry.seconds >= 10 {
            return "Slow: the server took a long time to answer."
        }
        if let last = feed.lastSync {
            return "Last update " + last.formatted(date: .abbreviated, time: .shortened)
        }
        return "Not updated yet."
    }
}
