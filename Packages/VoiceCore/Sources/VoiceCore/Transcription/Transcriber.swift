import Foundation

/// One piece of recognized speech, as the model returned it. Times are relative to the start of the
/// audio that was transcribed.
public struct RawSegment: Equatable, Sendable {
    public var startMs: Int
    public var endMs: Int
    public var text: String
    public var avgLogprob: Double
    public var noSpeechProb: Double

    public init(startMs: Int, endMs: Int, text: String, avgLogprob: Double = 0, noSpeechProb: Double = 0) {
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
        self.avgLogprob = avgLogprob
        self.noSpeechProb = noSpeechProb
    }
}

public struct TranscriptionOptions: Equatable, Sendable {
    /// A two-letter language code such as "en". `nil` lets the model detect the language.
    public var language: String?
    /// Names and terms to bias recognition toward. Empty until custom vocabulary exists (M8.5).
    public var vocabulary: [String]

    public init(language: String? = nil, vocabulary: [String] = []) {
        self.language = language
        self.vocabulary = vocabulary
    }
}

public protocol Transcriber: Sendable {
    /// Transcribes a whole audio file of any sample rate and channel count.
    func transcribe(fileURL: URL, options: TranscriptionOptions) async throws -> [RawSegment]
    /// Transcribes 16 kHz mono samples.
    func transcribe(samples: [Float], options: TranscriptionOptions) async throws -> [RawSegment]
}
