//
//  AddFeedView.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftUI
import SwiftData

struct AddFeedView: View {
    /// Pre-fills the address, e.g. from a feed:// link.
    var initialURL: String?

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss)      private var dismiss
    
    @FocusState private var fieldFocused       : Bool
    @State      private var urlString          : String           = ""
    @State      private var isAdding           : Bool             = false
    @State      private var errorMessage       : String?
    @State      private var websiteText        : String           = ""
    @State      private var showingDiscovery   : Bool             = false
    @State      private var isDiscovering      : Bool             = false
    @State      private var discoveryError     : String?
    @State      private var discoveredFeeds    : [DiscoveredFeed] = []
    @State      private var selectedDiscovered : Set<UUID>        = []
    @State      private var discoveryTask       : Task<Void, Never>?
    

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Add a Feed")
                .font(.title2.bold())

            Text("Enter the URL of an RSS, Atom or JSON feed.")
                .font(.callout)
                .foregroundStyle(.secondary)

            TextField("https://example.com/feed.xml", text: $urlString)
                .textFieldStyle(.roundedBorder)
                .focused($fieldFocused)
                .onSubmit(add)

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Discover…") {
                    websiteText      = urlString
                    showingDiscovery = true
                }
                Button("Add") { add() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(urlString.isEmpty)
            }
        }
        .padding(24)
        .frame(width: 440)
        .onAppear {
            if let initialURL, urlString.isEmpty {
                urlString = initialURL
            }
            fieldFocused = true
        }
        .sheet(isPresented: $showingDiscovery) {
            discoverySheet
        }
    }

    private func add() {
        errorMessage = nil

        guard let url = normalizedURL() else {
            errorMessage = "Enter a valid http or https URL."
            return
        }

        isAdding = true
        Task {
            do {
                let parsed: ParsedFeed = try await FeedService.fetch(url: url)
                let feed: Feed = Feed(title: parsed.title, feedURL: url, siteURL: parsed.siteURL)
                context.insert(feed)
                try context.save()

                // Monitoring is started by ContentView once the feed list changes.
                await SyncManager.shared.sync(feed: feed, context: context)
                SyncManager.shared.publishSnapshot(context: context)

                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isAdding = false
        }
    }

    private func normalizedURL() -> URL? {
        let trimmed: String = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        // Accepts feed:// and feeds:// addresses as well and turns them into https.
        guard let raw     = URL(string: trimmed),
              let address = FeedURL.normalized(from: raw),
              let url     = URL(string: address),
              let scheme  = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return nil }
        return url
    }
    
    // MARK: Discovery sheet
    private var discoverySheet: some View {
        VStack(spacing: 16) {
            Text("Find Feeds on a Website")
                .font(.headline)

            Text("Enter a website address. NewsFire will look for feed links advertised on the page, or try common feed locations.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            TextField("https://example.com", text: $websiteText)
                .textFieldStyle(.roundedBorder)
                .onSubmit { runDiscovery() }

            if isDiscovering {
                ProgressView("Looking for feeds…")
            }

            if let discoveryError {
                Text(discoveryError)
                    .font(.callout)
                    .foregroundStyle(.red)
            }

            if !discoveredFeeds.isEmpty {
                List {
                    ForEach(discoveredFeeds) { feed in
                        HStack {
                            Toggle("", isOn: Binding(
                                get: { selectedDiscovered.contains(feed.id) },
                                set: { on in
                                    if on {
                                        selectedDiscovered.insert(feed.id)
                                    } else {
                                        selectedDiscovered.remove(feed.id)
                                    }
                                }))
                                .labelsHidden()
                            VStack(alignment: .leading) {
                                Text(feed.title)
                                    .lineLimit(1)
                                Text(feed.feedURL.absoluteString)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(feed.feedType.uppercased())
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
                .frame(minHeight: 200)

                Button("Add \(selectedDiscovered.count) Feed\(selectedDiscovered.count == 1 ? "" : "s")") {
                    addDiscovered()
                }
                .disabled(selectedDiscovered.isEmpty)
            }

            HStack {
                Button("Close") {
                    discoveryTask?.cancel()
                    isDiscovering    = false
                    showingDiscovery = false
                }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                if !isDiscovering {
                    Button("Find Feeds") { runDiscovery() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(websiteText.isEmpty)
                }
            }
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 380)
    }

    // MARK: Discovery actions
    private func runDiscovery() {
        guard let url = URL(string: websiteText.trimmingCharacters(in: .whitespaces)),
              url.scheme == "http" || url.scheme == "https" else {
            discoveryError = FeedDiscoveryError.badURL.errorDescription
            return
        }

        isDiscovering      = true
        discoveryError     = nil
        discoveredFeeds    = []
        selectedDiscovered = []

        discoveryTask?.cancel()
        discoveryTask = Task {
            do {
                let results: [DiscoveredFeed] = try await FeedDiscovery.discover(from: url)
                guard !Task.isCancelled else { return }
                discoveredFeeds = results
                // Pre-select everything found.
                selectedDiscovered = Set(results.map(\.id))
                isDiscovering      = false
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                discoveryError = (error as? FeedDiscoveryError)?.errorDescription ?? error.localizedDescription
                isDiscovering  = false
            }
        }
    }

    private func addDiscovered() {
        for feed in discoveredFeeds
        where selectedDiscovered.contains(feed.id) {
            // The advertised title is often generic ("RSS"); use the URL as a
            // placeholder so the first sync replaces it with the real feed title.
            let newFeed: Feed = Feed(title: feed.feedURL.absoluteString, feedURL: feed.feedURL)
            context.insert(newFeed)
        }
        try? context.save()
        SyncManager.shared.publishSnapshot(context: context)

        // Hand the discovery sheet's result back to the main add flow:
        // simplest is to close both sheets and let monitoring restart
        // pick up the new feeds.
        showingDiscovery = false
        dismiss()
    }
}

