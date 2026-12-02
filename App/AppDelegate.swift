import AppKit
import VoiceCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        Log.app.notice("launched")
        logPermissionStatuses()
        resumeUnfinishedTranscriptions()
    }

    /// Meetings left in `transcribing` by a quit or crash are picked up again.
    private func resumeUnfinishedTranscriptions() {
        Task.detached(priority: .utility) {
            do {
                let paths = AppPaths.current()
                let models = ModelManager(paths: paths)
                let variant = models.selectedVariant
                guard models.isDownloaded(variant) else {
                    return
                }
                let processor = MeetingProcessor(
                    paths: paths,
                    database: try AppDatabase(url: paths.databaseURL),
                    transcriber: WhisperKitTranscriber(models: models, variant: variant, paths: paths),
                    archiveAudio: true,
                    diarizer: FluidAudioDiarizer(paths: paths)
                )
                await processor.resumePending()
            } catch {
                Log.transcription.error("Resume failed: \(error.localizedDescription, privacy: .public)")
            }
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
