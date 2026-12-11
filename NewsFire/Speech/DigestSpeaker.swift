//
//  DigestSpeaker.swift
//  NewsFire
//
//  Reads a digest aloud with the system speech synthesizer: on this Mac, no network,
//  no account. The voice follows the language of the text unless the chosen voice fits it.
//

import Foundation
import AVFoundation
import NaturalLanguage
import Observation

@Observable
final class DigestSpeaker: NSObject, AVSpeechSynthesizerDelegate {

    enum State { case idle, speaking, paused }

    private(set) var state: State = .idle

    @ObservationIgnored private let synthesizer: AVSpeechSynthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    // MARK: Controls

    func speak(_ text: String) {
        stop()

        let paragraphs: [String] = Self.paragraphs(from: text)
        guard !paragraphs.isEmpty else { return }

        let voice: AVSpeechSynthesisVoice? = Self.voice(for: paragraphs.joined(separator: " "))
        let rate: Float = Self.configuredRate

        for paragraph in paragraphs {
            let utterance: AVSpeechUtterance = AVSpeechUtterance(string: paragraph)
            utterance.voice              = voice
            utterance.rate               = rate
            utterance.postUtteranceDelay = 0.35
            synthesizer.speak(utterance)
        }
        state = .speaking
    }

    func pause() {
        guard state == .speaking else { return }
        if synthesizer.pauseSpeaking(at: .word) { state = .paused }
    }

    func resume() {
        guard state == .paused else { return }
        if synthesizer.continueSpeaking() { state = .speaking }
    }

    func stop() {
        if synthesizer.isSpeaking || synthesizer.isPaused {
            synthesizer.stopSpeaking(at: .immediate)
        }
        state = .idle
    }

    // MARK: AVSpeechSynthesizerDelegate

    // Called on an arbitrary queue; only look at the synthesizer on the main actor.
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in self.queueMayHaveEnded() }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in self.queueMayHaveEnded() }
    }

    private func queueMayHaveEnded() {
        if !synthesizer.isSpeaking && !synthesizer.isPaused { state = .idle }
    }

    // MARK: Text

    /// The text that is read for a digest: the briefing if there is one, otherwise the headlines.
    static func spokenText(for result: DigestResult) -> String {
        if let summary = result.summary, !summary.isEmpty {
            return summary
        }
        return result.items.prefix(15).map(\.title).joined(separator: "\n")
    }

    /// Plain sentences without markdown, links or list markers, one paragraph per line.
    static func paragraphs(from text: String) -> [String] {
        var cleaned: String = text
        let rules: [(String, String)] = [
            (#"\[([^\]]+)\]\([^)]+\)"#, "$1"),      // [text](url) -> text
            (#"https?://\S+"#,           ""),        // bare links
            (#"(?m)^\s{0,3}#{1,6}\s*"#,  ""),        // # headings
            (#"(?m)^\s*[-*•]\s+"#,       ""),        // bullets
            (#"[*`]"#,                   ""),        // bold, italic, code marks
        ]
        for (pattern, replacement) in rules {
            cleaned = cleaned.replacingOccurrences(of: pattern, with: replacement, options: .regularExpression)
        }

        return cleaned
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .map { line in
                // A full stop gives list items a natural pause.
                guard let last = line.last else { return line }
                return ".!?:…".contains(last) ? line : line + "."
            }
    }

    // MARK: Voices

    static let voiceKey: String = "speechVoiceID"
    static let rateKey: String = "speechRate"

    static var configuredRate: Float {
        let stored: Double = UserDefaults.standard.double(forKey: rateKey)
        let value: Float = stored > 0 ? Float(stored) : AVSpeechUtteranceDefaultSpeechRate
        return min(max(value, AVSpeechUtteranceMinimumSpeechRate), AVSpeechUtteranceMaximumSpeechRate)
    }

    /// The voice chosen in Settings if it speaks the text's language, otherwise the best installed
    /// voice for that language (Premium before Enhanced before Default, same region first).
    static func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let language: String? = NLLanguageRecognizer.dominantLanguage(for: text)?.rawValue
        let prefix: String? = language.map { String($0.prefix(2)) }

        if let id = UserDefaults.standard.string(forKey: voiceKey), !id.isEmpty,
           let chosen = AVSpeechSynthesisVoice(identifier: id) {
            if let prefix, !chosen.language.hasPrefix(prefix) {
                // The chosen voice speaks another language: fall through to an automatic match.
            } else {
                return chosen
            }
        }

        guard let prefix else { return nil }
        let region: String? = Locale.current.region?.identifier

        return AVSpeechSynthesisVoice.speechVoices()
            .filter { $0.language.hasPrefix(prefix) }
            .max { lhs, rhs in
                score(lhs, region: region) < score(rhs, region: region)
            }
    }

    private static func score(_ voice: AVSpeechSynthesisVoice, region: String?) -> Int {
        var score: Int = voice.quality.rawValue * 10
        if let region, voice.language.hasSuffix(region) { score += 5 }
        return score
    }

    /// Installed voices for the picker in Settings.
    static func installedVoices() -> [AVSpeechSynthesisVoice] {
        AVSpeechSynthesisVoice.speechVoices().sorted {
            ($0.language, $0.name) < ($1.language, $1.name)
        }
    }

    static func qualityLabel(_ voice: AVSpeechSynthesisVoice) -> String {
        switch voice.quality {
            case .premium  : return "Premium"
            case .enhanced : return "Enhanced"
            default        : return "Default"
        }
    }
}
