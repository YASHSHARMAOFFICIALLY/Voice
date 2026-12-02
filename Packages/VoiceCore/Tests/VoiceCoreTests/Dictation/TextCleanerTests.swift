import XCTest
@testable import VoiceCore

final class TextCleanerTests: XCTestCase {
    private static let cases: [(input: String, expected: String)] = [
        // 1. Whitespace
        ("  hello   world \n ", "Hello world."),
        ("", ""),
        ("   ", ""),
        // 2. Fillers
        ("um so this is a test", "So this is a test."),
        ("Well, um, I think it works", "Well, I think it works."),
        ("I think, uh, we should, erm, wait.", "I think, we should, wait."),
        ("Um. Right, let's start.", "Right, let's start."),
        ("That is fine. Uh, next topic.", "That is fine. Next topic."),
        ("Hmm I am not sure er about that ah", "I am not sure about that."),
        ("um", ""),
        // Words that only look like fillers stay.
        ("The umbrella and the summer era", "The umbrella and the summer era."),
        ("I like it, so you know, we ship", "I like it, so you know, we ship."),
        // 3. Repeats
        ("I I think we we we should go", "I think we should go."),
        ("The the plan is ready", "The plan is ready."),
        ("Call 20 20 times", "Call 20 20 times."),
        // 4. Scratch that
        ("Send it on Monday. Scratch that, send it on Tuesday.", "Send it on Tuesday."),
        ("First point. Second point scratch that third point", "First point. Third point."),
        ("scratch that let's begin", "Let's begin."),
        ("Scratch that.", ""),
        ("One. Two. Scratch that. Scratch that. Three.", "Three."),
        // 5. Spoken breaks
        ("this is a test new line second line", "This is a test.\nSecond line."),
        ("Dear team, new paragraph the launch is on Friday.", "Dear team.\n\nThe launch is on Friday."),
        ("First item. New line. Second item.", "First item.\nSecond item."),
        // 6. Capitals and punctuation
        ("what time is it ?", "What time is it?"),
        ("hello , world !", "Hello, world!"),
        ("already done.", "Already done."),
        ("the list is:", "The list is."),
        ("iPhone sales are up", "iPhone sales are up."),
        // Idioms, URLs and numbers are left alone.
        ("Please do the needful and revert", "Please do the needful and revert."),
        ("We should prepone the meeting to 3.30 pm", "We should prepone the meeting to 3.30 pm."),
        ("Open https://example.com/um/page?a=1 now", "Open https://example.com/um/page?a=1 now."),
        ("example.com is down", "example.com is down."),
        ("It costs 1,250.50 rupees, about 15 dollars", "It costs 1,250.50 rupees, about 15 dollars."),
        ("mail me at er@example.com", "Mail me at er@example.com."),
        // Everything together
        ("um so this is a test new line second line", "So this is a test.\nSecond line.")
    ]

    func testTable() {
        XCTAssertGreaterThanOrEqual(Self.cases.count, 25)
        let cleaner = TextCleaner()
        for item in Self.cases {
            XCTAssertEqual(cleaner.clean(item.input), item.expected, "input: \(item.input)")
        }
    }

    func testCleaningIsStable() {
        let cleaner = TextCleaner()
        for item in Self.cases {
            XCTAssertEqual(cleaner.clean(item.expected), item.expected, "input: \(item.expected)")
        }
    }

    func testCustomReplacements() {
        let cleaner = TextCleaner(replacements: [
            "voice app": "Voice",
            "voice app pro": "Voice Pro",
            "c plus plus": "C++",
            "  ": "ignored"
        ])
        XCTAssertEqual(cleaner.clean("open the voice app pro now"), "Open the Voice Pro now.")
        XCTAssertEqual(cleaner.clean("i use Voice App and c plus plus"), "I use Voice and C++.")
        XCTAssertEqual(cleaner.clean("the invoice apparatus"), "The invoice apparatus.")
        XCTAssertEqual(TextCleaner().clean("open the voice app"), "Open the voice app.")
    }
}
