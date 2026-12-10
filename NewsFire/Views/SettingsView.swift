//
//  SettingsView.swift
//  NewsFire
//

import SwiftUI
import SwiftData

struct SettingsView: View {
    @Environment(\.modelContext) private var context

    @AppStorage("alwaysReader")     private var alwaysReader     : Bool   = false
    @AppStorage("showDockBadge")    private var showDockBadge    : Bool   = true
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra : Bool   = false
    @AppStorage("aiSummariesEnabled") private var aiSummariesEnabled : Bool = false
    @AppStorage("rowDisplay")       private var rowDisplayRaw    : String = RowDisplay.detailed.rawValue

    @State private var offlineBytes : Int64 = 0
    @State private var aiState      : AIStatus.State = AIStatus.state

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }

            RulesSettingsView()
                .tabItem { Label("Rules", systemImage: "line.3.horizontal.decrease.circle") }
        }
        .frame(width: 520, height: 460)
    }

    private var general: some View {
        Form {
            Section("Reading") {
                Toggle("Open articles in Reader View", isOn: $alwaysReader)
                Text("Reader View loads the full article from the website and shows it without ads and navigation. Articles you have opened this way are kept for offline reading.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("Article list", selection: $rowDisplayRaw) {
                    ForEach(RowDisplay.allCases) { display in
                        Text(display.label).tag(display.rawValue)
                    }
                }
            }

            Section("macOS") {
                Toggle("Show unread count on the Dock icon", isOn: $showDockBadge)
                    .onChange(of: showDockBadge) { _, _ in
                        SyncManager.shared.publishSnapshot(context: context)
                    }
                Toggle("Show NewsFire in the menu bar", isOn: $showMenuBarExtra)
            }

            Section("Summaries") {
                Toggle("Summarize news with Apple Intelligence", isOn: $aiSummariesEnabled)
                    .disabled(!aiState.isAvailableState)
                switch aiState {
                    case .available:
                        Text("Writes a short briefing for all feeds or a single group (right-click a group ▸ Summarize…). Runs entirely on your Mac; no article text leaves it.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .unavailable(let reason):
                        Text("\(reason) Digests still work as a list of recurring topics and headlines.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if AIStatus.isDownloading {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("Checking again every few seconds…")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if AIStatus.canOpenSystemSettings {
                            Button("Open Apple Intelligence Settings…") {
                                AIStatus.openSystemSettings()
                            }
                        }
                }
            }

            Section("Offline") {
                LabeledContent("Offline articles use",
                               value: ByteCountFormatter.string(fromByteCount: offlineBytes, countStyle: .file))
                Button("Remove All Offline Copies", role: .destructive) {
                    ReaderStore.removeAll()
                    offlineBytes = 0
                }
                .disabled(offlineBytes == 0)
                Text("Turn on offline reading per feed in the feed's settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task {
            offlineBytes = await Task.detached { ReaderStore.totalBytes() }.value
        }
        // Re-check availability while the window is open, so the section updates
        // by itself once the model has finished downloading.
        .task {
            while !Task.isCancelled {
                aiState = AIStatus.state
                try? await Task.sleep(for: .seconds(AIStatus.isDownloading ? 5 : 30))
            }
        }
    }
}
