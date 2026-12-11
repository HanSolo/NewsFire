//
//  FeedSettingsView.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftUI
import SwiftData
import AppKit
import UserNotifications

struct FeedSettingsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Bindable var feed: Feed
    @State private var notificationStatus: UNAuthorizationStatus?

    private let soundChoices: [(label: String, value: String?)] = [
        ("Default", nil),
        ("Silent", ""),
        ("Glass", "Glass"),
        ("Ping", "Ping"),
        ("Hero", "Hero")
    ]

    
    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Feed") {
                    TextField("Title", text: $feed.title)
                    LabeledContent("Feed URL", value: feed.feedURL.absoluteString)
                        .textSelection(.enabled)
                    if let site = feed.siteURL {
                        LabeledContent("Website", value: site.absoluteString)
                    }
                }

                Section("Notifications") {
                    Toggle("Notify on new articles",
                           isOn: $feed.notificationsEnabled)
                        .task {
                            notificationStatus = await NotificationManager.shared.authorizationStatus()
                        }
                        .onChange(of: feed.notificationsEnabled) { _, enabled in
                            guard enabled else { return }
                            // macOS asks for permission the first time only.
                            Task { notificationStatus = await NotificationManager.shared.requestPermissionIfNeeded() }
                        }

                    if feed.notificationsEnabled, notificationStatus == .denied {
                        Text("Notifications for NewsFire are turned off in System Settings, so none will appear.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Open Notification Settings…") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }

                    if feed.notificationsEnabled {
                        Picker("Sound", selection: $feed.notificationSound) {
                            ForEach(soundChoices, id: \.label) { choice in
                                Text(choice.label).tag(choice.value)
                            }
                        }
                    }
                }

                Section("Offline reading") {
                    Toggle("Download full articles", isOn: Binding(
                        get: { OfflineFeeds.isEnabled(feed.id) },
                        set: { enabled in
                            OfflineFeeds.set(enabled, for: feed.id)
                            if enabled {
                                OfflineArchiver.shared.enqueue(articles: feed.articles)
                            }
                        }))
                    Text("New articles are downloaded in full, with images, so you can read them without a connection.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Section("Refresh") {
                    Picker("Interval", selection: $feed.refreshInterval) {
                        Text("5 minutes").tag(300.0)
                        Text("15 minutes").tag(900.0)
                        Text("30 minutes").tag(1800.0)
                        Text("1 hour").tag(3600.0)
                        Text("6 hours").tag(21600.0)
                    }

                    if let last = feed.lastSync {
                        LabeledContent("Last synced", value: last.formatted(date: .omitted, time: .shortened))
                    } else {
                        LabeledContent("Last synced", value: "Never")
                    }

                    LabeledContent("Articles", value: "\(feed.articles.count)")
                }
            }
            .formStyle(.grouped)

            Divider()

            HStack {
                Button("Delete Feed", role: .destructive) {
                    deleteFeed()
                }
                Spacer()
                Button("Done") {
                    try? context.save()
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding()
        }
        .frame(minWidth: 460, minHeight: 420)
    }

    private func deleteFeed() {
        SyncManager.shared.stopMonitoring(feedID: feed.id)
        for article in feed.articles {
            ReaderStore.remove(article.id)
            context.delete(article)
        }
        OfflineFeeds.set(false, for: feed.id)
        context.delete(feed)
        try? context.save()
        SyncManager.shared.publishSnapshot(context: context)
        dismiss()
    }
}
