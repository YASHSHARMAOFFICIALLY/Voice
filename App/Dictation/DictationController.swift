import Foundation
import VoiceCore

/// Runs the dictation flow: hotkey events go into the state machine, and its effects are carried out
/// here.
@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()

    @Published private(set) var machine = DictationStateMachine()

    func keyDown() {
        send(.keyDown(at: Date()))
    }

    func keyUp() {
        send(.keyUp(at: Date()))
    }

    func cancel() {
        send(.escape)
    }

    private func send(_ event: DictationStateMachine.Event) {
        for effect in machine.handle(event) {
            perform(effect)
        }
    }

    private func perform(_ effect: DictationStateMachine.Effect) {
        switch effect {
        case .startRecording:
            Log.dictation.notice("Dictation recording started")
        case .stopAndTranscribe:
            Log.dictation.notice("Dictation recording stopped")
            // The recorder and transcriber are wired in M7.9; until then nothing was captured.
            send(.transcribed(""))
        case .discardRecording:
            Log.dictation.notice("Dictation recording discarded")
        case .cancelTranscription:
            Log.dictation.notice("Dictation cancelled")
        case .insert:
            send(.inserted)
        case .showError(let message):
            Log.dictation.error("Dictation failed: \(message, privacy: .public)")
        }
    }
}
