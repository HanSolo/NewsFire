//
//  AIStatus.swift
//  NewsFire
//

import Foundation
import AppKit
import FoundationModels

/// Whether Apple Intelligence's on-device model can be used on this Mac right now.
enum AIStatus {
    enum State: Equatable {
        case available
        case unavailable(String)

        var isAvailableState: Bool { self == .available }
    }

    static var state: State {
        switch SystemLanguageModel.default.availability {
            case .available:
                return .available
            case .unavailable(let reason):
                switch reason {
                    case .deviceNotEligible:
                        return .unavailable("This Mac doesn't support Apple Intelligence.")
                    case .appleIntelligenceNotEnabled:
                        return .unavailable("Apple Intelligence is turned off. You can turn it on in System Settings.")
                    case .modelNotReady:
                        return .unavailable("The Apple Intelligence model is still downloading. Try again later.")
                    @unknown default:
                        return .unavailable("Apple Intelligence isn't available right now.")
                }
            @unknown default:
                return .unavailable("Apple Intelligence isn't available right now.")
        }
    }

    static var isAvailable: Bool { state == .available }

    /// True while the system reports the model as not ready, which usually means it is still downloading.
    /// There is no public API for the download progress.
    static var isDownloading: Bool {
        if case .unavailable(.modelNotReady) = SystemLanguageModel.default.availability { return true }
        return false
    }

    static var canOpenSystemSettings: Bool {
        if case .unavailable(.appleIntelligenceNotEnabled) = SystemLanguageModel.default.availability { return true }
        return isDownloading
    }

    static func openSystemSettings() {
        // Opens System Settings. The exact pane identifier is not documented, so fall back to the app itself.
        if let url = URL(string: "x-apple.systempreferences:com.apple.Siri-Settings.extension"), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/System Settings.app"))
    }
}
