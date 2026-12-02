import Foundation

/// Every prompt sent to an LLM. Bump `promptVersion` whenever the wording changes.
public enum Prompts {
    public static let promptVersion = 1

    static let notesSchema = """
        {"title": "short meeting title", "summary": ["key point"], "decisions": ["decision made"], \
        "actionItems": [{"text": "what to do", "owner": "name or null", "due": "date or null"}]}
        """

    static let notesRules = """
        Rules:
        - Write in the same language as the transcript.
        - Use only what the transcript says. Do not invent facts, names, numbers or dates.
        - Set "owner" only if the transcript says aloud who will do it; otherwise use null. \
        Set "due" only if a date or deadline was said; otherwise use null.
        - At most 20 items per list. No empty strings. Use [] for a list with nothing in it.
        - Reply with one JSON object only, in exactly this shape, with no text around it:
        \(notesSchema)
        """

    public static let notesSystem = """
        You write meeting notes from a transcript. Lines look like "[mm:ss] Speaker: text". \
        "You" is the person who recorded the meeting.
        \(notesRules)
        """

    public static let mapSystem = """
        You write partial meeting notes from one part of a longer transcript. Lines look like \
        "[mm:ss] Speaker: text". "You" is the person who recorded the meeting. Cover only this part.
        \(notesRules)
        """

    public static let reduceSystem = """
        You merge partial meeting notes, given in meeting order as JSON objects, into one set of \
        notes for the whole meeting. Combine duplicates, keep every distinct decision and action \
        item, and write one title for the whole meeting.
        \(notesRules)
        """

    public static func notesUser(transcript: String) -> String {
        "Transcript:\n\(transcript)"
    }

    public static func mapUser(chunk: String, index: Int, count: Int) -> String {
        "Part \(index) of \(count) of the transcript:\n\(chunk)"
    }

    public static func reduceUser(partials: [String]) -> String {
        let parts = partials.enumerated().map { "Part \($0.offset + 1):\n\($0.element)" }
        return "Partial notes:\n" + parts.joined(separator: "\n\n")
    }

    /// Appended to the user prompt for the single retry after an unusable reply.
    public static func retrySuffix(reason: String) -> String {
        "\n\nYour previous reply could not be used: \(reason) Reply again with the JSON object only."
    }
}
