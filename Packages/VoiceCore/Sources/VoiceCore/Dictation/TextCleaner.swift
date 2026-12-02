import Foundation

/// Tidies dictated text with fixed rules, no LLM. The rules run in the order of `clean(_:)`.
///
/// Words such as "like", "so" and "you know" are kept: removing them can change the meaning.
/// Idioms and vocabulary are never rewritten.
public struct TextCleaner: Sendable {
    /// Spoken form → written form, e.g. `["voice app": "Voice"]`. Matched as whole words, ignoring case.
    public var replacements: [String: String]

    public init(replacements: [String: String] = [:]) {
        self.replacements = replacements
    }

    public func clean(_ input: String) -> String {
        // Replacements are matched first, so that "c plus plus" is found before repeats collapse.
        // Each match becomes a placeholder that the rules below leave alone; the written form goes
        // in at the end, exactly as the user typed it.
        let ordered = orderedReplacements
        var text = Self.collapseWhitespace(input)
        for (index, pair) in ordered.enumerated() {
            text = Self.replace(text, Self.wholeWord(pair.spoken), Self.placeholder(index))
        }
        text = Self.removeFillers(text)
        text = Self.collapseRepeats(text)
        text = Self.applyScratchThat(text)
        text = Self.applySpokenBreaks(text)
        text = Self.punctuate(text)
        for (index, pair) in ordered.enumerated() {
            text = text.replacingOccurrences(of: Self.placeholder(index), with: pair.written)
        }
        return text
    }

    /// Longest first, so "voice app pro" wins over "voice app".
    private var orderedReplacements: [(spoken: String, written: String)] {
        replacements
            .map { (spoken: $0.key.trimmingCharacters(in: .whitespaces), written: $0.value) }
            .filter { !$0.spoken.isEmpty }
            .sorted { ($0.spoken.count, $0.spoken) > ($1.spoken.count, $1.spoken) }
    }

    /// Private-use characters, which no rule treats as a letter.
    private static func placeholder(_ index: Int) -> String {
        "\u{E000}\(index)\u{E001}"
    }

    private static func wholeWord(_ text: String) -> String {
        "(?<![\\w])" + NSRegularExpression.escapedPattern(for: text) + "(?![\\w])"
    }

    // MARK: Rules

    static func collapseWhitespace(_ text: String) -> String {
        // Line breaks are kept; only the spaces around them go.
        let spaced = replace(text, "[^\\S\\n]+", " ")
        return replace(spaced, " ?\\n ?", "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Fillers standing alone. The lookarounds keep them inside words, URLs and hyphenated terms.
    private static let filler = "(?<![\\w'’\\-./@])(?:um+|uh+|erm+|er|ah+|hmm+)(?![\\w'’\\-/@]|\\.\\w)"

    static func removeFillers(_ text: String) -> String {
        // A filler that is a whole sentence ("Um. Right.") goes together with its full stop.
        var result = text
        while let match = result.range(
            of: "(?:^|(?<=[.!?]\\s))\(filler)[.,!?]?\\s*",
            options: [.regularExpression, .caseInsensitive]
        ) {
            // The next word now starts the sentence.
            result = result[..<match.lowerBound] + capitalizeFirst(String(result[match.upperBound...]))
        }
        result = replace(result, "\\s*\(filler),?", "")
        result = replace(result, ",\\s*([.!?])", "$1")
        result = replace(result, "^[\\s,.;:]+", "")
        return collapseWhitespace(result)
    }

    /// "I I think" → "I think". Numbers are left alone ("20 20").
    static func collapseRepeats(_ text: String) -> String {
        replace(text, "\\b([a-z'’]+)(?:\\s+\\1\\b)+", "$1")
    }

    /// "scratch that" deletes itself and the sentence before it.
    static func applyScratchThat(_ text: String) -> String {
        var result = text
        while let match = result.range(
            of: "\\bscratch that\\b[,.!?]?\\s*",
            options: [.regularExpression, .caseInsensitive]
        ) {
            var before = String(result[..<match.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            // Drop the punctuation that ends the sentence being deleted.
            while let last = before.last, ".!?,;:".contains(last) {
                before.removeLast()
            }
            var kept = ""
            if let end = before.range(of: "[.!?](?=\\s)|\\n", options: [.regularExpression, .backwards]) {
                kept = String(before[..<end.upperBound])
            }
            var rest = String(result[match.upperBound...])
            if let first = rest.first, kept.isEmpty || kept.last != "\n" {
                rest = first.uppercased() + rest.dropFirst()
            }
            let separator = kept.isEmpty || kept.hasSuffix("\n") || rest.isEmpty ? "" : " "
            result = kept + separator + rest
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// Spoken "new line" and "new paragraph" become line breaks.
    static func applySpokenBreaks(_ text: String) -> String {
        var result = replace(text, "[,.]?\\s*\\bnew paragraph\\b[,.]?\\s*", "\n\n")
        result = replace(result, "[,.]?\\s*\\bnew line\\b[,.]?\\s*", "\n")
        return result
    }

    /// Per line: no space before punctuation, a capital first letter, and terminal punctuation.
    static func punctuate(_ text: String) -> String {
        let lines = text.components(separatedBy: "\n").map { raw -> String in
            var line = replace(raw.trimmingCharacters(in: .whitespaces), "\\s+([,.;:!?])(?=\\s|$)", "$1")
            guard !line.isEmpty else {
                return line
            }
            line = capitalizeFirst(line)
            while let last = line.last, ",;:".contains(last) {
                line.removeLast()
            }
            if let last = line.last, !".!?…".contains(last) {
                line += "."
            }
            return line
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Leaves a first word alone when it is a URL or has its own casing ("iPhone", "example.com").
    private static func capitalizeFirst(_ line: String) -> String {
        guard let first = line.first, first.isLowercase else {
            return line
        }
        let word = line.prefix { !$0.isWhitespace }
        let isSpecial = word.contains("://") || word.contains("@")
            || word.dropFirst().contains { $0.isUppercase }
            || word.dropLast().contains(".")
        return isSpecial ? line : first.uppercased() + line.dropFirst()
    }

    private static func replace(_ text: String, _ pattern: String, _ template: String) -> String {
        text.replacingOccurrences(
            of: pattern,
            with: template,
            options: [.regularExpression, .caseInsensitive]
        )
    }
}
