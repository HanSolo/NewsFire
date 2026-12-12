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
    @State private var httpsMessage: String?
    @State private var checkingHTTPS: Bool = false
    @State private var viewMode: FeedViewMode = .standard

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
                if let issue = SyncIssues.shared.issues[feed.id] {
                    Section("Problem") {
                        Label(issue.message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Failed \(issue.failures) time\(issue.failures == 1 ? "" : "s") in a row, since \(issue.since.formatted(date: .abbreviated, time: .shortened)).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Try Again") {
                            Task { await SyncManager.shared.sync(feed: feed, context: context) }
                        }
                    }
                }

                if feed.feedURL.scheme?.lowercased() == "http" || httpsMessage != nil {
                    Section("Address") {
                        if feed.feedURL.scheme?.lowercased() == "http" {
                            Label("This feed uses an unencrypted http address. macOS blocks these, so the feed can't be updated.", systemImage: "exclamationmark.circle")
                                .foregroundStyle(.yellow)
                            HStack {
                                Button("Try the https Address") { Task { await switchToHTTPS() } }
                                    .disabled(checkingHTTPS)
                                if checkingHTTPS { ProgressView().controlSize(.small) }
                            }
                        }
                        if let httpsMessage {
                            Text(httpsMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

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

                Section("Reading") {
                    Picker("Open articles in", selection: $viewMode) {
                        ForEach(FeedViewMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .onChange(of: viewMode) { _, newMode in
                        FeedViewMode.set(newMode, for: feed.id)
                    }
                    Text("Reader View downloads the full article from the website. It helps with feeds that only send a short teaser.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
        .onAppear { viewMode = FeedViewMode.mode(for: feed.id) }
    }

    /// Checks that the same address works over https and, if so, switches the feed to it.
    private func switchToHTTPS() async {
        guard var components = URLComponents(url: feed.feedURL, resolvingAgainstBaseURL: false) else { return }
        components.scheme = "https"
        if components.port == 80 { components.port = nil }
        guard let secure = components.url else { return }

        checkingHTTPS = true
        httpsMessage  = nil
        defer { checkingHTTPS = false }

        do {
            _ = try await FeedService.fetch(url: secure)
            feed.feedURL = secure
            try? context.save()
            httpsMessage = "Done: the feed now uses the https address."
            await SyncManager.shared.sync(feed: feed, context: context)
        } catch {
            httpsMessage = "The server doesn't answer on https (\(SyncIssues.describe(error))). The address may be outdated: remove the feed, or subscribe to its current address."
        }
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
