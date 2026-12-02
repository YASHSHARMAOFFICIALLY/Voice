import AppKit
import SwiftUI
import VoiceCore

enum ModelDownloadState: Equatable {
    case idle
    case downloading(Double)
    case cancelled
    case failed(String)
    case finished
}

/// Drives the onboarding window: polls permission statuses and advances `OnboardingFlow`.
@MainActor
final class OnboardingModel: ObservableObject {
    static let completedKey = SettingsKeys.hasCompletedOnboarding

    @Published private(set) var flow: OnboardingFlow
    @Published private(set) var statuses: OnboardingFlow.Statuses

    @Published private(set) var download: ModelDownloadState = .idle
    @Published private(set) var notesDownload: ModelDownloadState = .idle

    let models: ModelManager
    private let service: PermissionsService
    private var pollTimer: Timer?
    private var downloadTask: Task<Void, Never>?
    private var notesDownloadTask: Task<Void, Never>?

    init(
        service: PermissionsService = PermissionsService(),
        models: ModelManager = ModelManager(paths: .current(), llmDownloader: HubLLMDownloader())
    ) {
        self.service = service
        self.models = models
        let statuses = service.statuses()
        self.statuses = statuses
        let modelReady = models.isDownloaded(models.selectedVariant)
        // After the screen-recording relaunch, resume where the user left off instead of at Welcome.
        let started = UserDefaults.standard.bool(forKey: Self.startedKey)
        self.download = modelReady ? .finished : .idle
        let notesReady = models.isLLMDownloaded(models.selectedLLMVariant)
        self.notesDownload = notesReady ? .finished : .idle
        self.flow = started
            ? OnboardingFlow.resuming(statuses: statuses, modelReady: modelReady, notesModelReady: notesReady)
            : OnboardingFlow()
    }

    private static let startedKey = SettingsKeys.hasStartedOnboarding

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
        flow.next(statuses: statuses, modelReady: isModelReady, notesModelReady: isNotesModelReady)
        markCompletedIfDone()
    }

    func skip() {
        refresh()
        notesDownloadTask?.cancel()
        flow.skip(statuses: statuses, modelReady: isModelReady, notesModelReady: isNotesModelReady)
        markCompletedIfDone()
    }

    var isModelReady: Bool {
        models.isDownloaded(models.selectedVariant)
    }

    var canAdvance: Bool {
        flow.canAdvance(statuses: statuses, modelReady: download == .finished)
    }

    /// Starts the download, or resumes it: files fetched by a cancelled attempt are not fetched again.
    func startModelDownload() {
        guard downloadTask == nil else {
            return
        }
        download = .downloading(0)
        let variant = models.selectedVariant
        downloadTask = Task { [weak self, models] in
            do {
                try await models.download(variant) { fraction in
                    Task { @MainActor in
                        self?.reportDownloadProgress(fraction)
                    }
                }
                self?.finishDownload(.finished)
            } catch is CancellationError {
                self?.finishDownload(.cancelled)
            } catch {
                let cancelled = (error as? URLError)?.code == .cancelled || Task.isCancelled
                self?.finishDownload(cancelled ? .cancelled : .failed(error.localizedDescription))
            }
        }
    }

    var isNotesModelReady: Bool {
        models.isLLMDownloaded(models.selectedLLMVariant)
    }

    func startNotesModelDownload() {
        guard notesDownloadTask == nil else {
            return
        }
        notesDownload = .downloading(0)
        let variant = models.selectedLLMVariant
        notesDownloadTask = Task { [weak self, models] in
            do {
                try await models.downloadLLM(variant) { fraction in
                    Task { @MainActor in
                        self?.reportNotesProgress(fraction)
                    }
                }
                self?.finishNotesDownload(.finished)
            } catch {
                let cancelled = error is CancellationError
                    || (error as? URLError)?.code == .cancelled || Task.isCancelled
                self?.finishNotesDownload(cancelled ? .cancelled : .failed(error.localizedDescription))
            }
        }
    }

    func cancelNotesModelDownload() {
        notesDownloadTask?.cancel()
    }

    private func reportNotesProgress(_ fraction: Double) {
        if case .downloading = notesDownload {
            notesDownload = .downloading(fraction)
        }
    }

    private func finishNotesDownload(_ state: ModelDownloadState) {
        notesDownloadTask = nil
        notesDownload = state
    }

    func cancelModelDownload() {
        downloadTask?.cancel()
    }

    private func reportDownloadProgress(_ fraction: Double) {
        if case .downloading = download {
            download = .downloading(fraction)
        }
    }

    private func finishDownload(_ state: ModelDownloadState) {
        downloadTask = nil
        download = state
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
