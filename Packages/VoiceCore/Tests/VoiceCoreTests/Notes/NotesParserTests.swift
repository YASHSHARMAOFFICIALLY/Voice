import XCTest
@testable import VoiceCore

final class NotesParserTests: XCTestCase {
    private let clean = """
        {"title": "Budget review", "summary": ["Q3 is over budget"], "decisions": ["Cut travel"],
         "actionItems": [{"text": "Send the sheet", "owner": "Priya", "due": "Friday"}]}
        """

    private var expected: MeetingNotes {
        MeetingNotes(
            title: "Budget review",
            summary: ["Q3 is over budget"],
            decisions: ["Cut travel"],
            actionItems: [.init(text: "Send the sheet", owner: "Priya", due: "Friday")]
        )
    }

    private func reason(_ reply: String) -> String? {
        do {
            _ = try NotesParser.parse(reply)
            return nil
        } catch {
            return (error as? NotesParseError)?.reason
        }
    }

    func testCleanJSON() throws {
        XCTAssertEqual(try NotesParser.parse(clean), expected)
    }

    func testFencedJSON() throws {
        XCTAssertEqual(try NotesParser.parse("```json\n\(clean)\n```"), expected)
    }

    func testProseBeforeAndAfterTheJSON() throws {
        let reply = "Here are the notes you asked for:\n\(clean)\nLet me know if {anything} is unclear."
        XCTAssertEqual(try NotesParser.parse(reply), expected)
    }

    func testBracesInsideStringsDoNotEndTheObject() throws {
        let notes = try NotesParser.parse(#"{"title": "Use {braces} and \"quotes\"", "summary": ["a } b"]}"#)
        XCTAssertEqual(notes.title, #"Use {braces} and "quotes""#)
        XCTAssertEqual(notes.summary, ["a } b"])
    }

    func testTrailingCommaIsRejectedWithAReason() throws {
        let message = try XCTUnwrap(reason(#"{"title": "A", "summary": ["one",],}"#))
        XCTAssertTrue(message.hasPrefix("The JSON was invalid"), message)
        XCTAssertTrue(message.contains("trailing comma"), message)
        XCTAssertNil(reason(#"{"title": "A, }", "summary": ["one, ]"]}"#))
        XCTAssertNotNil(reason(#"{"title": "A", "summary": ["one"] , }"#))
    }

    func testMissingOptionalFields() throws {
        let notes = try NotesParser.parse(#"{"title": "Standup", "actionItems": [{"text": "Ship it"}]}"#)
        XCTAssertEqual(notes, MeetingNotes(title: "Standup", actionItems: [.init(text: "Ship it")]))
        let nulls = try NotesParser.parse(
            #"{"title": "Standup", "actionItems": [{"text": "Ship it", "owner": null, "due": null}]}"#
        )
        XCTAssertEqual(nulls, notes)
    }

    func testMissingTitleAndWrongTypesGiveReasons() {
        XCTAssertEqual(reason(#"{"summary": []}"#), #"The JSON was invalid: missing key "title"."#)
        XCTAssertEqual(
            reason(#"{"title": "A", "summary": "one"}"#),
            #"The JSON was invalid: wrong type at "summary"."#
        )
    }

    func testNoJSONAtAll() {
        XCTAssertEqual(reason("I could not summarize this."), "The reply contained no JSON object.")
        XCTAssertEqual(reason(#"{"title": "unbalanced""#), "The reply contained no JSON object.")
    }

    func testEmptyStringsAreRejected() {
        XCTAssertEqual(reason(#"{"title": " "}"#), #""title" must not be empty."#)
        XCTAssertEqual(
            reason(#"{"title": "A", "decisions": ["x", ""]}"#),
            #""decisions" contains an empty string."#
        )
        XCTAssertEqual(
            reason(#"{"title": "A", "actionItems": [{"text": "x", "owner": ""}]}"#),
            #""owner" and "due" must be omitted or null, not empty strings."#
        )
    }

    func testMoreThanTwentyItemsAreRejected() throws {
        let items = (1...21).map { "\"point \($0)\"" }.joined(separator: ",")
        XCTAssertEqual(
            reason(#"{"title": "A", "summary": [\#(items)]}"#),
            #""summary" has 21 items; the limit is 20."#
        )
        let twenty = (1...20).map { "\"point \($0)\"" }.joined(separator: ",")
        XCTAssertEqual(try NotesParser.parse(#"{"title": "A", "summary": [\#(twenty)]}"#).summary.count, 20)
    }
}
