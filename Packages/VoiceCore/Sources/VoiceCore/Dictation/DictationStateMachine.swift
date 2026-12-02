import Foundation

/// How the dictation key works.
public enum DictationTrigger: String, CaseIterable, Sendable {
    /// Key down starts, key up stops.
    case hold
    /// One press starts, the next press stops.
    case toggle
}

/// The dictation flow as a pure state machine: feed it events, perform the effects it returns.
public struct DictationStateMachine: Equatable, Sendable {
    public enum State: Equatable, Sendable {
        case idle
        case recording(since: Date)
        case transcribing
        case inserting
        case error(String)
    }

    public enum Event: Equatable, Sendable {
        case keyDown(at: Date)
        case keyUp(at: Date)
        case escape
        /// A clock tick while recording, used for the maximum duration.
        case tick(at: Date)
        /// The transcriber finished; an empty text means nothing was said.
        case transcribed(String)
        case inserted
        case failed(String)
    }

    public enum Effect: Equatable, Sendable {
        case startRecording
        /// Stop the recorder and transcribe what it captured.
        case stopAndTranscribe
        /// Stop the recorder and throw the audio away.
        case discardRecording
        /// Drop the transcription that is in flight.
        case cancelTranscription
        case insert(String)
        case showError(String)
    }

    public static let minimumDuration: TimeInterval = 0.3
    public static let maximumDuration: TimeInterval = 5 * 60

    public private(set) var state: State = .idle
    public var trigger: DictationTrigger

    public init(trigger: DictationTrigger = .hold) {
        self.trigger = trigger
    }

    public var isRecording: Bool {
        if case .recording = state {
            return true
        }
        return false
    }

    /// Events a state does not list are ignored: key presses while transcribing or inserting, a
    /// key up in toggle mode, ticks outside a recording, and late results after a cancel.
    public mutating func handle(_ event: Event) -> [Effect] {
        switch state {
        case .idle, .error:
            return handleResting(event)
        case .recording(let since):
            return handleRecording(event, since: since)
        case .transcribing:
            return handleTranscribing(event)
        case .inserting:
            return handleInserting(event)
        }
    }

    private mutating func handleResting(_ event: Event) -> [Effect] {
        switch event {
        case .keyDown(let time):
            state = .recording(since: time)
            return [.startRecording]
        case .escape:
            state = .idle
            return []
        default:
            return []
        }
    }

    private mutating func handleRecording(_ event: Event, since: Date) -> [Effect] {
        switch event {
        case .keyUp(let time) where trigger == .hold:
            return stopRecording(since: since, at: time)
        case .keyDown(let time) where trigger == .toggle:
            return stopRecording(since: since, at: time)
        case .tick(let time) where time.timeIntervalSince(since) >= Self.maximumDuration:
            state = .transcribing
            return [.stopAndTranscribe]
        case .escape:
            state = .idle
            return [.discardRecording]
        case .failed(let message):
            state = .error(message)
            return [.discardRecording, .showError(message)]
        default:
            return []
        }
    }

    private mutating func handleTranscribing(_ event: Event) -> [Effect] {
        switch event {
        case .transcribed(let text):
            guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                state = .idle
                return []
            }
            state = .inserting
            return [.insert(text)]
        case .escape:
            state = .idle
            return [.cancelTranscription]
        case .failed(let message):
            state = .error(message)
            return [.showError(message)]
        default:
            return []
        }
    }

    private mutating func handleInserting(_ event: Event) -> [Effect] {
        switch event {
        case .inserted:
            state = .idle
            return []
        case .failed(let message):
            state = .error(message)
            return [.showError(message)]
        default:
            return []
        }
    }

    private mutating func stopRecording(since: Date, at time: Date) -> [Effect] {
        if time.timeIntervalSince(since) < Self.minimumDuration {
            state = .idle
            return [.discardRecording]
        }
        state = .transcribing
        return [.stopAndTranscribe]
    }
}
