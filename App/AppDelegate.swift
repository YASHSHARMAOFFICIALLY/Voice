import AppKit
import VoiceCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Log.app.notice("launched")
        logPermissionStatuses()
        resumeUnfinishedTranscriptions()
        CallPromptController.shared.start()
    }

    /// Meetings left in `transcribing` by a quit or crash are picked up again.
    private func resumeUnfinishedTranscriptions() {
        let services = AppServices.shared
        Task.detached(priority: .utility) {
            await services.processor?.resumePending()
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func logPermissionStatuses() {
        #if DEBUG
        let service = PermissionsService()
        for permission in Permission.allCases {
            let status = service.status(permission).rawValue
            Log.app.notice("permission \(permission.rawValue, privacy: .public): \(status, privacy: .public)")
        }
        #endif
    }

    /// Shows the Dock icon while the main window is open.
    static func mainWindowDidOpen() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Hides the Dock icon again once the main window closes.
    static func mainWindowDidClose() {
        NSApp.setActivationPolicy(.accessory)
    }
}
