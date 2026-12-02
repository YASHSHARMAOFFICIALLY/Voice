import Foundation

/// Formats a transcript for the LLM and splits it into chunks that fit a token budget.
public enum TranscriptChunker {
    public static let cloudMaxTokens = 6000
    public static let localMaxTokens = 2500

    /// A rough estimate: one token per four characters, rounded up.
    public static func estimatedTokens(_ text: String) -> Int {
        (text.count + 3) / 4
    }

    /// `mm:ss` for a position in the recording.
    public static func timestamp(ms: Int) -> String {
        let seconds = max(0, ms) / 1000
        return String(format: "%02d:%02d", seconds / 60, seconds % 60)
    }

    /// `[mm:ss] Speaker: text`. Minutes keep counting past 59, so a 2-hour mark reads `[120:00]`.
    public static func line(_ segment: TranscriptSegment) -> String {
        let stamp = timestamp(ms: segment.startMs)
        let text = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return "[\(stamp)] \(segment.speaker): \(text)"
    }

    /// The whole transcript, one line per segment.
    public static func format(_ segments: [TranscriptSegment]) -> String {
        segments.map(line).joined(separator: "\n")
    }

    /// Splits at segment boundaries into chunks of at most `maxTokens`. Joining the chunks with a
    /// newline gives back `format(segments)`. A single segment longer than the budget is never
    /// split; it becomes a chunk of its own.
    public static func chunks(_ segments: [TranscriptSegment], maxTokens: Int) -> [String] {
        var chunks: [String] = []
        var current = ""
        for text in segments.map(line) {
            if current.isEmpty {
                current = text
            } else if estimatedTokens(current + "\n" + text) <= maxTokens {
                current += "\n" + text
            } else {
                chunks.append(current)
                current = text
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }
}
