//
//  SavedSearchEditorView.swift
//  NewsFire
//

import SwiftUI

struct SavedSearchEditorView: View {
    @Environment(\.dismiss) private var dismiss

    @State private var search: SavedSearch

    let feeds  : [Feed]
    let isNew  : Bool
    let onSave : (SavedSearch) -> Void

    init(search: SavedSearch, feeds: [Feed], isNew: Bool, onSave: @escaping (SavedSearch) -> Void) {
        var start: SavedSearch = search
        // A feed that no longer exists means "all feeds".
        if let feedID = start.feedID, !feeds.contains(where: { $0.id == feedID }) { start.feedID = nil }
        _search = State(initialValue: start)
        self.feeds  = feeds
        self.isNew  = isNew
        self.onSave = onSave
    }

    private var isValid: Bool {
        !search.name.trimmingCharacters(in: .whitespaces).isEmpty && !search.words.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(isNew ? "Save a Search" : "Edit Search")
                .font(.title3.weight(.semibold))

            Form {
                TextField("Name", text: $search.name)
                TextField("Words", text: $search.query)
                Text("Every word has to appear in the title, the summary or the author.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("Show", selection: $search.scope) {
                    ForEach(SavedSearch.scopes, id: \.value) { entry in
                        Text(entry.label).tag(entry.value)
                    }
                }

                Picker("Feeds", selection: $search.feedID) {
                    Text("All feeds").tag(Optional<UUID>.none)
                    ForEach(feeds) { feed in
                        Text(feed.title).tag(Optional<UUID>.some(feed.id))
                    }
                }

                Picker("Published", selection: $search.days) {
                    ForEach(SavedSearch.ageChoices, id: \.days) { entry in
                        Text(entry.label).tag(entry.days)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(search)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
            }
        }
        .padding(20)
        .frame(width: 460)
    }
}
