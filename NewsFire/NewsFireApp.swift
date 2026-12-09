//
//  NewsFireApp.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import SwiftUI
import SwiftData

@main
struct NewsFireApp: App {
    let container: ModelContainer

    init() {
        do {
            container = try Storage.makeContainer()
        } catch {            
            container = Storage.makeFallbackContainer()
        }

        NotificationManager.shared.requestPermission()

        let context = container.mainContext
        NotificationManager.shared.modelContext = context
        Task { @MainActor in
            SyncManager.shared.publishSnapshot(context: context)
        }
    }


    var body: some Scene {
        WindowGroup {
            ContentView()
                .frame(minWidth: 900, minHeight: 560)
        }
        .modelContainer(container)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Add Feed…") {
                    NotificationCenter.default.post(name: .addFeedRequested, object: nil)
                }
                    .keyboardShortcut("n", modifiers: .command)
            }
        }
    }
}
