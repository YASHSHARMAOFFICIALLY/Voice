import Foundation
import Sentry
import VoiceCore

/// Opt-in crash reporting. Sentry is not started, and nothing is sent, unless the Privacy toggle is
/// on and the build has a DSN (`VOICE_SENTRY_DSN` in the xcconfig).
@MainActor
enum CrashReporting {
    private static var isRunning = false

    static var dsn: String? {
        let value = Bundle.main.object(forInfoDictionaryKey: "VoiceSentryDSN") as? String ?? ""
        return value.isEmpty ? nil : value
    }

    /// Call at launch and whenever the Privacy toggle changes.
    static func apply(_ defaults: UserDefaults = .standard) {
        let wanted = defaults.bool(forKey: SettingsKeys.crashReportsEnabled)
        if wanted, !isRunning {
            start()
        } else if !wanted, isRunning {
            SentrySDK.close()
            isRunning = false
            Log.app.notice("Crash reporting stopped")
        }
    }

    private static func start() {
        guard let dsn else {
            Log.app.notice("Crash reporting is on but this build has no DSN; nothing is sent")
            return
        }
        SentrySDK.start { options in
            options.dsn = dsn
            options.sendDefaultPii = false
            // Crashes only: no breadcrumbs, sessions, tracing, hang or network tracking.
            options.enableAutoBreadcrumbTracking = false
            options.enableNetworkBreadcrumbs = false
            options.enableNetworkTracking = false
            options.enableCaptureFailedRequests = false
            options.enableAutoSessionTracking = false
            options.enableAutoPerformanceTracing = false
            options.enableAppHangTracking = false
            options.enableSwizzling = false
            options.tracesSampleRate = 0
            options.maxBreadcrumbs = 0
            options.beforeBreadcrumb = { _ in nil }
            options.beforeSend = { scrub($0) }
        }
        isRunning = true
        Log.app.notice("Crash reporting started")
    }

    /// Removes everything that could hold user text or identify the user.
    nonisolated static func scrub(_ event: Event) -> Event {
        event.extra = nil
        event.breadcrumbs = nil
        event.user = nil
        // The host name is often "<Name>'s MacBook".
        event.serverName = nil
        if let message = event.message {
            if let kept = CrashReportPolicy.keep(message.formatted) {
                event.message = SentryMessage(formatted: kept)
            } else {
                event.message = nil
            }
        }
        for exception in event.exceptions ?? [] {
            exception.value = CrashReportPolicy.keep(exception.value) ?? ""
        }
        return event
    }

    #if DEBUG
        static func crashNow() {
            fatalError("Debug menu: Crash now")
        }
    #endif
}
