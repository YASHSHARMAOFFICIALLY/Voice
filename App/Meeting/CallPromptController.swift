import Foundation
import SwiftUI
import UserNotifications
import VoiceCore

/// Watches which apps use the microphone, offers to record when a call starts and stops the
/// recording when the call ends. It never starts a recording by itself: only the "Record" action
/// of the notification or the menu item does.
@MainActor
final class CallPromptController: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = CallPromptController()

    private static let categoryID = "CALL_DETECTED"
    private static let recordActionID = "RECORD"
    private static let promptNotificationID = "call-detected"

    /// The call the menu offers to record, if any.
    @Published private(set) var promptedApp: KnownApp?

    private let monitor = MicUsageMonitor()
    private var detector = CallDetector()
    private let meeting = MeetingController.shared
    private var isStarted = false

    func start() {
        guard !isStarted else {
            return
        }
        isStarted = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let record = UNNotificationAction(identifier: Self.recordActionID, title: "Record", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(identifier: Self.categoryID, actions: [record], intentIdentifiers: [])
        ])
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            Log.app.notice("Notifications allowed: \(granted)")
        }
        monitor.start { [weak self] bundleIDs, date in
            Task { @MainActor in
                self?.handleSample(bundleIDs, at: date)
            }
        }
    }

    /// The user accepted the prompt, from the menu or the notification.
    func recordPromptedCall() {
        guard let app = promptedApp else {
            return
        }
        dismissPrompt()
        meeting.start(sourceApp: app.displayName)
    }

    func dismissPrompt() {
        promptedApp = nil
        UNUserNotificationCenter.current()
            .removeDeliveredNotifications(withIdentifiers: [Self.promptNotificationID])
    }

    private func handleSample(_ bundleIDs: Set<String>, at date: Date) {
        for event in detector.update(bundleIDs: bundleIDs, at: date) {
            let action = CallPromptPolicy.action(
                for: event,
                isRecording: meeting.isRecording,
                activeCalls: detector.activeCalls,
                promptedApp: promptedApp,
                settings: CallPromptSettings(defaults: .standard)
            )
            switch action {
            case .prompt(let app):
                promptedApp = app
                notify(
                    id: Self.promptNotificationID,
                    title: "\(app.displayName) detected",
                    body: "Record this call? Audio stays on this Mac.",
                    category: Self.categoryID
                )
            case .dismissPrompt:
                dismissPrompt()
            case .stopRecording:
                meeting.stop()
                notify(
                    id: "recording-saved",
                    title: "Recording saved",
                    body: "The call ended. Transcribing now."
                )
            case .none:
                break
            }
        }
        if meeting.isRecording, promptedApp != nil {
            dismissPrompt()
        }
    }

    private func notify(id: String, title: String, body: String, category: String? = nil) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let category {
            content.categoryIdentifier = category
        }
        let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                Log.app.error("Notification failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == Self.recordActionID else {
            return
        }
        await recordPromptedCall()
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}
