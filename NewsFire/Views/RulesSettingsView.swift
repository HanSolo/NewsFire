//
//  RulesSettingsView.swift
//  NewsFire
//

import SwiftUI
import SwiftData

struct RulesSettingsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \Feed.title) private var feeds: [Feed]

    @State private var rules   : [Rule] = RuleStore.load()
    @State private var editing : Rule?
    @State private var message : String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if rules.isEmpty {
                ContentUnavailableView {
                    Label("No Rules", systemImage: "line.3.horizontal.decrease.circle")
                } description: {
                    Text("Rules mute, favorite or notify for new articles that contain certain words.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach($rules) { $rule in
                        HStack(spacing: 10) {
                            Toggle("Enabled", isOn: $rule.isEnabled)
                                .labelsHidden()

                            VStack(alignment: .leading, spacing: 2) {
                                Text(title(for: rule))
                                    .fontWeight(.medium)
                                Text(summary(for: rule))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }

                            Spacer()

                            Button("Edit") { editing = rule }
                                .buttonStyle(.borderless)
                            Button(role: .destructive) {
                                rules.removeAll { $0.id == rule.id }
                            } label: {
                                Image(systemName: "trash")
                            }
                            .buttonStyle(.borderless)
                            .help("Delete rule")
                            .accessibilityLabel("Delete rule")
                        }
                        .opacity(rule.isEnabled ? 1 : 0.5)
                    }
                }
            }

            HStack {
                Button("Add Rule…") {
                    editing = Rule()
                }

                Button("Apply to Existing Articles") {
                    applyToExisting()
                }
                .disabled(rules.isEmpty)
                .help("Runs the rules over articles that are already in NewsFire (mark as read and favorite).")

                if let message {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
        .padding()
        .onChange(of: rules) { _, newValue in
            RuleStore.save(newValue)
        }
        .sheet(item: $editing) { rule in
            RuleEditorView(rule: rule, feeds: feeds) { saved in
                if let index = rules.firstIndex(where: { $0.id == saved.id }) {
                    rules[index] = saved
                } else {
                    rules.append(saved)
                }
            }
        }
    }

    private func title(for rule: Rule) -> String {
        if !rule.name.isEmpty { return rule.name }
        let words: String = rule.termList.joined(separator: ", ")
        return words.isEmpty ? "Untitled rule" : words
    }

    private func summary(for rule: Rule) -> String {
        let scope: String = rule.feedID.flatMap { id in feeds.first { $0.id == id }?.title } ?? "all feeds"
        let words: String = rule.termList.joined(separator: rule.matchAll ? " + " : " | ")
        return "\(rule.action.shortLabel) · \(rule.field.label.lowercased()) contains \(words.isEmpty ? "…" : words) · \(scope)"
    }

    private func applyToExisting() {
        guard let articles = try? context.fetch(FetchDescriptor<Article>()) else { return }

        var changed: Int = 0
        for article in articles {
            guard let feedID = article.feed?.id else { continue }
            let outcome = RuleEngine.evaluate(title: article.title, summary: article.summary, author: article.author, feedID: feedID, rules: rules)

            if outcome.markRead, !article.isRead {
                article.isRead = true
                changed += 1
            }
            if outcome.favorite, !article.isFavorite {
                article.isFavorite = true
                changed += 1
                CloudSync.shared.noteFavoritesChanged()
            }
        }

        try? context.save()
        SyncManager.shared.publishSnapshot(context: context)
        message = "Updated \(changed) article\(changed == 1 ? "" : "s")."
    }
}

// MARK: - Editor

struct RuleEditorView: View {
    @State var rule: Rule
    let feeds  : [Feed]
    let onSave : (Rule) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name (optional)", text: $rule.name)

                Picker("Feed", selection: $rule.feedID) {
                    Text("All feeds").tag(UUID?.none)
                    ForEach(feeds, id: \.id) { feed in
                        Text(feed.title).tag(Optional(feed.id))
                    }
                }

                Picker("Look in", selection: $rule.field) {
                    ForEach(RuleField.allCases) { field in
                        Text(field.label).tag(field)
                    }
                }

                TextField("Words (separated by commas)", text: $rule.terms, axis: .vertical)
                    .lineLimit(2...4)
                Toggle("Article must contain all words", isOn: $rule.matchAll)

                Picker("Then", selection: $rule.action) {
                    ForEach(RuleAction.allCases) { action in
                        Text(action.label).tag(action)
                    }
                }
                Text(rule.action.help)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(rule)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(rule.termList.isEmpty)
            }
            .padding()
        }
        .frame(width: 440, height: 400)
    }
}
