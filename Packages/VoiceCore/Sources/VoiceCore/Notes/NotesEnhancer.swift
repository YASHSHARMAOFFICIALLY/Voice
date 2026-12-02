import Foundation

/// Expands the user's rough notes with details from the transcript, keeping every line the user
/// wrote exactly as written.
public struct NotesEnhancer: Sendable {
    public static let temperature = 0.2
    public static let maxOutputTokens = 1500
    public static let fallbackHeading = "## From the transcript"

    private let client: LLMClient
    private let maxTranscriptTokens: Int

    public init(client: LLMClient, maxTranscriptTokens: Int = TranscriptChunker.localMaxTokens) {
        self.client = client
        self.maxTranscriptTokens = maxTranscriptTokens
    }

    /// Returns Markdown. Empty user notes return an empty string without calling the LLM.
    ///
    /// A transcript too long for one request is replaced by `notes`, the meeting's summary, as the
    /// source of details. Without a summary only the first part of the transcript is used.
    public func enhance(
        userNotes: String,
        segments: [TranscriptSegment],
        notes: MeetingNotes? = nil
    ) async throws -> String {
        guard !NoteDiff.userLines(userNotes).isEmpty else {
            return ""
        }
        let user = Prompts.enhanceUser(userNotes: userNotes, source: try source(segments, notes: notes))
        let request = LLMRequest(
            system: Prompts.enhanceSystem,
            user: user,
            maxTokens: Self.maxOutputTokens,
            temperature: Self.temperature,
            wantsJSON: false
        )
        let reply = Self.stripFence(try await client.complete(request))
        return Self.validated(reply, userNotes: userNotes)
    }

    private func source(_ segments: [TranscriptSegment], notes: MeetingNotes?) throws -> String {
        let chunks = TranscriptChunker.chunks(segments, maxTokens: maxTranscriptTokens)
        if chunks.count > 1, let notes {
            return "Summary of the meeting:\n" + (try Summarizer.encode(notes))
        }
        return "Transcript:\n" + (chunks.first ?? "")
    }

    /// The reply if it kept every user line; otherwise the user's notes untouched, followed by the
    /// AI's lines under "## From the transcript".
    static func validated(_ reply: String, userNotes: String) -> String {
        if NoteDiff.missingUserLines(in: reply, userNotes: userNotes).isEmpty {
            return reply
        }
        Log.notes.notice("Enhanced notes dropped a user line; using the fallback layout")
        let added = NoteDiff.mark(output: reply, userNotes: userNotes)
            .filter(\.isAIAdded)
            .map(\.text)
        let kept = userNotes.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !added.isEmpty else {
            return kept
        }
        return kept + "\n\n" + fallbackHeading + "\n" + added.joined(separator: "\n")
    }

    /// Drops a Markdown code fence wrapped around the whole reply.
    static func stripFence(_ reply: String) -> String {
        var lines = reply.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        if lines.count >= 2, lines[0].hasPrefix("```"), lines[lines.count - 1].hasPrefix("```") {
            lines.removeFirst()
            lines.removeLast()
        }
        return lines.joined(separator: "\n")
    }
}
