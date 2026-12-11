//
//  NotificationManager.swift
//  NewsFire
//
//  Created by Gerrit Grunwald on 09.12.26.
//

import Foundation
import SwiftData
import UserNotifications


final class NotificationManager: NSObject, UNUserNotificationCenterDelegate {
    static let shared: NotificationManager = NotificationManager()

    private let center: UNUserNotificationCenter = UNUserNotificationCenter.current()

    /// Set once at launch; used to resolve articles when a notification action fires.
    var modelContext: ModelContext?


    override init() {
        super.init()
        center.delegate = self
        registerCategories()
    }


    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// Shows the system permission prompt if the user has not been asked yet,
    /// and returns the resulting status.
    @discardableResult
    func requestPermissionIfNeeded() async -> UNAuthorizationStatus {
        if await authorizationStatus() == .notDetermined {
            _ = try? await center.requestAuthorization(options: [.alert, .sound, .badge])
        }
        return await authorizationStatus()
    }

    private func registerCategories() {
        let open: UNNotificationAction = UNNotificationAction(identifier: "OPEN", title: "Open", options: [.foreground])
        let markRead: UNNotificationAction = UNNotificationAction(identifier: "MARK_READ", title: "Mark as Read", options: [])
        let category: UNNotificationCategory = UNNotificationCategory(identifier: "ARTICLE", actions: [open, markRead], intentIdentifiers: [], options: [])
        center.setNotificationCategories([category])
    }

    func notify(article: Article, feed: Feed, topic: String? = nil) async {
        let content: UNMutableNotificationContent = UNMutableNotificationContent()
        content.title    = topic.map { "\($0) · \(feed.title)" } ?? feed.title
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

        let request: UNNotificationRequest = UNNotificationRequest(identifier: "article-\(article.id.uuidString)", content: content, trigger: nil)   // deliver immediately

        try? await center.add(request)
    }

    private func previewText(_ article: Article) -> String {
        HTMLText.plain(article.summary ?? article.contentHTML ?? "", limit: 160)
    }

    // MARK: Delegate

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler handler: @escaping (UNNotificationPresentationOptions) -> Void) {
        handler([.banner, .sound, .badge])
    }

    /// Handles a click on the notification itself and its "Open" / "Mark as Read" actions.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        defer { completionHandler() }

        let userInfo: [AnyHashable: Any] = response.notification.request.content.userInfo
        guard let idString = userInfo["articleID"] as? String,
              let id       = UUID(uuidString: idString) else { return }

        switch response.actionIdentifier {
            case "MARK_READ":
                markRead(articleID: id)
            default:
                // "OPEN" or the default click action.
                NotificationCenter.default.post(name: .openArticleRequested, object: nil, userInfo: ["articleID": idString])
        }
    }

    private func markRead(articleID: UUID) {
        guard let context = modelContext else { return }

        var descriptor: FetchDescriptor<Article> = FetchDescriptor<Article>(predicate: #Predicate { $0.id == articleID })
        descriptor.fetchLimit = 1

        guard let article = try? context.fetch(descriptor).first else { return }
        article.isRead = true
        try? context.save()
        SyncManager.shared.publishSnapshot(context: context)
    }
}
