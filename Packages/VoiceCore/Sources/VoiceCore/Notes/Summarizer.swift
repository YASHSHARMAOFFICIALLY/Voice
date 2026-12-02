import Foundation

public enum SummarizerError: Error, Equatable, LocalizedError {
    case emptyTranscript

    public var errorDescription: String? {
        "There is no transcript to summarize."
    }
}

/// Writes `MeetingNotes` from a transcript. A transcript that fits one chunk takes one LLM call;
/// a longer one is summarized per chunk (map) and the partial notes are merged (reduce).
public struct Summarizer: Sendable {
    public static let temperature = 0.2
    public static let maxOutputTokens = 1500

    private let client: LLMClient
    private let maxChunkTokens: Int

    public init(client: LLMClient, maxChunkTokens: Int = TranscriptChunker.localMaxTokens) {
        self.client = client
        self.maxChunkTokens = maxChunkTokens
    }

    public func summarize(_ segments: [TranscriptSegment]) async throws -> MeetingNotes {
        let chunks = TranscriptChunker.chunks(segments, maxTokens: maxChunkTokens)
        guard let first = chunks.first else {
            throw SummarizerError.emptyTranscript
        }
        if chunks.count == 1 {
            return try await notes(system: Prompts.notesSystem, user: Prompts.notesUser(transcript: first))
        }
        var partials: [String] = []
        for (index, chunk) in chunks.enumerated() {
            try Task.checkCancellation()
            let user = Prompts.mapUser(chunk: chunk, index: index + 1, count: chunks.count)
            partials.append(try Self.encode(await notes(system: Prompts.mapSystem, user: user)))
        }
        return try await notes(system: Prompts.reduceSystem, user: Prompts.reduceUser(partials: partials))
    }

    /// One call, plus exactly one retry carrying the parser's reason when the reply is unusable.
    private func notes(system: String, user: String) async throws -> MeetingNotes {
        let reply = try await client.complete(request(system: system, user: user))
        do {
            return try NotesParser.parse(reply)
        } catch let error as NotesParseError {
            Log.notes.notice("Notes reply rejected, retrying once: \(error.reason, privacy: .public)")
            let retryUser = user + Prompts.retrySuffix(reason: error.reason)
            return try NotesParser.parse(try await client.complete(request(system: system, user: retryUser)))
        }
    }

    private func request(system: String, user: String) -> LLMRequest {
        LLMRequest(
            system: system,
            user: user,
            maxTokens: Self.maxOutputTokens,
            temperature: Self.temperature,
            wantsJSON: true
        )
    }

    static func encode(_ notes: MeetingNotes) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(bytes: try encoder.encode(notes), encoding: .utf8) ?? "{}"
    }
}
