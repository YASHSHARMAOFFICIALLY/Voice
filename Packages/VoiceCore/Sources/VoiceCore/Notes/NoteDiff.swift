import Foundation

/// Tells the user's own lines apart from the lines the AI added, so the UI can grey the latter.
public enum NoteDiff {
    public struct Line: Equatable, Sendable {
        public let text: String
        public let isAIAdded: Bool

        public init(text: String, isAIAdded: Bool) {
            self.text = text
            self.isAIAdded = isAIAdded
        }
    }

    /// A line as it is compared: without surrounding whitespace.
    static func key(_ line: Substring) -> String {
        line.trimmingCharacters(in: .whitespaces)
    }

    /// The user's non-empty lines, trimmed, in order.
    public static func userLines(_ userNotes: String) -> [String] {
        userNotes.split(whereSeparator: \.isNewline).map(key).filter { !$0.isEmpty }
    }

    /// The user lines that `output` does not contain. A line the user wrote twice must appear twice.
    public static func missingUserLines(in output: String, userNotes: String) -> [String] {
        var available = counts(output)
        return userLines(userNotes).filter { line in
            guard let count = available[line], count > 0 else {
                return true
            }
            available[line] = count - 1
            return false
        }
    }

    /// Every line of `output`, marked AI-added unless it is one of the user's lines. Blank lines
    /// are never marked.
    public static func mark(output: String, userNotes: String) -> [Line] {
        var remaining = counts(userNotes)
        return output.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { line in
            let key = key(line)
            if key.isEmpty {
                return Line(text: String(line), isAIAdded: false)
            }
            if let count = remaining[key], count > 0 {
                remaining[key] = count - 1
                return Line(text: String(line), isAIAdded: false)
            }
            return Line(text: String(line), isAIAdded: true)
        }
    }

    private static func counts(_ text: String) -> [String: Int] {
        var counts: [String: Int] = [:]
        for line in text.split(whereSeparator: \.isNewline).map(key) where !line.isEmpty {
            counts[line, default: 0] += 1
        }
        return counts
    }
}
