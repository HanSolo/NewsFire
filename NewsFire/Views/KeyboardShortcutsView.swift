//
//  KeyboardShortcutsView.swift
//  NewsFire
//
//  The list of keys, shown with "?" in the article list or from the Help menu.
//

import SwiftUI

struct KeyboardShortcutsView: View {
    @Environment(\.dismiss) private var dismiss

    private struct Entry: Identifiable {
        let keys  : String
        let title : String
        var id: String { keys + title }
    }

    private struct ShortcutGroup: Identifiable {
        let title   : String
        let entries : [Entry]
        var id: String { title }
    }

    private let groups: [ShortcutGroup] = [
        ShortcutGroup(title: "Articles", entries: [
            Entry(keys: "J / K",         title: "Next / previous article"),
            Entry(keys: "Space",         title: "Scroll down, at the end go to the next article"),
            Entry(keys: "Shift Space",   title: "Scroll up"),
            Entry(keys: "M",             title: "Mark as read / unread"),
            Entry(keys: "S",             title: "Add to or remove from Favorites"),
            Entry(keys: "R",             title: "Switch between Feed View and Reader View"),
            Entry(keys: "O  or  V",      title: "Open the original in the browser"),
        ]),
        ShortcutGroup(title: "Go to", entries: [
            Entry(keys: "G then U",      title: "Unread"),
            Entry(keys: "G then F",      title: "Favorites"),
            Entry(keys: "G then A",      title: "All Articles"),
            Entry(keys: "/",             title: "Search"),
        ]),
        ShortcutGroup(title: "Reading", entries: [
            Entry(keys: "⌘ +  /  ⌘ −",   title: "Bigger / smaller text"),
            Entry(keys: "⌘ 0",           title: "Default text size"),
            Entry(keys: "⇧⌘ R",          title: "Reader View"),
            Entry(keys: "⇧⌘ F",          title: "Favorite"),
        ]),
        ShortcutGroup(title: "Windows", entries: [
            Entry(keys: "⌘ N",           title: "Add a feed"),
            Entry(keys: "⌥⌘ S",          title: "Save a page"),
            Entry(keys: "⌥⌘ A",          title: "Ask your feeds"),
            Entry(keys: "⇧⌘ D",          title: "Briefing"),
            Entry(keys: "⌘ /",           title: "This list"),
        ]),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Keyboard Shortcuts")
                .font(.title2.weight(.semibold))
                .padding([.top, .horizontal], 20)
                .padding(.bottom, 8)

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(group.title)
                                .font(.headline)
                            ForEach(group.entries) { entry in
                                HStack(alignment: .firstTextBaseline) {
                                    Text(entry.keys)
                                        .font(.system(.body, design: .monospaced))
                                        .frame(width: 130, alignment: .leading)
                                    Text(entry.title)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    Text("The single keys work while the article list has the focus. Use the arrow keys to move through the list as usual.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 520, height: 540)
    }
}
