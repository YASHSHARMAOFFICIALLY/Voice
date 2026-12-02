import Foundation
import SwiftUI
import VoiceCore

/// Starts and stops meeting recordings and hands finished recordings to the transcription pipeline.
@MainActor
final class MeetingController: ObservableObject {
    enum State: Equatable {
        case idle
        case recording
        case processing
    }

    static let shared = MeetingController()

    @Published private(set) var state: State = .idle
    @Published private(set) var meeting: Meeting?
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var lastError: String?
    @Published private(set) var levels = RecordingLevels()
    @Published private(set) var hasSystemTrack = false
    /// The live notes panel edits these; changes are saved one second after the last keystroke.
    @Published var title = "" {
        didSet { scheduleSave(oldValue != title) }
    }
    @Published var notes = "" {
        didSet { scheduleSave(oldValue != notes) }
    }
    /// The level meters are only refreshed while something is showing them.
    var isMeteringLevels = false {
        didSet { updateLevelTimer() }
    }

    static let autosaveDelay: Duration = .seconds(1)

    /// Resolved on first use, so creating the controller at launch does not open the database.
    private lazy var services = makeServices()
    private let makeServices: () -> AppServices
    private var session: RecordingSession?
    private var timer: Timer?
    private var levelTimer: Timer?
    private var liveTimer: Timer?
    private var saveTask: Task<Void, Never>?
    private var isLoadingFields = false
    private var processingCount = 0
    private var isChangingState = false

    init(services: @escaping @autoclosure () -> AppServices = .shared) {
        makeServices = services
    }

    var isRecording: Bool {
        state == .recording
    }

    var elapsedText: String {
        MeetingFormat.elapsed(elapsed)
    }

    /// The app the call is in, for display. Nil when the recording was started by hand.
    var sourceApp: String? {
        meeting?.sourceApp
    }

    func toggle() {
        if isRecording {
            stop()
        } else {
            start()
        }
    }

    /// The free plan's monthly allowance. Asked only at start: a recording in progress is never
    /// stopped.
    private func mayStartAnotherMeeting(_ store: MeetingStore) -> Bool {
        let used = (try? MeetingQuota().used(in: store)) ?? 0
        return FeatureGate.allows(
            .meetingRecording,
            tier: Licensing.tier,
            usage: Usage(meetingsThisMonth: used)
        )
    }

    /// Only ever called from a user action: a menu click or the "Record" button of a prompt.
    func start(sourceApp: String? = nil) {
        guard !isRecording, !isChangingState, let store = services.meetings else {
            return
        }
        guard mayStartAnotherMeeting(store) else {
            PaywallWindow.show(.meetingQuota)
            return
        }
        isChangingState = true
        lastError = nil
        let permissions = services.permissions
        let session = RecordingSession(
            paths: services.paths,
            store: store,
            mic: MicCapture(),
            system: SystemAudioCapture(),
            screenRecordingGranted: { permissions.status(.screenRecording) == .granted }
        )
        Task {
            defer { isChangingState = false }
            do {
                let meeting = try await session.start(
                    meetingID: UUID().uuidString,
                    title: MeetingFormat.defaultTitle(for: Date()),
                    sourceApp: sourceApp
                )
                self.session = session
                self.meeting = meeting
                isLoadingFields = true
                title = meeting.title
                notes = ""
                isLoadingFields = false
                hasSystemTrack = session.hasSystemTrack
                elapsed = 0
                state = .recording
                ConsentReminder.showIfEnabled()
                updateLevelTimer()
                startTimer(from: meeting.startedAt)
                startLiveTranscription(of: meeting.id)
                if UserDefaults.standard.bool(forKey: SettingsKeys.showLiveNotesWhenRecording) {
                    LiveNotesPanel.shared.show(meeting: self)
                }
                Log.app.notice("Recording started, system track: \(meeting.systemPath != nil)")
            } catch {
                lastError = "Could not start recording: \(error.localizedDescription)"
                Log.app.error("Recording failed to start: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    func stop() {
        guard isRecording, !isChangingState, let session else {
            return
        }
        isChangingState = true
        timer?.invalidate()
        timer = nil
        liveTimer?.invalidate()
        liveTimer = nil
        saveFieldsNow()
        Task {
            defer { isChangingState = false }
            do {
                let meeting = try await session.stop()
                try services.meetings?.updateStatus(meeting.id, to: .transcribing)
                Log.app.notice("Recording stopped")
                enqueueProcessing(meeting.id)
            } catch {
                lastError = "Could not save the recording: \(error.localizedDescription)"
                Log.app.error("Recording failed to stop: \(error.localizedDescription, privacy: .public)")
            }
            self.session = nil
            meeting = nil
            levels = RecordingLevels()
            updateLevelTimer()
            state = processingCount > 0 ? .processing : .idle
        }
    }

    /// Transcribes a meeting that is in `transcribing`. Without a downloaded model the meeting
    /// stays in `transcribing` and is picked up on a later launch.
    func enqueueProcessing(_ meetingID: String) {
        guard let processor = services.processor else {
            lastError = "Download the speech model to transcribe this meeting."
            return
        }
        processingCount += 1
        if !isRecording {
            state = .processing
        }
        Task {
            _ = try? await processor.process(meetingID)
            processingCount -= 1
            if processingCount == 0, state == .processing {
                state = .idle
            }
        }
    }

    private func scheduleSave(_ changed: Bool) {
        guard changed, !isLoadingFields, isRecording else {
            return
        }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.autosaveDelay)
            guard !Task.isCancelled else {
                return
            }
            self?.saveFieldsNow()
        }
    }

    /// Writes the title and rough notes to the meeting row.
    private func saveFieldsNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let meetingID = meeting?.id else {
            return
        }
        let fallback = meeting?.title ?? ""
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let newTitle = trimmed.isEmpty ? fallback : trimmed
        let newNotes = notes
        do {
            try services.meetings?.update(meetingID) { meeting in
                meeting.title = newTitle
                meeting.userNotes = newNotes
            }
        } catch {
            Log.storage.error("Saving notes failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func updateLevelTimer() {
        let wanted = isRecording && isMeteringLevels
        if wanted, levelTimer == nil {
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, let session = self.session else {
                        return
                    }
                    self.levels = session.levels
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            levelTimer = timer
        } else if !wanted {
            levelTimer?.invalidate()
            levelTimer = nil
        }
    }

    /// Every 30 s, transcribes what has been recorded so far at low priority, so that only the
    /// tail is left when the recording stops.
    private func startLiveTranscription(of meetingID: String) {
        liveTimer?.invalidate()
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.runLivePass(meetingID)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        liveTimer = timer
    }

    private func runLivePass(_ meetingID: String) {
        guard isRecording, meeting?.id == meetingID, let processor = services.processor else {
            return
        }
        try? session?.saveOffsets()
        guard PowerPolicy.liveTranscriptionNow() == .runNow else {
            Log.transcription.notice("Live transcription deferred to save power")
            return
        }
        Task.detached(priority: .utility) {
            await processor.transcribeLive(meetingID)
        }
    }

    private func startTimer(from start: Date) {
        timer?.invalidate()
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.elapsed = Date().timeIntervalSince(start)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }
}
