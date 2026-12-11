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
    @AppStorage("digestBackend")      private var digestBackend      : String = DigestBackend.apple.rawValue
    @AppStorage("rowDisplay")       private var rowDisplayRaw    : String = RowDisplay.detailed.rawValue

    @AppStorage("readerFont")     private var readerFont     : String = "serif"
    @AppStorage("readerFontSize") private var readerFontSize : Double = 17
    @AppStorage("readerTitleFont") private var readerTitleFont : String = "sans"

    @AppStorage("speechEnabled")   private var speechEnabled   : Bool   = false
    @AppStorage("speechVoiceID")   private var speechVoiceID   : String = ""
    @AppStorage("speechRate")      private var speechRate      : Double = Double(AVSpeechUtteranceDefaultSpeechRate)

    @State private var offlineBytes : Int64 = 0
    @State private var aiState      : AIStatus.State = AIStatus.state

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

                ReaderFontPicker(title: "Title font", selection: $readerTitleFont)
                ReaderFontPicker(title: "Text font",  selection: $readerFont)
                Text("Any font installed on your Mac can be used, in the reader and in the article list (bold titles, light previews). Install more fonts with Font Book.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 4) {
                    Text("The quick brown fox")
                        .font(ReaderFonts.swiftUI(readerTitleFont, size: 22).weight(.bold))
                    Text("jumps over the lazy dog, then reads the news.")
                        .font(ReaderFonts.swiftUI(readerFont, size: readerFontSize))
                }
                .padding(.vertical, 4)
                LabeledContent("Text size") {
                    HStack {
                        Slider(value: $readerFontSize, in: 14...24, step: 1)
                            .frame(width: 160)
                        Text("\(Int(readerFontSize)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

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
            let names = try await OllamaClient.listModels(host: host)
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
        let current = model.wrappedValue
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
        let key = keyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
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
            let names = provider == .anthropic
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
