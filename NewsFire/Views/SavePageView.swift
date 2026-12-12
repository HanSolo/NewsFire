//
//  SavePageView.swift
//  NewsFire
//

import SwiftUI
import AppKit
import SwiftData


struct SavePageView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var address      : String  = ""
    @State private var isSaving     : Bool    = false
    @State private var errorMessage : String?

    let onSaved: (Article) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Save a Page")
                .font(.title3.weight(.semibold))

            TextField("Web address", text: $address)
                .textFieldStyle(.roundedBorder)
                .onSubmit { save() }

            Text("The page is kept in “Saved Pages” and downloaded in Reader View, so you can read it later without a connection.")
                .font(.caption)
                .foregroundStyle(.secondary)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            HStack {
                if isSaving { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(isSaving || SavedPages.url(from: address) == nil)
            }
        }
        .padding(20)
        .frame(width: 440)
        .task {
            // A web address on the clipboard is the usual thing to save.
            if address.isEmpty,
               let text = NSPasteboard.general.string(forType: .string),
               text.hasPrefix("http"), SavedPages.url(from: text) != nil {
                address = text.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private func save() {
        guard !isSaving, SavedPages.url(from: address) != nil else { return }
        isSaving     = true
        errorMessage = nil
        Task {
            do {
                let article: Article = try await SavedPages.save(address: address, context: context)
                onSaved(article)
                dismiss()
            } catch {
                errorMessage = error.localizedDescription
            }
            isSaving = false
        }
    }
}
