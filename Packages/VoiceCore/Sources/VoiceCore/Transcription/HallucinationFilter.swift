import Foundation

/// Removes text that Whisper invents on silence, noise or music.
public struct HallucinationFilter: Sendable {
    /// Segments above this no-speech probability and below `minAvgLogprob` are dropped.
    public var maxNoSpeechProb = 0.6
    public var minAvgLogprob = -1.0
    /// A phrase must repeat at least this many times in a row to count as a loop.
    public var minRepetitions = 4
    /// The shortest phrase, in words, that counts as a loop.
    public var minPhraseWords = 3

    /// Phrases Whisper emits on silence. Dropped only when the whole segment is the phrase (or starts
    /// with it, for the prefix phrases) and the segment is low-confidence.
    static let silencePhrases = ["thank you for watching", "thanks for watching", "thank you", "you"]
    static let silencePrefixes = ["subtitles by", "thank you for watching", "thanks for watching"]

    public init() {}

    public func filter(_ segments: [RawSegment]) -> [RawSegment] {
        let kept = segments.compactMap { segment -> RawSegment? in
            var cleaned = segment
            cleaned.text = collapseRepetitions(segment.text.trimmingCharacters(in: .whitespacesAndNewlines))
            return shouldDrop(cleaned) ? nil : cleaned
        }
        return collapseRepeatedSegments(kept)
    }

    func shouldDrop(_ segment: RawSegment) -> Bool {
        if segment.text.isEmpty || Self.isTagOnly(segment.text) {
            return true
        }
        if segment.noSpeechProb > maxNoSpeechProb && segment.avgLogprob < minAvgLogprob {
            return true
        }
        return isLowConfidence(segment) && Self.isSilencePhrase(segment.text)
    }

    func isLowConfidence(_ segment: RawSegment) -> Bool {
        segment.noSpeechProb > 0.5 || segment.avgLogprob < -0.7
    }

    /// True for text made only of bracketed tags such as `[BLANK_AUDIO]`, `(silence)` or `[MUSIC]`.
    static func isTagOnly(_ text: String) -> Bool {
        let pattern = #"^(\s*(\[[^\]]*\]|\([^)]*\)|<\|[^|]*\|>|♪+)\s*)+$"#
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    static func isSilencePhrase(_ text: String) -> Bool {
        let normalized = normalize(text)
        return silencePhrases.contains(normalized) || silencePrefixes.contains { normalized.hasPrefix($0) }
    }

    /// Lowercased words without punctuation, joined by single spaces.
    static func normalize(_ text: String) -> String {
        words(text).map(normalizeWord).filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func normalizeWord(_ word: String) -> String {
        word.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// Collapses a phrase of `minPhraseWords` or more words repeated `minRepetitions` or more times
    /// in a row to a single copy.
    func collapseRepetitions(_ text: String) -> String {
        let words = Self.words(text)
        let keys = words.map(Self.normalizeWord)
        guard words.count >= minPhraseWords * minRepetitions else {
            return text
        }
        var output: [String] = []
        var index = 0
        var changed = false
        while index < words.count {
            if let loop = loopLength(in: keys, at: index) {
                output.append(contentsOf: words[index..<(index + loop.phrase)])
                index += loop.phrase * loop.count
                changed = true
            } else {
                output.append(words[index])
                index += 1
            }
        }
        return changed ? output.joined(separator: " ") : text
    }

    private func loopLength(in keys: [String], at start: Int) -> (phrase: Int, count: Int)? {
        let remaining = keys.count - start
        guard remaining >= minPhraseWords * minRepetitions else {
            return nil
        }
        for phrase in minPhraseWords...(remaining / minRepetitions) {
            let first = keys[start..<(start + phrase)]
            var count = 1
            while start + (count + 1) * phrase <= keys.count,
                  keys[(start + count * phrase)..<(start + (count + 1) * phrase)].elementsEqual(first) {
                count += 1
            }
            if count >= minRepetitions {
                return (phrase, count)
            }
        }
        return nil
    }

    /// The same loop can also arrive as one segment per repetition.
    private func collapseRepeatedSegments(_ segments: [RawSegment]) -> [RawSegment] {
        var output: [RawSegment] = []
        var index = 0
        while index < segments.count {
            let key = Self.normalize(segments[index].text)
            var end = index + 1
            while end < segments.count, Self.normalize(segments[end].text) == key {
                end += 1
            }
            let isLoop = end - index >= minRepetitions && Self.words(key).count >= minPhraseWords
            output.append(contentsOf: isLoop ? [segments[index]] : Array(segments[index..<end]))
            index = end
        }
        return output
    }
}
