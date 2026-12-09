//
//  NotificationManager.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import UserNotifications


final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationManager()

    private let center = UNUserNotificationCenter.current()

    
    override init() {
        super.init()
        center.delegate = self
        registerCategories()
    }

    
    func requestPermission() {
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    private func registerCategories() {
        let open     = UNNotificationAction(identifier: "OPEN", title: "Open", options: [.foreground])
        let markRead = UNNotificationAction(identifier: "MARK_READ", title: "Mark as Read", options: [])
        let category = UNNotificationCategory(identifier: "ARTICLE", actions: [open, markRead], intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
    }

    func notify(article: Article, feed: Feed) async {
        let content = UNMutableNotificationContent()
        content.title    = feed.title
        content.subtitle = article.title
        content.body     = previewText(article)
        content.userInfo = [
            "articleID" : article.id.uuidString,
            "feedID"    : feed.id.uuidString
        ]
        content.categoryIdentifier = "ARTICLE"

        switch feed.notificationSound {
        case nil : content.sound = .default
        case ""  : content.sound = nil
        default  : content.sound = UNNotificationSound(named: UNNotificationSoundName(feed.notificationSound!))
        }

        let request = UNNotificationRequest(identifier: "article-\(article.id.uuidString)", content: content, trigger: nil)   // deliver immediately

        try? await center.add(request)
    }

    private func previewText(_ article: Article) -> String {
        let source   = article.summary ?? article.contentHTML ?? ""
        let stripped = source
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(stripped.prefix(160))
    }

    // MARK: Delegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        handler([.banner, .sound, .badge])
    }
}
