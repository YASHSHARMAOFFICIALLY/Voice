import Foundation
import VoiceCore

/// Runs the dictation flow: hotkey events go into the state machine, and its effects are carried out
/// here.
@MainActor
final class DictationController: ObservableObject {
    static let shared = DictationController()

    @Published private(set) var machine = DictationStateMachine()
    private let hud = DictationHUD.shared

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
            hud.show(.listening)
            hud.playSound(start: true)
        case .stopAndTranscribe:
            Log.dictation.notice("Dictation recording stopped")
            hud.show(.transcribing)
            hud.playSound(start: false)
            // The recorder and transcriber are wired in M7.9; until then nothing was captured.
            send(.transcribed(""))
            hud.hide()
        case .discardRecording:
            Log.dictation.notice("Dictation recording discarded")
            hud.hide()
        case .cancelTranscription:
            Log.dictation.notice("Dictation cancelled")
            hud.hide()
        case .insert:
            send(.inserted)
            hud.hide()
        case .showError(let message):
            Log.dictation.error("Dictation failed: \(message, privacy: .public)")
            hud.show(.message(message))
            hud.hide(after: 2.5)
        }
    }
}
