//
//  SettingsView.swift
//  NewsFire
//

import SwiftUI
import SwiftData
import AVFoundation
import AppKit

struct SettingsView: View {
    @Environment(\.modelContext) private var context

    @AppStorage("alwaysReader")     private var alwaysReader     : Bool   = false
    @AppStorage("showDockBadge")    private var showDockBadge    : Bool   = true
    @AppStorage("showMenuBarExtra") private var showMenuBarExtra : Bool   = false
    @AppStorage("aiSummariesEnabled") private var aiSummariesEnabled : Bool = false
    @AppStorage("digestInterests")    private var digestInterests    : Bool = true
    @AppStorage("digestBackend")      private var digestBackend      : String = DigestBackend.apple.rawValue
    @AppStorage("rowDisplay")       private var rowDisplayRaw    : String = RowDisplay.detailed.rawValue
    @AppStorage(CloudSync.enabledKey) private var cloudEnabled   : Bool   = false
    @AppStorage("listTitleSize")    private var listTitleSize    : Double = 13
    @AppStorage("listTextSize")     private var listTextSize     : Double = 11
    @AppStorage(RetentionSettings.maxArticlesKey) private var maxArticles : Int = 500
    @AppStorage(RetentionSettings.readDaysKey)    private var readDays    : Int = 0
    @AppStorage("groupStories")     private var groupStories     : Bool   = false


    @AppStorage("speechEnabled")   private var speechEnabled   : Bool   = false
    @AppStorage("speechVoiceID")   private var speechVoiceID   : String = ""
    @AppStorage("speechRate")      private var speechRate      : Double = Double(AVSpeechUtteranceDefaultSpeechRate)

    @State private var offlineBytes : Int64 = 0
    @State private var pictureBytes : Int64 = 0
    @State private var databaseBytes: Int64 = 0
    @AppStorage("offlineLimitMB") private var offlineLimitMB: Int = 1024
    @State private var aiState      : AIStatus.State = AIStatus.state

