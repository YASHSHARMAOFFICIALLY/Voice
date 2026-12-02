import AppKit
import SwiftUI
import VoiceCore

/// Drives the onboarding window: polls permission statuses and advances `OnboardingFlow`.
@MainActor
final class OnboardingModel: ObservableObject {
    static let completedKey = "hasCompletedOnboarding"

    @Published private(set) var flow: OnboardingFlow
    @Published private(set) var statuses: OnboardingFlow.Statuses

    private let service: PermissionsService
    private var pollTimer: Timer?

    init(service: PermissionsService = PermissionsService()) {
        self.service = service
        let statuses = service.statuses()
        self.statuses = statuses
        // After the screen-recording relaunch, resume where the user left off instead of at Welcome.
        let started = UserDefaults.standard.bool(forKey: Self.startedKey)
        self.flow = started ? OnboardingFlow.resuming(statuses: statuses) : OnboardingFlow()
    }

    private static let startedKey = "hasStartedOnboarding"

    static var hasCompleted: Bool {
        UserDefaults.standard.bool(forKey: completedKey)
    }

    func startPolling() {
        pollTimer?.invalidate()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh()
            }
        }
    }

    func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func refresh() {
        statuses = service.statuses()
    }

    func status(_ permission: Permission) -> PermissionStatus {
        statuses[permission] ?? .notDetermined
    }

    func restart() {
        refresh()
        flow = OnboardingFlow()
    }

    func next() {
        UserDefaults.standard.set(true, forKey: Self.startedKey)
        refresh()
        flow.next(statuses: statuses)
        markCompletedIfDone()
    }

    func skip() {
        refresh()
        flow.skip(statuses: statuses)
        markCompletedIfDone()
    }

    func grant(_ permission: Permission) {
        Task {
            await service.request(permission)
            refresh()
        }
    }

    func openSettings(_ permission: Permission) {
        NSWorkspace.shared.open(service.settingsURL(permission))
    }

    /// macOS applies a screen-recording grant only after the app restarts.
    func quitAndReopen() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, _ in
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }

    private func markCompletedIfDone() {
        if flow.isDone {
            UserDefaults.standard.set(true, forKey: Self.completedKey)
        }
    }
}
