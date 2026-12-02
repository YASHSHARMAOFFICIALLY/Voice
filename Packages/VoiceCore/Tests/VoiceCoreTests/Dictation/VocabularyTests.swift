import XCTest
@testable import VoiceCore

final class VocabularyTests: XCTestCase {
    private func makeDefaults() throws -> UserDefaults {
        let name = "voice.test.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return defaults
    }

    func testPromptTermsAreTrimmedAndDeduplicated() {
        let vocabulary = Vocabulary(terms: [" Kubernetes ", "", "kubernetes", "Asha Rao", "  "])
        XCTAssertEqual(vocabulary.promptTerms(), ["Kubernetes", "Asha Rao"])
    }

    func testPromptIsTruncatedAtTheTokenCap() {
        // Each term is 18 characters plus ", " = 20 characters = 5 tokens.
        let terms = (0..<100).map { String(format: "term-number-%06d", $0) }
        let vocabulary = Vocabulary(terms: terms)

        let kept = vocabulary.promptTerms()
        XCTAssertEqual(kept.count, 40)
        XCTAssertEqual(kept, Array(terms.prefix(40)))
        let joined = kept.joined(separator: ", ")
        XCTAssertLessThanOrEqual(Vocabulary.estimatedTokens(joined), Vocabulary.maxPromptTokens)

        XCTAssertEqual(vocabulary.promptTerms(maxTokens: 12), Array(terms.prefix(2)))
        XCTAssertEqual(vocabulary.promptTerms(maxTokens: 4), [])
    }

    func testTruncationStopsAtTheFirstTermThatDoesNotFit() {
        let long = String(repeating: "x", count: 100)
        let vocabulary = Vocabulary(terms: ["short", long, "tiny"])
        // "tiny" would fit, but terms after the cut are dropped so the order stays meaningful.
        XCTAssertEqual(vocabulary.promptTerms(maxTokens: 10), ["short"])
    }

    func testReplacementsAreWholeWordAndKeepTheWrittenCase() {
        let vocabulary = Vocabulary(replacements: [
            "cube control": "kubectl",
            "asha": "Asha",
            "open ai": "OpenAI"
        ])
        let cleaner = vocabulary.cleaner
        XCTAssertEqual(cleaner.clean("run Cube Control now"), "Run kubectl now.")
        XCTAssertEqual(cleaner.clean("ASHA uses open AI daily"), "Asha uses OpenAI daily.")
        // Not inside other words.
        XCTAssertEqual(cleaner.clean("natasha left"), "Natasha left.")
        XCTAssertEqual(cleaner.clean("the open air cinema"), "The open air cinema.")
        // A written form at the start of a sentence keeps its own case.
        XCTAssertEqual(cleaner.clean("cube control is installed"), "kubectl is installed.")
    }

    func testSaveAndLoad() throws {
        let defaults = try makeDefaults()
        XCTAssertEqual(Vocabulary.load(defaults), Vocabulary())
        let vocabulary = Vocabulary(terms: ["Kubernetes"], replacements: ["cube control": "kubectl"])
        vocabulary.save(defaults)
        XCTAssertEqual(Vocabulary.load(defaults), vocabulary)
    }

    func testFreeTierUsesOnlyTheFirstTenTerms() throws {
        let defaults = try makeDefaults()
        let terms = (1...12).map { "Name\($0)" }
        Vocabulary(terms: terms).save(defaults)
        let free = Vocabulary.transcriptionOptions(defaults, tier: .free)
        XCTAssertEqual(free.vocabulary, Array(terms.prefix(10)))
        XCTAssertEqual(Vocabulary.transcriptionOptions(defaults, tier: .pro).vocabulary, terms)
        // Nothing is deleted: the stored list is untouched.
        XCTAssertEqual(Vocabulary.load(defaults).terms, terms)
    }

    func testTranscriptionOptionsFollowTheSettings() throws {
        let defaults = try makeDefaults()
        XCTAssertEqual(Vocabulary.transcriptionOptions(defaults), TranscriptionOptions())

        defaults.set("hi", forKey: SettingsKeys.transcriptionLanguage)
        Vocabulary(terms: ["Kubernetes"]).save(defaults)
        XCTAssertEqual(
            Vocabulary.transcriptionOptions(defaults),
            TranscriptionOptions(language: "hi", vocabulary: ["Kubernetes"])
        )

        defaults.set("auto", forKey: SettingsKeys.transcriptionLanguage)
        XCTAssertNil(Vocabulary.transcriptionOptions(defaults).language)
        defaults.set("klingon", forKey: SettingsKeys.transcriptionLanguage)
        XCTAssertNil(Vocabulary.transcriptionOptions(defaults).language)
    }

    func testLanguageList() {
        XCTAssertEqual(WhisperLanguage.all.prefix(2).map(\.code), WhisperLanguage.common)
        XCTAssertEqual(Set(WhisperLanguage.all.map(\.code)).count, WhisperLanguage.all.count)
        XCTAssertGreaterThanOrEqual(WhisperLanguage.all.count, 99)
    }
}
