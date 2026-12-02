import AppKit
import Foundation
import VoiceCore

/// Runs the dictation flow: hotkey → recorder → transcriber → cleaner → rewrite → inserter.
///
/// Hotkey events go into the state machine, and its effects are carried out here.
@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()
    static let triggerKey = SettingsKeys.dictationTrigger

    @Published private(set) var machine = DictationStateMachine()
    private let hud = DictationHUD.shared
    private let recorder = DictationRecorder()
    private let inserter = TextInserter()
    private let services = AppServices.shared
    private var tick: Timer?
    private var work: Task<Void, Never>?
    /// What the current dictation has produced so far, for the history row.
    private var pending: Dictation?

    /// Allocates audio resources so the first key press starts recording quickly.
    func prepare() {
        recorder.prepare()
        recorder.onLevel = { [weak self] level in
            Task { @MainActor in self?.hud.model.push(level: level) }
        }
    }

    func keyDown() {
        if machine.state == .idle || machine.state.isError {
            let stored = UserDefaults.standard.string(forKey: Self.triggerKey)
            machine = DictationStateMachine(trigger: stored.flatMap(DictationTrigger.init) ?? .hold)
        }
        send(.keyDown(at: Date()))
    }

    func keyUp() {
        send(.keyUp(at: Date()))
    }

    func cancel() {
        send(.escape)
    }

    /// Inserts the most recent dictation again at the cursor.
    func pasteLast() {
        guard machine.state == .idle || machine.state.isError,
              let text = try? services.dictations?.latest()?.finalText else {
            return
        }
        Task {
            // Let the menu close and the previous app take focus back.
            try? await Task.sleep(for: .milliseconds(150))
            await paste(text)
        }
    }

    private func send(_ event: DictationStateMachine.Event) {
        for effect in machine.handle(event) {
            perform(effect)
        }
    }

    private func perform(_ effect: DictationStateMachine.Effect) {
        switch effect {
        case .startRecording:
            startRecording()
        case .stopAndTranscribe:
            stopAndTranscribe()
        case .discardRecording:
            stopTick()
            recorder.stop()
            hud.hide()
        case .cancelTranscription:
            work?.cancel()
            work = nil
            pending = nil
            hud.hide()
        case .insert(let text):
            work = Task { [weak self] in
                await self?.insert(text)
            }
        case .showError(let message):
            Log.dictation.error("Dictation failed: \(message, privacy: .public)")
            hud.show(.message(message))
            hud.hide(after: 2.5)
        }
    }

    private func startRecording() {
        guard services.dictationTranscriber != nil else {
            send(.failed("Download a speech model first"))
            return
        }
        do {
            try recorder.start()
        } catch {
            send(.failed("Microphone unavailable"))
            return
        }
        hud.model.mode = DictationMode.load().title
        hud.show(.listening)
        hud.playSound(start: true)
        // Stops the recording at the five-minute limit.
        tick = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.send(.tick(at: Date())) }
        }
    }

    private func stopTick() {
        tick?.invalidate()
        tick = nil
    }

    /// Unloads the Whisper model once dictation has been idle for the "keep warm" time.
    private func scheduleUnload() {
        unloadTask?.cancel()
        let minutes = max(1, UserDefaults.standard.integer(forKey: SettingsKeys.keepModelWarmMinutes))
        unloadTask = Task { [services] in
            try? await Task.sleep(for: .seconds(minutes * 60))
            // A meeting being recorded or transcribed still needs the model.
            guard !Task.isCancelled, MeetingController.shared.state == .idle else {
                return
            }
            await services.unloadTranscriber()
            Log.dictation.notice("Speech model unloaded after \(minutes) idle minutes")
        }
    }

    private var unloadTask: Task<Void, Never>?

    private func stopAndTranscribe() {
        stopTick()
        scheduleUnload()
        let keyUp = Date()
        keyUpDate = keyUp
        let samples = recorder.stop()
        hud.show(.transcribing)
        hud.playSound(start: false)
        let mode = DictationMode.load()
        let durationMs = Int(Double(samples.count) / DictationRecorder.sampleRate * 1000)
        let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        guard let transcriber = services.dictationTranscriber else {
            send(.failed("Download a speech model first"))
            return
        }
        let rewriter = services.rewriter
        let options = Vocabulary.transcriptionOptions()
        work = Task { [weak self] in
            do {
                let segments = try await transcriber.transcribe(samples: samples, options: options)
                let raw = segments.map { $0.text.trimmingCharacters(in: .whitespaces) }
                    .joined(separator: " ")
                let transcribed = Date()
                let result = await rewriter.rewrite(raw, mode: mode)
                // Timings only; never the text.
                Log.dictation.notice("""
                    Dictation stages: transcribed \(Self.ms(keyUp, transcribed)) ms, \
                    cleaned \(Self.ms(keyUp, Date())) ms after key-up
                    """)
                guard !Task.isCancelled, let self else {
                    return
                }
                self.pending = Dictation(
                    rawText: raw,
                    finalText: result.text,
                    mode: mode.rawValue,
                    appBundleId: app,
                    durationMs: durationMs
                )
                self.rewriteSkipped = result.rewriteSkipped
                if result.text.isEmpty {
                    self.hud.hide()
                }
                self.send(.transcribed(result.text))
            } catch {
                guard !Task.isCancelled else {
                    return
                }
                self?.send(.failed("Transcription failed"))
            }
        }
    }

    private var rewriteSkipped = false
    private var keyUpDate: Date?

    private static func ms(_ from: Date, _ to: Date) -> Int {
        Int(to.timeIntervalSince(from) * 1000)
    }

    private func insert(_ text: String) async {
        let result = await paste(text)
        if var pending {
            if result == .pasted, let keyUpDate, let pasted = inserter.lastPasteDate {
                pending.latencyMs = Self.ms(keyUpDate, pasted)
                Log.dictation.notice("Dictation stages: inserted \(pending.latencyMs ?? 0) ms after key-up")
            }
            do {
                if UserDefaults.standard.bool(forKey: SettingsKeys.dictationHistoryEnabled) {
                    try services.dictations?.insert(pending)
                }
            } catch {
                Log.storage.error("Cannot save dictation: \(error.localizedDescription, privacy: .public)")
            }
        }
        pending = nil
        if result != nil {
            send(.inserted)
        }
    }

    /// Pastes and updates the HUD. Returns nil when the insert was refused.
    @discardableResult
    private func paste(_ text: String) async -> TextInsertionResult? {
        do {
            let result = try await inserter.insert(text)
            if let notice = result.notice ?? (rewriteSkipped ? RewriteResult.skippedNotice : nil) {
                hud.show(.message(notice))
                hud.hide(after: 2)
            } else {
                hud.hide()
            }
            rewriteSkipped = false
            return result
        } catch {
            rewriteSkipped = false
            send(.failed(error.localizedDescription))
            return nil
        }
    }
}

private extension DictationStateMachine.State {
    var isError: Bool {
        if case .error = self {
            return true
        }
        return false
    }
}
