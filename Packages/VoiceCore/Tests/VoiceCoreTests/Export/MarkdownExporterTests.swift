import XCTest
@testable import VoiceCore

final class MarkdownExporterTests: XCTestCase {
    private let utc = TimeZone(identifier: "UTC") ?? .gmt
    private let start = Date(timeIntervalSince1970: 1_796_223_600) // 2026-12-02 15:00:00 UTC

    private var meeting: Meeting {
        Meeting(
            id: "m1",
            title: "Launch \"sync\"",
            startedAt: start,
            endedAt: start.addingTimeInterval(31 * 60),
            sourceApp: "Zoom",
            status: .ready,
            userNotes: "ship friday",
            enhancedNotes: "ship friday\n- Release moves to Friday after QA."
        )
    }

    private let notes = MeetingNotes(
        title: "Launch sync",
        summary: ["The launch moves to Friday.", "QA needs two more days."],
        decisions: ["Ship on Friday."],
        actionItems: [
            .init(text: "Update the release notes", owner: "Priya", due: "Thursday"),
            .init(text: "Book the demo room")
        ]
    )

    private let segments = [
        TranscriptSegment(speaker: "You", startMs: 0, endMs: 4000, text: "Can we ship on Friday?"),
        TranscriptSegment(speaker: "Others", startMs: 65_000, endMs: 70_000, text: " Yes, after QA. ")
    ]

    func testGoldenOutputWithTranscript() {
        let output = MarkdownExporter.export(
            meeting: meeting,
            notes: notes,
            segments: segments,
            includeTranscript: true,
            timeZone: utc
        )
        let expected = """
            ---
            title: "Launch \\"sync\\""
            date: 2026-12-02T15:00:00Z
            duration: 31m
            source: "Zoom"
            ---

            # Launch "sync"

            ## Notes

            ship friday
            - Release moves to Friday after QA.

            ## Summary

            - The launch moves to Friday.
            - QA needs two more days.

            ## Decisions

            - Ship on Friday.

            ## Action items

            - [ ] Update the release notes (owner: Priya, due: Thursday)
            - [ ] Book the demo room

            ## Transcript

            [00:00] You: Can we ship on Friday?
            [01:05] Others: Yes, after QA.

            """
        XCTAssertEqual(output, expected)
    }

    func testTranscriptIsControlledByTheFlag() {
        let output = MarkdownExporter.export(
            meeting: meeting,
            notes: notes,
            segments: segments,
            includeTranscript: false,
            timeZone: utc
        )
        XCTAssertFalse(output.contains("## Transcript"))
        XCTAssertFalse(output.contains("Can we ship on Friday?"))
        XCTAssertTrue(output.hasSuffix("- [ ] Book the demo room\n"))
    }

    func testEmptySectionsAreOmitted() {
        let bare = Meeting(id: "m2", title: "Quick call", startedAt: start, status: .ready)
        let output = MarkdownExporter.export(
            meeting: bare,
            notes: MeetingNotes(title: "Quick call", summary: ["One point."]),
            segments: [],
            includeTranscript: true,
            timeZone: utc
        )
        let expected = """
            ---
            title: "Quick call"
            date: 2026-12-02T15:00:00Z
            ---

            # Quick call

            ## Summary

            - One point.

            """
        XCTAssertEqual(output, expected)
        let nothing = MarkdownExporter.export(
            meeting: bare, notes: nil, segments: [], includeTranscript: true, timeZone: utc
        )
        XCTAssertFalse(nothing.contains("##"))
    }

    func testStoredActionItemsKeepTheirTickedState() {
        let stored = [
            ActionItemRecord(meetingId: "m1", text: "Update the release notes", owner: "Priya", done: true),
            ActionItemRecord(meetingId: "m1", text: "Book the demo room")
        ]
        let output = MarkdownExporter.export(
            meeting: meeting, notes: notes, actionItems: stored, segments: [], includeTranscript: false
        )
        let expected = "- [x] Update the release notes (owner: Priya)\n- [ ] Book the demo room"
        XCTAssertTrue(output.contains(expected))
    }

    func testUserNotesAreUsedWithoutEnhancedNotes() {
        var plain = meeting
        plain.enhancedNotes = nil
        let output = MarkdownExporter.export(
            meeting: plain, notes: nil, segments: [], includeTranscript: false
        )
        XCTAssertTrue(output.contains("## Notes\n\nship friday\n"))
    }

    func testSpeakerNamesAreApplied() {
        let output = MarkdownExporter.export(
            meeting: meeting,
            notes: nil,
            segments: segments,
            speakerNames: ["Others": "Priya", "You": "  "],
            includeTranscript: true
        )
        XCTAssertTrue(output.contains("[01:05] Priya: Yes, after QA."))
        XCTAssertTrue(output.contains("[00:00] You: Can we ship on Friday?"))
        XCTAssertNil(MarkdownExporter.transcript([]))
    }

    func testDurationFormatting() {
        XCTAssertEqual(MarkdownExporter.duration(45), "45s")
        XCTAssertEqual(MarkdownExporter.duration(60), "1m")
        XCTAssertEqual(MarkdownExporter.duration(3900), "1h 05m")
    }
}
