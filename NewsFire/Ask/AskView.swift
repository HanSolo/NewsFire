//
//  AskView.swift
//  NewsFire
//
//  "Ask your feeds": a question, an answer written from your articles, and the articles it is based on.
//

import SwiftUI
import SwiftData
import AppKit

struct AskView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.openWindow)   private var openWindow

    @AppStorage("askPeriod") private var periodRaw: String = AskPeriod.twoWeeks.rawValue

    @State private var question         : String = ""
    @State private var model            : AskModel = AskModel()
    @State private var settingsRevision : Int = 0
    @FocusState private var fieldFocused: Bool

    private var period: AskPeriod {
        AskPeriod(rawValue: periodRaw) ?? .twoWeeks
    }

    private var engine: DigestEngineChoice? {
        _ = settingsRevision
        return DigestSettings.engine()
    }

    private var canAsk: Bool {
        engine != nil && !model.isWorking && !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            controls
                .padding(16)
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if engine == nil {
                        unavailable
                    } else if model.isWorking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(model.phase).foregroundStyle(.secondary)
                        }
                    }

                    if let answer = model.answer {
                        result(answer)
                    } else if engine != nil, !model.isWorking {
                        examples
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
        }
        .frame(minWidth: 480, minHeight: 420)
        .navigationTitle("Ask Your Feeds")
        .onAppear { fieldFocused = true }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in
            settingsRevision += 1
        }
        .onDisappear { model.cancel() }
        // Clicking a citation opens that article in the main window.
        .environment(\.openURL, OpenURLAction { url in
            guard url.scheme == "newsfire", url.host == "article",
                  let id = url.pathComponents.dropFirst().first else { return .systemAction }
            openArticle(id: id)
            return .handled
        })
    }

    // MARK: Controls

    private var controls: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                TextField("Ask about the news in your feeds…", text: $question, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .focused($fieldFocused)
                    .onSubmit { submit() }

                if model.isWorking {
                    Button("Stop") { model.cancel() }
                } else {
                    Button("Ask") { submit() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(!canAsk)
                }
            }

            HStack {
                Picker("Period", selection: $periodRaw) {
                    ForEach(AskPeriod.allCases) { period in
                        Text(period.label).tag(period.rawValue)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 160)

                if let engine {
                    Label(engine.footnote.replacingOccurrences(of: "Summarized", with: "Answers written"), systemImage: engine.symbol)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
        }
    }

    private func submit() {
        guard canAsk, let engine else { return }
        model.ask(question: question, period: period, engine: engine, context: context)
    }

    // MARK: Content

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("A language model is needed to answer questions", systemImage: "sparkles")
                .font(.headline)
            Text(DigestSettings.hint())
                .foregroundStyle(.secondary)
            SettingsLink {
                Text("Open Settings…")
            }
        }
    }

    private var examples: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Examples")
                .font(.subheadline.weight(.semibold))
            ForEach(["What happened with Apple this week?",
                     "Was gibt es Neues zur Bundesregierung?",
                     "Which articles are about security problems?"], id: \.self) { example in
                Button {
                    question = example
                    fieldFocused = true
                } label: {
                    Text(example).frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
            Text("Your Mac first lets the model look through the headlines of the period to find the articles that matter, in any language. Then it writes the answer from those articles only. Nothing is saved.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.top, 6)
        }
    }

    @ViewBuilder
    private func result(_ answer: AskAnswer) -> some View {
        Text(answer.question)
            .font(.title3.weight(.semibold))
            .textSelection(.enabled)

        if let text = answer.text {
            Text(AskModel.attributed(text, sources: answer.sources))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let notice = answer.notice {
            Label(notice, systemImage: "info.circle")
                .font(.callout)
                .foregroundStyle(.secondary)
        }

        if !answer.sources.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Based on")
                    .font(.subheadline.weight(.semibold))
                Text("Chosen from \(answer.checked) headlines")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(answer.sources) { source in
                    Button {
                        openArticle(id: source.id.uuidString)
                    } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text("[\(source.number)]")
                                .font(.callout.monospacedDigit())
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(source.title)
                                    .multilineTextAlignment(.leading)
                                Text(sourceLine(source))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func sourceLine(_ source: AskSource) -> String {
        guard let date = source.published else { return source.feedTitle }
        return "\(source.feedTitle) · \(date.formatted(date: .abbreviated, time: .omitted))"
    }

    // MARK: Opening an article

    private func openArticle(id: String) {
        NSApplication.shared.activate(ignoringOtherApps: true)
        if !NSApplication.shared.windows.contains(where: { $0.isVisible && $0.canBecomeMain && $0.title != "Ask Your Feeds" && $0.title != "Digest" }) {
            openWindow(id: "main")
        }
        Task {
            try? await Task.sleep(nanoseconds: 350_000_000)
            NotificationCenter.default.post(name: .openArticleRequested, object: nil, userInfo: ["articleID": id])
        }
    }
}
