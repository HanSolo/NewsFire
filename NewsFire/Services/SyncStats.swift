//
//  SyncStats.swift
//  NewsFire
//
//  How long each feed took to update in this session, for the diagnostics list.
//

import Foundation
import Observation

@MainActor
@Observable
final class SyncStats {
    static let shared: SyncStats = SyncStats()

    struct Entry: Hashable {
        var seconds   : Double
        var finished  : Date
        var succeeded : Bool
    }

    private(set) var entries: [UUID: Entry] = [:]

    func record(feedID: UUID, started: ContinuousClock.Instant, succeeded: Bool) {
        let elapsed: Duration = started.duration(to: ContinuousClock.now)
        let seconds: Double = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000_000
        entries[feedID] = Entry(seconds: seconds, finished: .now, succeeded: succeeded)
    }
}
