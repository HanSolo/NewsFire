//
//  SyncIssues.swift
//  NewsFire
//
//  Remembers which feeds could not be updated and why, so the app can say so instead of failing quietly.
//  Kept in memory only: a restart starts clean and the next sync finds the problems again.
//

import Foundation
import Observation

@MainActor
@Observable
final class SyncIssues {
    static let shared: SyncIssues = SyncIssues()

    struct Issue: Hashable {
        var message  : String
        var failures : Int
        var since    : Date
    }

    private(set) var issues: [UUID: Issue] = [:]

    /// A feed that has not worked for this long is offered for removal.
    static let staleAfter: TimeInterval = 3 * 86_400
    /// "Keep" hides the offer for this long.
    static let snoozeFor: TimeInterval = 14 * 86_400

    private static let sinceKey: String = "feedFailingSince"
    private static let snoozeKey: String = "feedSnoozedUntil"

    func record(feedID: UUID, error: Error) {
        let message: String = Self.describe(error)
        if var existing = issues[feedID] {
            existing.failures += 1
            existing.message   = message
            issues[feedID]     = existing
        } else {
            // The start of the problem survives a restart, so "3 days" counts real days.
            var starts: [String: TimeInterval] = Self.load(Self.sinceKey)
            let key: String = feedID.uuidString
            let start: TimeInterval = starts[key] ?? Date.now.timeIntervalSince1970
            starts[key] = start
            Self.save(starts, key: Self.sinceKey)
            issues[feedID] = Issue(message: message, failures: 1, since: Date(timeIntervalSince1970: start))
        }
    }

    func clear(feedID: UUID) {
        if issues[feedID] != nil { issues[feedID] = nil }

        let key: String = feedID.uuidString
        var starts: [String: TimeInterval] = Self.load(Self.sinceKey)
        if starts.removeValue(forKey: key) != nil { Self.save(starts, key: Self.sinceKey) }
        var snoozes: [String: TimeInterval] = Self.load(Self.snoozeKey)
        if snoozes.removeValue(forKey: key) != nil { Self.save(snoozes, key: Self.snoozeKey) }
    }

    /// Failed again in this session, and has been failing for at least three days, and was not kept on purpose.
    func isStale(feedID: UUID) -> Bool {
        guard let issue = issues[feedID], Date.now.timeIntervalSince(issue.since) >= Self.staleAfter else { return false }
        if let until = Self.load(Self.snoozeKey)[feedID.uuidString], until > Date.now.timeIntervalSince1970 { return false }
        return true
    }

    /// The user decided to keep these feeds for now.
    func snooze(feedIDs: [UUID]) {
        var snoozes: [String: TimeInterval] = Self.load(Self.snoozeKey)
        let until: TimeInterval = Date.now.addingTimeInterval(Self.snoozeFor).timeIntervalSince1970
        for id in feedIDs { snoozes[id.uuidString] = until }
        Self.save(snoozes, key: Self.snoozeKey)
    }

    private static func load(_ key: String) -> [String: TimeInterval] {
        (UserDefaults.standard.dictionary(forKey: key) as? [String: TimeInterval]) ?? [:]
    }

    private static func save(_ value: [String: TimeInterval], key: String) {
        UserDefaults.standard.set(value, forKey: key)
    }

    /// A reason in plain words.
    static func describe(_ error: Error) -> String {
        if let parse = error as? FeedParseError { return parse.localizedDescription }

        if let urlError = error as? URLError {
            switch urlError.code {
                case .timedOut:
                    return "The server took too long to answer."
                case .cannotFindHost, .dnsLookupFailed:
                    return "The server could not be found."
                case .cannotConnectToHost, .networkConnectionLost:
                    return "Couldn't connect to the server."
                case .secureConnectionFailed, .serverCertificateUntrusted, .serverCertificateHasBadDate,
                     .serverCertificateHasUnknownRoot, .serverCertificateNotYetValid, .clientCertificateRejected:
                    return "The secure connection to the server failed."
                case .appTransportSecurityRequiresSecureConnection:
                    return "macOS blocks plain http addresses. Open the feed's settings to try the https address."
                default:
                    break
            }
        }
        return error.localizedDescription
    }
}
