//
//  DigestSettings.swift
//  NewsFire
//
//  Reads the digest settings from UserDefaults and decides which engine, if any, is ready.
//  The keys match the @AppStorage keys used in SettingsView.
//

import Foundation

enum DigestSettings {
    private static var defaults: UserDefaults { .standard }

    private static func text(_ key: String, fallback: String = "") -> String {
        let value: String = defaults.string(forKey: key)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return value.isEmpty ? fallback : value
    }

    static var isEnabled: Bool { defaults.bool(forKey: "aiSummariesEnabled") }

    /// "For you" in the digest, based on favorites and followed topics. On unless switched off.
    static var interestsEnabled: Bool {
        (defaults.object(forKey: "digestInterests") as? Bool) ?? true
    }

    static var backend: DigestBackend {
        DigestBackend(rawValue: defaults.string(forKey: "digestBackend") ?? "") ?? .apple
    }

    /// The engine that will write the briefing, or nil if none is ready (the quick digest is shown then).
    static func engine() -> DigestEngineChoice? {
        guard isEnabled, missingStep() == nil else { return nil }

        switch backend {
            case .apple     : return .apple
            case .ollama    : return .ollama(host: text("ollamaHost", fallback: OllamaClient.defaultHost), model: text("ollamaModel"))
            case .anthropic : return .anthropic(model: text("anthropicModel"))
            case .openAI    : return .openAI(host: text("openAIHost", fallback: OpenAIClient.defaultHost), model: text("openAIModel"))
        }
    }

    /// What still has to be done in Settings before the selected engine can write a briefing.
    static func missingStep() -> String? {
        switch backend {
            case .apple:
                if case .unavailable(let reason) = AIStatus.state {
                    let alternative: String = AIStatus.isDownloading
                        ? ""
                        : " Or choose Ollama, Anthropic or OpenAI as the engine in Settings ▸ General."
                    return reason + alternative
                }
                return nil

            case .ollama:
                return text("ollamaModel").isEmpty ? "Choose an Ollama model in Settings ▸ General." : nil

            case .anthropic:
                if !defaults.bool(forKey: "anthropicKeySaved") { return "Add your Anthropic API key in Settings ▸ General." }
                if text("anthropicModel").isEmpty              { return "Choose an Anthropic model in Settings ▸ General." }
                if !defaults.bool(forKey: "consentAnthropic")  { return "Confirm in Settings ▸ General that headlines may be sent to Anthropic." }
                return nil

            case .openAI:
                let host: String = text("openAIHost", fallback: OpenAIClient.defaultHost)
                if text("openAIModel").isEmpty { return "Choose a model in Settings ▸ General." }
                if OpenAIClient.isLocal(host)  { return nil }
                if !defaults.bool(forKey: "openAIKeySaved") { return "Add your API key in Settings ▸ General." }
                if text("consentOpenAIHost") != OpenAIClient.normalized(host) {
                    return "Confirm in Settings ▸ General that headlines may be sent to \(OpenAIClient.displayHost(host))."
                }
                return nil
        }
    }

    /// The line shown under "Quick digest".
    static func hint() -> String {
        guard isEnabled else { return "Turn on summaries in Settings ▸ General to get a written briefing." }
        return missingStep() ?? "Refresh to write the briefing."
    }
}
