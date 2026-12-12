//
//  AppLinks.swift
//  NewsFire
//
//  Web addresses the app points to. Change them here if the pages move.
//

import Foundation
import SwiftUI

enum AppLinks {
    static let privacyEnglish: URL = URL(string: "https://hansolo.github.io/NewsFire/privacy.html")!
    static let privacyGerman : URL = URL(string: "https://hansolo.github.io/NewsFire/datenschutz.html")!
}

/// Help menu entries.
struct HelpCommands: Commands {
    @Environment(\.openURL) private var openURL

    var body: some Commands {
        CommandGroup(after: .help) {
            Button("Keyboard Shortcuts") {
                NotificationCenter.default.post(name: .showShortcutsRequested, object: nil)
            }
            .keyboardShortcut("/", modifiers: .command)
            Divider()
            Button("Privacy Policy") { openURL(AppLinks.privacyEnglish) }
            Button("Datenschutzerklärung") { openURL(AppLinks.privacyGerman) }
        }
    }
}
