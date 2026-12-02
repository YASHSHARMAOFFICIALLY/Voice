import AppKit
import VoiceCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        SettingsKeys.registerDefaults()
        NSApp.setActivationPolicy(.accessory)
        Log.app.notice("launched")
        CrashReporting.apply()
        Licensing.shared.startRefreshing()
        logPermissionStatuses()
        // The menu bar icon is already up; everything that needs the database waits for it here.
        AppServices.whenReady { [weak self] services in
            self?.resumeUnfinishedTranscriptions(services)
            CallPromptController.shared.start()
            DictationHotkeys.install()
            services.startModelHost()
            StorageMaintenance.start()
        }
    }

    /// Meetings left in `transcribing` are picked up again.
    private func resumeUnfinishedTranscriptions(_ services: AppServices) {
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
