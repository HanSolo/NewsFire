//
//  NetworkMonitor.swift
//  NewsFire
//

import Foundation
import Network
import Observation

/// Tracks whether the Mac currently has a usable network path.
/// Background refreshes and the offline archiver pause while offline;
/// when the connection returns, `.networkReconnected` is posted.
@MainActor
@Observable
final class NetworkMonitor {
    static let shared: NetworkMonitor = NetworkMonitor()

    private(set) var isOnline = true

    @ObservationIgnored private let monitor: NWPathMonitor = NWPathMonitor()

    private init() {
        monitor.pathUpdateHandler = { path in
            let online: Bool = path.status == .satisfied
            Task { @MainActor in
                NetworkMonitor.shared.update(online: online)
            }
        }
        monitor.start(queue: DispatchQueue(label: "eu.hansolo.NewsFire.network"))
    }

    private func update(online: Bool) {
        let wasOnline: Bool = isOnline
        isOnline = online
        if online && !wasOnline {
            NotificationCenter.default.post(name: .networkReconnected, object: nil)
        }
    }
}
