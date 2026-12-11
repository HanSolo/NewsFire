//
//  TopicEditorView.swift
//  NewsFire
//

import SwiftUI
import UserNotifications
import AppKit

struct TopicEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var topic: FollowedTopic
    @State private var notificationStatus: UNAuthorizationStatus?

    let feeds    : [Feed]
    let isNew    : Bool
    let onSave   : (FollowedTopic) -> Void

    init(topic: FollowedTopic, feeds: [Feed], isNew: Bool, onSave: @escaping (FollowedTopic) -> Void) {
        var start: FollowedTopic = topic
        // A feed that no longer exists means "all feeds".
        if let feedID = start.feedID, !feeds.contains(where: { $0.id == feedID }) { start.feedID = nil }
        _topic = State(initialValue: start)
        self.feeds  = feeds
        self.isNew  = isNew
        self.onSave = onSave
    }

    private var isValid: Bool {
        !topic.name.trimmingCharacters(in: .whitespaces).isEmpty && !topic.termList.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "Follow a Topic" : "Edit Topic")
                .font(.title3.weight(.semibold))

            Form {
                TextField("Name", text: $topic.name)

                TextField("Words", text: $topic.terms, axis: .vertical)
                    .lineLimit(2...4)
                Text("Separate words or phrases with commas. A word matches the start of words in titles and summaries, so “Apple” also finds “Apple’s”. Words under four letters must match exactly.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("Match", selection: $topic.matchAll) {
                    Text("Any of the words").tag(false)
                    Text("All of the words").tag(true)
                }

                Picker("Feeds", selection: $topic.feedID) {
                    Text("All feeds").tag(Optional<UUID>.none)
                    ForEach(feeds) { feed in
                        Text(feed.title).tag(Optional<UUID>.some(feed.id))
                    }
                }

                Toggle("Notify me about new articles", isOn: Binding(
                    get: { topic.notify },
                    set: { newValue in
                        topic.notify = newValue
                        if newValue {
                            Task { notificationStatus = await NotificationManager.shared.requestPermissionIfNeeded() }
                        }
                    }))

                if topic.notify, notificationStatus == .denied {
                    Text("Notifications are turned off for NewsFire in System Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Open Notification Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(topic)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 480)
        .task {
            notificationStatus = await NotificationManager.shared.authorizationStatus()
        }
    }
}
