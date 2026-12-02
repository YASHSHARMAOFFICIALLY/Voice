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

    private let services: AppServices
    private var session: RecordingSession?
    private var timer: Timer?
    private var processingCount = 0
    private var isChangingState = false

    init(services: AppServices = .shared) {
        self.services = services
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

    /// Only ever called from a user action: a menu click or the "Record" button of a prompt.
    func start(sourceApp: String? = nil) {
        guard !isRecording, !isChangingState, let store = services.meetings else {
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
                elapsed = 0
                state = .recording
                startTimer(from: meeting.startedAt)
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
