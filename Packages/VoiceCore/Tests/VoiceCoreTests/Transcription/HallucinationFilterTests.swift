import XCTest
@testable import VoiceCore

private struct DropCase {
    let name: String
    let segment: RawSegment
    let kept: Bool

    init(_ name: String, _ segment: RawSegment, kept: Bool) {
        self.name = name
        self.segment = segment
        self.kept = kept
    }
}

private struct LoopCase {
    let name: String
    let text: String
    let expected: String

    init(_ name: String, _ text: String, expected: String) {
        self.name = name
        self.text = text
        self.expected = expected
    }
}

final class HallucinationFilterTests: XCTestCase {
    private let filter = HallucinationFilter()

    private func segment(
        _ text: String,
        logprob: Double = -0.2,
        noSpeech: Double = 0.05,
        start: Int = 0
    ) -> RawSegment {
        RawSegment(
            startMs: start,
            endMs: start + 1000,
            text: text,
            avgLogprob: logprob,
            noSpeechProb: noSpeech
        )
    }

    func testDropRules() {
        let cases: [DropCase] = [
            DropCase("empty", segment(""), kept: false),
            DropCase("whitespace", segment("   \n"), kept: false),
            DropCase("blank audio tag", segment("[BLANK_AUDIO]"), kept: false),
            DropCase("lowercase tag", segment(" [music] "), kept: false),
            DropCase("parenthesized tag", segment("(silence)"), kept: false),
            DropCase("two tags", segment("[MUSIC] [APPLAUSE]"), kept: false),
            DropCase("tag inside a sentence", segment("He said [laughs] no way"), kept: true),
            DropCase("no speech, unsure", segment("Okay so", logprob: -1.2, noSpeech: 0.8), kept: false),
            DropCase("no speech but confident", segment("Okay so", logprob: -0.3, noSpeech: 0.8), kept: true),
            DropCase("low logprob but speech", segment("Okay so", logprob: -1.2, noSpeech: 0.2), kept: true),
            DropCase("at thresholds", segment("Okay so", logprob: -1.0, noSpeech: 0.6), kept: true),
            DropCase("phrase, unsure", segment("Thank you for watching.", logprob: -0.9), kept: false),
            DropCase("phrase, no speech", segment("Thanks for watching!", noSpeech: 0.55), kept: false),
            DropCase("credit", segment("Subtitles by the Amara.org community", logprob: -0.8), kept: false),
            DropCase("bare thank you on silence", segment("Thank you.", noSpeech: 0.58), kept: false),
            DropCase("silence phrase, high confidence", segment("Thanks for watching!"), kept: true),
            DropCase("bare thank you, high confidence", segment("Thank you."), kept: true),
            DropCase("normal sentence", segment("Thank you all for joining today."), kept: true),
            DropCase(
                "normal sentence with thank you, low confidence",
                segment("I wanted to say thank you for the review.", logprob: -0.9),
                kept: true
            )
        ]
        for testCase in cases {
            let result = filter.filter([testCase.segment])
            XCTAssertEqual(result.count, testCase.kept ? 1 : 0, testCase.name)
        }
    }

    func testRepetitionLoopIsCollapsedToOneCopy() {
        let loop = Array(repeating: "I don't know.", count: 6).joined(separator: " ")
        let result = filter.filter([segment("So yeah. \(loop) Anyway, next topic.")])
        XCTAssertEqual(result.map(\.text), ["So yeah. I don't know. Anyway, next topic."])
    }

    func testRepetitionRulesTable() {
        let cases: [LoopCase] = [
            LoopCase(
                "three repeats are kept",
                "we need to we need to we need to ship",
                expected: "we need to we need to we need to ship"
            ),
            LoopCase(
                "four repeats collapse",
                "go to the go to the go to the go to the store",
                expected: "go to the store"
            ),
            LoopCase(
                "a two-word phrase is too short to count",
                "no way no way no way no way no way",
                expected: "no way no way no way no way no way"
            ),
            LoopCase(
                "case and punctuation are ignored",
                "Okay, thank you. okay thank you Okay thank you! okay, thank you.",
                expected: "Okay, thank you."
            ),
            LoopCase(
                "longer phrase",
                String(repeating: "this is a long phrase ", count: 5),
                expected: "this is a long phrase"
            )
        ]
        for testCase in cases {
            XCTAssertEqual(filter.collapseRepetitions(testCase.text), testCase.expected, testCase.name)
        }
    }

    func testSameSegmentRepeatedInARowIsCollapsed() {
        let repeated = (0..<5).map { segment("I will see you next time.", start: $0 * 1000) }
        let result = filter.filter([segment("Hello everyone.")] + repeated)
        XCTAssertEqual(result.map(\.text), ["Hello everyone.", "I will see you next time."])
        XCTAssertEqual(result[1].startMs, 0)

        let shortRepeats = (0..<5).map { segment("Yes.", start: $0 * 1000) }
        XCTAssertEqual(filter.filter(shortRepeats).count, 5)
    }

    func testKeepsOrderAndFields() {
        let input = [
            segment("First point.", start: 0),
            segment("[BLANK_AUDIO]", start: 1000),
            segment("Second.", start: 2000)
        ]
        let result = filter.filter(input)
        XCTAssertEqual(result, [input[0], input[2]])
    }
}
