import Foundation

/// Turns a meeting into Markdown. A pure function: no database, no files.
public enum MarkdownExporter {
    /// - Parameters:
    ///   - actionItems: the stored items, which carry the ticked state. When nil, the items in
    ///     `notes` are used, all unticked.
    ///   - speakerNames: display names by transcript speaker label, e.g. `["Others": "Priya"]`.
    ///   - timeZone: the zone the front-matter date is written in.
    public static func export(
        meeting: Meeting,
        notes: MeetingNotes?,
        actionItems: [ActionItemRecord]? = nil,
        segments: [TranscriptSegment],
        speakerNames: [String: String] = [:],
        includeTranscript: Bool,
        timeZone: TimeZone = .current
    ) -> String {
        var blocks = [frontMatter(meeting, timeZone: timeZone), "# \(oneLine(meeting.title))"]

        let body = (meeting.enhancedNotes ?? meeting.userNotes)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !body.isEmpty {
            blocks.append("## Notes\n\n\(body)")
        }
        if let section = list("Summary", notes?.summary ?? []) {
            blocks.append(section)
        }
        if let section = list("Decisions", notes?.decisions ?? []) {
            blocks.append(section)
        }
        let stored = actionItems?.map {
            actionLine(text: $0.text, owner: $0.owner, due: $0.due, done: $0.done)
        }
        let items = stored ?? (notes?.actionItems ?? []).map {
            actionLine(text: $0.text, owner: $0.owner, due: $0.due, done: false)
        }
        if !items.isEmpty {
            blocks.append("## Action items\n\n" + items.joined(separator: "\n"))
        }
        if includeTranscript, let section = transcript(segments, speakerNames: speakerNames) {
            blocks.append("## Transcript\n\n" + section)
        }
        return blocks.joined(separator: "\n\n") + "\n"
    }

    /// The transcript alone, one `[mm:ss] Speaker: text` line per segment, or nil when it is empty.
    public static func transcript(
        _ segments: [TranscriptSegment],
        speakerNames: [String: String] = [:]
    ) -> String? {
        let lines = segments.map { segment -> String in
            var named = segment
            named.speaker = displayName(segment.speaker, speakerNames)
            return TranscriptChunker.line(named)
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    static func displayName(_ speaker: String, _ names: [String: String]) -> String {
        let name = names[speaker]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? speaker : name
    }

    private static func frontMatter(_ meeting: Meeting, timeZone: TimeZone) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = timeZone
        var lines = [
            "---",
            "title: \(yaml(meeting.title))",
            "date: \(formatter.string(from: meeting.startedAt))"
        ]
        if let end = meeting.endedAt {
            lines.append("duration: \(duration(end.timeIntervalSince(meeting.startedAt)))")
        }
        if let app = meeting.sourceApp, !app.isEmpty {
            lines.append("source: \(yaml(app))")
        }
        lines.append("---")
        return lines.joined(separator: "\n")
    }

    /// `1h 05m`, `31m` or `45s`.
    static func duration(_ interval: TimeInterval) -> String {
        let seconds = max(0, Int(interval.rounded()))
        if seconds < 60 {
            return "\(seconds)s"
        }
        let minutes = seconds / 60
        return minutes < 60 ? "\(minutes)m" : String(format: "%dh %02dm", minutes / 60, minutes % 60)
    }

    /// A double-quoted YAML string, safe for any title.
    private static func yaml(_ value: String) -> String {
        let escaped = oneLine(value)
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func oneLine(_ value: String) -> String {
        value.components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    private static func list(_ title: String, _ items: [String]) -> String? {
        let lines = items.map(oneLine).filter { !$0.isEmpty }.map { "- \($0)" }
        return lines.isEmpty ? nil : "## \(title)\n\n" + lines.joined(separator: "\n")
    }

    private static func actionLine(text: String, owner: String?, due: String?, done: Bool) -> String {
        var line = "- [\(done ? "x" : " ")] \(oneLine(text))"
        var details: [String] = []
        if let owner, !owner.isEmpty {
            details.append("owner: \(oneLine(owner))")
        }
        if let due, !due.isEmpty {
            details.append("due: \(oneLine(due))")
        }
        if !details.isEmpty {
            line += " (\(details.joined(separator: ", ")))"
        }
        return line
    }
}