    /// Says which kind of matching is active right now.
    @ViewBuilder
    private var storyMatchingStatus: some View {
        if aiSummariesEnabled, DigestSettings.missingStep() == nil {
            Label("Matching by meaning is on (the toolbar button shows sparkles).", systemImage: "sparkles")
                .font(.caption)
                .foregroundStyle(.green)
        } else if aiSummariesEnabled, let step = DigestSettings.missingStep() {
            Label("Matching by meaning isn't ready yet: \(step) Until then, only words are compared.", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.orange)
        } else {
            Label("Only words are compared. Turn on \"Write briefings with AI\" in Summaries below to match by meaning.", systemImage: "textformat.abc")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// Measures the three stores in the background.
    private func refreshSizes() {
        let store: URL = Storage.storeURL
        Task {
            let sizes: (Int64, Int64, Int64) = await Task.detached {
                (ReaderStore.totalBytes(), ImageCache.totalBytes(), OfflineLimit.databaseBytes(at: store))
            }.value
            offlineBytes  = sizes.0
            pictureBytes  = sizes.1
            databaseBytes = sizes.2
        }
    }

    var body: some View {
        TabView {
            general
                .tabItem { Label("General", systemImage: "gearshape") }

            RulesSettingsView()
                .tabItem { Label("Rules", systemImage: "line.3.horizontal.decrease.circle") }
        }
        .frame(width: 560, height: 640)
    }

    @ViewBuilder
    private var appleStatus: some View {
        switch aiState {
            case .available:
                Text("Runs entirely on your Mac; no article text leaves it.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            case .unavailable(let reason):
                Text("\(reason) Choose Ollama above, or digests stay a list of recurring topics and headlines.")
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

    private var general: some View {
        Form {
            Section("Reading") {
                Toggle("Open articles in Reader View", isOn: $alwaysReader)
                Text("Reader View loads the full article from the website and shows it without ads and navigation. Articles you have opened this way are kept for offline reading.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ReaderStyleControls(showsPreview: true)
                Text("Any font installed on your Mac can be used, in the reader and in the article list (bold titles, light previews). Install more fonts with Font Book. These settings only change the article; the rest of the window follows macOS. You can also change them while reading with the Aa button.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("Article list", selection: $rowDisplayRaw) {
                    ForEach(RowDisplay.allCases) { display in
                        Text(display.label).tag(display.rawValue)
                    }
                }

                Stepper(value: $listTitleSize, in: 10...22, step: 1) {
                    Text("Title size in the article list: \(Int(listTitleSize)) pt")
                }
                Stepper(value: $listTextSize, in: 9...18, step: 1) {
                    Text("Preview size in the article list: \(Int(listTextSize)) pt")
                }

                Toggle("Group articles about the same story (experimental)", isOn: $groupStories)
                Text("Articles about the same event are shown as one row with \"+N more\". Opening that row marks the collapsed articles as read. Matching by words runs on your Mac and compares the words in titles and summaries. Matching by meaning, in any language, needs \"Write briefings with AI\" (see Summaries below) with an engine set up: that engine then decides which articles report the same event and receives headlines and short excerpts, like the digest.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                storyMatchingStatus
            }

            Section("macOS") {
                Toggle("Show unread count on the Dock icon", isOn: $showDockBadge)
                    .onChange(of: showDockBadge) { _, _ in
                        SyncManager.shared.publishSnapshot(context: context)
                    }
                Toggle("Show NewsFire in the menu bar", isOn: $showMenuBarExtra)
            }

            Section("Summaries") {
                Toggle("Show \"For you\" in the digest", isOn: $digestInterests)
                Text("Lists the articles that match the topics you follow and the words that stand out in your favorites (it needs about 8 starred articles for that). It is worked out on your Mac and works without AI. With a language model, such articles also get room in the briefing; only a plain marker is added to what is sent, never your topics or favorites.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Toggle("Write briefings with AI", isOn: $aiSummariesEnabled)
                Text("Writes a short briefing for all feeds or a single group (right-click a group ▸ Summarize…). Without it, digests are a list of recurring topics and headlines.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if aiSummariesEnabled {
                    Picker("Engine", selection: $digestBackend) {
                        Text("Apple Intelligence (on this Mac)").tag(DigestBackend.apple.rawValue)
                        Text("Ollama (on this Mac or network)").tag(DigestBackend.ollama.rawValue)
                        Text("Anthropic (cloud)").tag(DigestBackend.anthropic.rawValue)
                        Text("OpenAI or compatible (cloud)").tag(DigestBackend.openAI.rawValue)
                    }

                    switch DigestBackend(rawValue: digestBackend) ?? .apple {
                        case .apple     : appleStatus
                        case .ollama    : OllamaSettings()
                        case .anthropic : CloudSettings(provider: .anthropic)
                        case .openAI    : CloudSettings(provider: .openAI)
                    }
                }
            }

            Section("Speech") {
                Toggle("Offer to read digests aloud", isOn: $speechEnabled)
                Text("Adds a Read Aloud button to the Digest window. Uses the voices installed on this Mac; nothing is sent anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if speechEnabled {
                    Picker("Voice", selection: $speechVoiceID) {
                        Text("Automatic (matches the language)").tag("")
                        Divider()
                        ForEach(DigestSpeaker.installedVoices(), id: \.identifier) { voice in
                            Text("\(voice.name) — \(voice.language) (\(DigestSpeaker.qualityLabel(voice)))")
                                .tag(voice.identifier)
                        }
                    }
                    LabeledContent("Speed") {
                        Slider(value: $speechRate,
                               in: Double(AVSpeechUtteranceMinimumSpeechRate)...Double(AVSpeechUtteranceMaximumSpeechRate))
                            .frame(width: 160)
                    }
                    Text("A chosen voice is only used when it speaks the language of the digest; otherwise the best installed voice for that language is used. Natural-sounding Enhanced and Premium voices can be downloaded in System Settings ▸ Accessibility ▸ Spoken Content.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Open Spoken Content Settings…") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.Accessibility-Settings.extension") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }

            Section("iCloud") {
                Toggle("Sync feeds, read articles and favorites with iCloud (beta)", isOn: $cloudEnabled)
                    .onChange(of: cloudEnabled) { _, enabled in
                        CloudSync.shared.setEnabled(enabled, context: context)
                    }

                if cloudEnabled {
                    LabeledContent("Status", value: CloudSync.shared.status)
                    if !CloudSync.shared.detail.isEmpty {
                        Text(CloudSync.shared.detail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    if let last = CloudSync.shared.lastSync {
                        LabeledContent("Last sync", value: last.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("Sync Now") { CloudSync.shared.syncNow() }
                        .disabled(!CloudSync.shared.isOn)
                }

                Text("Keeps your feeds, their groups, the articles you have read and your favorites the same on all your Macs that use this iCloud account. Other articles are not uploaded; each Mac downloads them from the feeds. A favorite is stored with its title, address and the start of its summary, so it stays available on every Mac. An article that you mark as unread again is not synced. Feeds are matched by their address and groups by their name. Turn this on for every Mac, and use the same version of NewsFire everywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Offline and storage") {
                LabeledContent("Offline articles use",
                               value: ByteCountFormatter.string(fromByteCount: offlineBytes, countStyle: .file))
                Picker("Keep offline articles up to", selection: $offlineLimitMB) {
                    ForEach(OfflineLimit.choices, id: \.megabytes) { choice in
                        Text(choice.label).tag(choice.megabytes)
                    }
                }
                .onChange(of: offlineLimitMB) { _, _ in
                    OfflineLimit.enforce(context: context, force: true)
                    refreshSizes()
                }
                Button("Remove All Offline Copies", role: .destructive) {
                    ReaderStore.removeAll()
                    offlineBytes = 0
                }
                .disabled(offlineBytes == 0)
                Text("Turn on offline reading per feed in the feed's settings. When the limit is reached, copies of read articles are removed first, the oldest first; favorites are kept longest. A removed copy is downloaded again when you open the article online.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent("Pictures use",
                               value: ByteCountFormatter.string(fromByteCount: pictureBytes, countStyle: .file))
                Button("Remove Cached Pictures") {
                    ImageCache.removeAll()
                    pictureBytes = 0
                }
                .disabled(pictureBytes == 0)
                Text("Thumbnails and feed icons are kept up to 300 MB; the oldest are removed first and downloaded again when needed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                LabeledContent("Article database uses",
                               value: ByteCountFormatter.string(fromByteCount: databaseBytes, countStyle: .file))
                Picker("Each feed keeps up to", selection: $maxArticles) {
                    ForEach(RetentionSettings.articleChoices, id: \.count) { choice in
                        Text(choice.label).tag(choice.count)
                    }
                }
                Picker("Remove read articles after", selection: $readDays) {
                    ForEach(RetentionSettings.ageChoices, id: \.days) { choice in
                        Text(choice.label).tag(choice.days)
                    }
                }
                Text("Only read articles are removed, and the oldest first. Unread articles and favorites always stay.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("About") {
                Link("Privacy Policy", destination: AppLinks.privacyEnglish)
                Link("Datenschutzerklärung", destination: AppLinks.privacyGerman)
            }
        }
        .formStyle(.grouped)
        .task {
            refreshSizes()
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

// MARK: - Ollama

/// Server address and model for digests written by Ollama.
private struct OllamaSettings: View {
    @AppStorage("ollamaHost")  private var host  : String = OllamaClient.defaultHost
    @AppStorage("ollamaModel") private var model : String = ""

    private enum Status: Equatable {
        case checking
        case ready(Int)
        case failed(String)
    }

    @State private var installed : [String] = []
    @State private var status    : Status   = .checking

    /// Installed models, plus the saved one if it isn't installed (so the picker can still show it).
    private var choices: [String] {
        model.isEmpty || installed.contains(model) ? installed : installed + [model]
    }

    var body: some View {
        TextField("Server", text: $host, prompt: Text(OllamaClient.defaultHost))
            .autocorrectionDisabled()

        if installed.isEmpty {
            TextField("Model", text: $model, prompt: Text("for example llama3.1:8b"))
                .autocorrectionDisabled()
        } else {
            Picker("Model", selection: $model) {
                ForEach(choices, id: \.self) { Text($0).tag($0) }
            }
        }

        HStack(spacing: 8) {
            switch status {
                case .checking:
                    ProgressView().controlSize(.small)
                    Text("Contacting Ollama…").foregroundStyle(.secondary)
                case .ready(let count):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Connected, \(count) model\(count == 1 ? "" : "s") installed").foregroundStyle(.secondary)
                case .failed(let message):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(message).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Check Again") { Task { await refresh() } }
                .controlSize(.small)
        }
        .font(.caption)

        Text(OllamaClient.isLocal(host)
             ? "Runs on this Mac through Ollama; no article text leaves it. Larger models take longer, and \"thinking\" models are the slowest."
             : "Headlines and short excerpts are sent to this server, which is not on this Mac.")
            .font(.caption)
            .foregroundStyle(.secondary)
            // Re-check shortly after the address stops changing.
            .task(id: host) {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                await refresh()
            }
    }

    private func refresh() async {
        status = .checking
        do {
            let names: [String] = try await OllamaClient.listModels(host: host)
            installed = names
            status    = .ready(names.count)
            if model.isEmpty, let first = names.first { model = first }
        } catch is CancellationError {
            return
        } catch {
            installed = []
            status    = .failed(error.localizedDescription)
        }
    }
}

// MARK: - Cloud engines (Anthropic, OpenAI-compatible)

/// API key, model and consent for a hosted engine. The key goes to the Keychain.
private struct CloudSettings: View {
    enum Provider { case anthropic, openAI }
    let provider: Provider

    @AppStorage("anthropicModel")     private var anthropicModel    : String = ""
    @AppStorage("openAIModel")        private var openAIModel       : String = ""
    @AppStorage("openAIHost")         private var openAIHost        : String = OpenAIClient.defaultHost
    @AppStorage("anthropicKeySaved")  private var anthropicKeySaved : Bool   = false
    @AppStorage("openAIKeySaved")     private var openAIKeySaved    : Bool   = false
    @AppStorage("consentAnthropic")   private var consentAnthropic  : Bool   = false
    @AppStorage("consentOpenAIHost")  private var consentOpenAIHost : String = ""

    private enum Status: Equatable {
        case idle(String)
        case checking
        case ready(Int)
        case failed(String)
    }

    @State private var keyDraft  : String   = ""
    @State private var keyFailed : Bool     = false
    @State private var installed : [String] = []
    @State private var status    : Status   = .idle("")

    private var name: String { provider == .anthropic ? "Anthropic" : OpenAIClient.displayHost(openAIHost) }
    private var keySaved: Bool { provider == .anthropic ? anthropicKeySaved : openAIKeySaved }
    private var isLocalServer: Bool { provider == .openAI && OpenAIClient.isLocal(openAIHost) }
    private var model: Binding<String> { provider == .anthropic ? $anthropicModel : $openAIModel }
    private var keyAccount: KeychainStore.Account { provider == .anthropic ? .anthropic : .openAI }

    private var consent: Binding<Bool> {
        switch provider {
            case .anthropic:
                return $consentAnthropic
            case .openAI:
                return Binding(
                    get: { consentOpenAIHost == OpenAIClient.normalized(openAIHost) },
                    set: { consentOpenAIHost = $0 ? OpenAIClient.normalized(openAIHost) : "" }
                )
        }
    }

    private var modelChoices: [String] {
        let current: String = model.wrappedValue
        return current.isEmpty || installed.contains(current) ? installed : installed + [current]
    }

    private var refreshKey: String { "\(provider)|\(openAIHost)|\(keySaved)" }

    var body: some View {
        if provider == .openAI {
            TextField("Server", text: $openAIHost, prompt: Text(OpenAIClient.defaultHost))
                .autocorrectionDisabled()
        }

        keyRow

        if installed.isEmpty {
            TextField("Model", text: model, prompt: Text("Model name"))
                .autocorrectionDisabled()
        } else {
            Picker("Model", selection: model) {
                ForEach(modelChoices, id: \.self) { Text($0).tag($0) }
            }
        }

        HStack(spacing: 8) {
            switch status {
                case .idle(let text):
                    Text(text).foregroundStyle(.secondary)
                case .checking:
                    ProgressView().controlSize(.small)
                    Text("Loading models…").foregroundStyle(.secondary)
                case .ready(let count):
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Connected, \(count) model\(count == 1 ? "" : "s") available").foregroundStyle(.secondary)
                case .failed(let message):
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(message).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Reload Models") { Task { await refresh() } }
                .controlSize(.small)
        }
        .font(.caption)

        if isLocalServer {
            Text("This server runs on your Mac; no article text leaves it.")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Toggle("Send headlines and short excerpts to \(name)", isOn: consent)
            Text("Only the titles and the first lines of the articles in the digest are sent, and only when you open or refresh a digest. Usage is billed to your account at \(name). Your API key stays in the Keychain on this Mac.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        Color.clear.frame(height: 0)
            .task(id: refreshKey) {
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled else { return }
                await refresh()
            }
    }

    private var keyRow: some View {
        HStack {
            SecureField("API key", text: $keyDraft,
                        prompt: Text(keySaved ? "Saved in the Keychain" : (isLocalServer ? "Optional for local servers" : "Paste your API key")))
            Button("Save") { saveKey() }
                .disabled(keyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if keySaved {
                Button("Remove", role: .destructive) { removeKey() }
            }
        }
        .overlay(alignment: .bottomLeading) {
            if keyFailed {
                Text("The Keychain refused to store the key.")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .offset(y: 16)
            }
        }
    }

    private func saveKey() {
        let key: String = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard KeychainStore.write(key, account: keyAccount) else { keyFailed = true; return }
        keyFailed = false
        keyDraft  = ""
        if provider == .anthropic { anthropicKeySaved = true } else { openAIKeySaved = true }
    }

    private func removeKey() {
        KeychainStore.delete(keyAccount)
        installed = []
        if provider == .anthropic { anthropicKeySaved = false } else { openAIKeySaved = false }
    }

    private func refresh() async {
        if !keySaved && !isLocalServer {
            installed = []
            status    = .idle("Add your API key to load the model list.")
            return
        }
        status = .checking
        do {
            let names: [String] = provider == .anthropic
                ? try await AnthropicClient.listModels()
                : try await OpenAIClient.listModels(host: openAIHost)
            installed = names
            status    = .ready(names.count)
            if model.wrappedValue.isEmpty, let first = names.first { model.wrappedValue = first }
        } catch is CancellationError {
            return
        } catch {
            installed = []
            status    = .failed(error.localizedDescription)
        }
    }
}
