import Foundation

/// One line of the final transcript. Times are relative to the start of the meeting.
public struct TranscriptSegment: Equatable, Sendable {
    public static let you = "You"
    public static let others = "Others"

    public var speaker: String
    public var startMs: Int
    public var endMs: Int
    public var text: String

    public init(speaker: String, startMs: Int, endMs: Int, text: String) {
        self.speaker = speaker
        self.startMs = startMs
        self.endMs = endMs
        self.text = text
    }
}

/// Combines the microphone and system tracks into one transcript.
public struct TranscriptMerger: Sendable {
    /// A mic segment is an echo when at least this share of it overlaps a system segment in time…
    public var minOverlap = 0.5
    /// …and the two share at least this Jaccard similarity of words.
    public var minSimilarity = 0.6

    public init() {}

    /// Labels mic segments `You` and system segments `Others`, shifts each track by its offset, drops
    /// mic segments that are the speakers bleeding into the microphone, and sorts by start time.
    public func merge(
        mic: [RawSegment],
        system: [RawSegment],
        micOffsetMs: Int = 0,
        systemOffsetMs: Int = 0
    ) -> [TranscriptSegment] {
        let others = system.map {
            Self.segment($0, speaker: TranscriptSegment.others, offsetMs: systemOffsetMs)
        }
        let you = mic.map { Self.segment($0, speaker: TranscriptSegment.you, offsetMs: micOffsetMs) }
        return dropEchoes(in: others + you)
    }

    /// Drops `You` segments that echo an `Others` segment, and sorts by start time. Running it
    /// again on its own output changes nothing.
    public func dropEchoes(in segments: [TranscriptSegment]) -> [TranscriptSegment] {
        let others = segments.filter { $0.speaker != TranscriptSegment.you }
        let you = segments
            .filter { $0.speaker == TranscriptSegment.you }
            .filter { candidate in
                !others.contains { isEcho(mic: candidate, system: $0) }
            }
        // Sorting on (start, position) keeps equal start times in a fixed order, `Others` first.
        return (others + you).enumerated()
            .sorted { ($0.element.startMs, $0.offset) < ($1.element.startMs, $1.offset) }
            .map(\.element)
    }

    func isEcho(mic: TranscriptSegment, system: TranscriptSegment) -> Bool {
        Self.overlapFraction(of: mic, with: system) >= minOverlap
            && Self.jaccard(mic.text, system.text) >= minSimilarity
    }

    /// The share of `segment`'s duration that lies inside `other`.
    static func overlapFraction(of segment: TranscriptSegment, with other: TranscriptSegment) -> Double {
        let duration = segment.endMs - segment.startMs
        guard duration > 0 else {
            return 0
        }
        let overlap = min(segment.endMs, other.endMs) - max(segment.startMs, other.startMs)
        return Double(max(0, overlap)) / Double(duration)
    }

    /// Jaccard similarity of the two texts' word sets, ignoring case and punctuation.
    static func jaccard(_ first: String, _ second: String) -> Double {
        let firstWords = Set(HallucinationFilter.normalize(first).split(separator: " "))
        let secondWords = Set(HallucinationFilter.normalize(second).split(separator: " "))
        let union = firstWords.union(secondWords)
        guard !union.isEmpty else {
            return 0
        }
        return Double(firstWords.intersection(secondWords).count) / Double(union.count)
    }

    private static func segment(_ raw: RawSegment, speaker: String, offsetMs: Int) -> TranscriptSegment {
        TranscriptSegment(
            speaker: speaker,
            startMs: raw.startMs + offsetMs,
            endMs: raw.endMs + offsetMs,
            text: raw.text
        )
    }
}
