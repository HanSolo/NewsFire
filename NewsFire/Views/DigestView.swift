//
//  DigestView.swift
//  NewsFire
//
//  "What happened today": a briefing for all feeds, a group or a single feed.
//

import SwiftUI
import SwiftData
import AppKit

struct DigestView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow)   private var openWindow

    @Query(sort: \Folder.name) private var folders : [Folder]
    @Query(sort: \Feed.title)  private var feeds   : [Feed]

    @AppStorage("digestPeriod")       private var periodRaw : String = DigestPeriod.day.rawValue
    @AppStorage("speechEnabled")      private var speechEnabled : Bool = false

    @State private var scope : DigestScope
    @State private var model: DigestModel = DigestModel()
    @State private var speaker: DigestSpeaker = DigestSpeaker()

    /// Bumped whenever a setting changes, so the engine is looked up again while this window is open.
    @State private var settingsRevision: Int = 0

    init(scope: DigestScope) {
        _scope = State(initialValue: scope)
    }

    private var period: DigestPeriod {
        DigestPeriod(rawValue: periodRaw) ?? .day
    }

    /// The engine that will write the briefing, or nil if none is set up (quick digest).
    private var engine: DigestEngineChoice? {
        _ = settingsRevision
        return DigestSettings.engine()
    }

    private var scopeName: String {
        switch scope {
            case .all               : return "all feeds"
            case .folder(let id)    : return folders.first { $0.id == id }?.name ?? "this group"
            case .feed(let id)      : return feeds.first { $0.id == id }?.title ?? "this feed"
        }
    }

    private var headline: String {
        switch (scope, period) {
            case (.all, .day)           : return "What's the news today"
            case (.all, _)              : return "What's the news"
            case (_, .day)              : return "What happened in \(scopeName) today"
            default                     : return "What happened in \(scopeName)"
        }
    }

    /// Reload whenever one of these changes.
    private var reloadKey: String { "\(scope)|\(periodRaw)|\(engine.map { "\($0)" } ?? "none")" }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
                .padding([.horizontal, .top], 16)
                .padding(.bottom, 10)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(headline)
                        .font(.title2.bold())

                    if model.isWorking && model.result == nil {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(model.phase).foregroundStyle(.secondary)
                        }
                    }

                    if let result = model.result {
                        content(result)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
        .frame(minWidth: 480, minHeight: 420)
        .navigationTitle("Digest")
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            settingsRevision += 1
        }
        .task(id: reloadKey) {
            speaker.stop()
            await reload(force: false)
        }
        .onDisappear { speaker.stop() }
        .onChange(of: speechEnabled) { _, enabled in
            if !enabled { speaker.stop() }
        }
    }

    // MARK: Controls

    private var controls: some View {
        HStack {
            Picker("Scope", selection: $scope) {
                Text("All Feeds").tag(DigestScope.all)
                if !folders.isEmpty {
                    Divider()
                    ForEach(folders) { folder in
                        Label(folder.name, systemImage: "folder").tag(DigestScope.folder(folder.id))
                    }
                }
                if !feeds.isEmpty {
                    Divider()
                    ForEach(feeds) { feed in
                        Text(feed.title).tag(DigestScope.feed(feed.id))
                    }
                }
            }
            .labelsHidden()
            .frame(maxWidth: 240)

            Picker("Period", selection: $periodRaw) {
                ForEach(DigestPeriod.allCases) { period in
                    Text(period.label).tag(period.rawValue)
                }
            }
            .labelsHidden()
            .frame(maxWidth: 160)

            Spacer()

            if model.isWorking {
                ProgressView().controlSize(.small)
            }
            if speechEnabled {
                speechControls
            }
            Button {
                Task { await reload(force: true) }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(model.isWorking)
        }
    }

    // MARK: Speech

    private var spokenText: String {
        guard let result = model.result, !result.items.isEmpty else { return "" }
        return DigestSpeaker.spokenText(for: result)
    }

    @ViewBuilder
    private var speechControls: some View {
        switch speaker.state {
            case .idle:
                Button {
                    speaker.speak(spokenText)
                } label: {
                    Label("Read Aloud", systemImage: "speaker.wave.2")
                }
                .disabled(model.isWorking || spokenText.isEmpty)
                .help("Read this digest aloud")

            case .speaking, .paused:
                Button {
                    if speaker.state == .speaking { speaker.pause() } else { speaker.resume() }
                } label: {
                    Label(speaker.state == .speaking ? "Pause" : "Resume",
                          systemImage: speaker.state == .speaking ? "pause.fill" : "play.fill")
                }
                Button {
                    speaker.stop()
                } label: {
                    Label("Stop", systemImage: "stop.fill")
                }
        }
    }

    // MARK: Content

    @ViewBuilder
    private func content(_ result: DigestResult) -> some View {
        if model.isWorking {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.phase).foregroundStyle(.secondary)
            }
        }

        if result.items.isEmpty {
            Text("No articles in this period.")
                .foregroundStyle(.secondary)
        } else {
            if let summary = result.summary {
                VStack(alignment: .leading, spacing: 8) {
                    Text(summary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    Label(result.engine?.footnote ?? "Summarized with AI", systemImage: result.engine?.symbol ?? "sparkles")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                Label("Quick digest", systemImage: "list.bullet.rectangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                if engine == nil {
                    Text(aiHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let notice = result.notice {
                Label(notice, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !result.forYou.isEmpty {
                forYouSection(result)
            }

            if !result.stories.isEmpty {
                topStories(result)
            } else if !result.topics.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recurring topics").font(.headline)
                    FlowText(items: result.topics)
                }
            }

            sources(result)
        }
    }

    private func forYouSection(_ result: DigestResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("For you", systemImage: "star.circle").font(.headline)

            ForEach(result.forYou) { pick in
                VStack(alignment: .leading, spacing: 2) {
                    Button {
                        open(pick.item)
                    } label: {
                        Text(pick.item.title)
                            .font(.body.weight(.semibold))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.link)

                    Text("\(pick.item.feedTitle) · \(pick.reason)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func topStories(_ result: DigestResult) -> some View {
        let shown: [DigestStory] = Array(result.stories.prefix(10))

        return VStack(alignment: .leading, spacing: 12) {
            Text("Top stories").font(.headline)

            ForEach(shown) { story in
                VStack(alignment: .leading, spacing: 3) {
                    Button {
                        open(story.lead)
                    } label: {
                        Text(story.lead.title)
                            .font(.body.weight(.semibold))
                            .multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.link)

                    Text("\(story.items.count) articles · \(story.sourceCount) source\(story.sourceCount == 1 ? "" : "s")")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    ForEach(story.items.dropFirst().prefix(4)) { item in
                        Button {
                            open(item)
                        } label: {
                            Text("\(item.feedTitle): \(item.title)")
                                .font(.callout)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.link)
                        .foregroundStyle(.secondary)
                    }
                    if story.items.count > 5 {
                        Text("+\(story.items.count - 5) more")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var aiHint: String {
        _ = settingsRevision
        return DigestSettings.hint()
    }

    private func sources(_ result: DigestResult) -> some View {
        let grouped: [UUID: [DigestItem]] = Dictionary(grouping: result.items, by: \.feedID)
        let order: [UUID] = result.items.reduce(into: [UUID]()) { if !$0.contains($1.feedID) { $0.append($1.feedID) } }

        return VStack(alignment: .leading, spacing: 12) {
            Text("\(result.items.count) article\(result.items.count == 1 ? "" : "s")")
                .font(.headline)

            ForEach(order, id: \.self) { feedID in
                if let items = grouped[feedID] {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(items[0].feedTitle)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ForEach(items) { item in
                            Button {
                                open(item)
                            } label: {
                                Text(item.title)
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.link)
                        }
                    }
                }
            }
        }
    }

    // MARK: Actions

    private func reload(force: Bool) async {
        await model.load(scope: scope, period: period, scopeName: scopeName, engine: engine, context: context, force: force)
    }

    private func open(_ item: DigestItem) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if !NSApplication.shared.windows.contains(where: { $0.isVisible && $0.canBecomeMain && $0.title != "Digest" }) {
            openWindow(id: "main")
        }
        let id: String = item.id.uuidString
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            NotificationCenter.default.post(name: .openArticleRequested, object: nil, userInfo: ["articleID": id])
        }
    }
}

/// Topic chips that wrap onto several lines.
private struct FlowText: View {
    let items: [String]

    var body: some View {
        // A plain, wrapping text line is enough here and avoids a custom layout.
        Text(items.joined(separator: "  ·  "))
            .foregroundStyle(.secondary)
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Menu command

struct DigestCommands: Commands {
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("Today's Digest") {
                openWindow(id: "digest", value: DigestScope.all)
            }
            .keyboardShortcut("d", modifiers: [.command, .shift])

            Button("Ask Your Feeds…") {
                openWindow(id: "ask")
            }
            .keyboardShortcut("a", modifiers: [.command, .option])
        }
    }
}
