import AppKit
import VoiceCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        SettingsKeys.registerDefaults()
        NSApp.setActivationPolicy(.accessory)
        Log.app.notice("launched")
        logPermissionStatuses()
        resumeUnfinishedTranscriptions()
        CallPromptController.shared.start()
        DictationHotkeys.install()
        AppServices.shared.startModelHost()
        StorageMaintenance.applyRetention()
    }

    /// Recordings cut off by a crash, and meetings left in `transcribing`, are picked up again.
    private func resumeUnfinishedTranscriptions() {
        let services = AppServices.shared
        // Before anything can start a recording: rows still in `recording` are from a crash.
        do {
            let recovered = try services.meetings?.recoverInterrupted(paths: services.paths) ?? []
            if !recovered.isEmpty {
                Log.app.notice("Recovered \(recovered.count) interrupted recording(s)")
            }
        } catch {
            Log.app.error("Crash recovery failed: \(error.localizedDescription, privacy: .public)")
        }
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
        SettingsKeys.registerDefaults()
        NSApp.setActivationPolicy(.accessory)
    }
}
