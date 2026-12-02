import XCTest
@testable import VoiceCore

final class FeatureGateTests: XCTestCase {
    // One test per row of the pricing table.

    func testCleanDictationIsUnlimitedOnBothTiers() {
        XCTAssertTrue(FeatureGate.allows(.cleanDictation, tier: .free))
        XCTAssertTrue(FeatureGate.allows(.cleanDictation, tier: .pro))
    }

    func testRewriteModesAreProOnly() {
        XCTAssertFalse(FeatureGate.allows(.rewriteModes, tier: .free))
        XCTAssertTrue(FeatureGate.allows(.rewriteModes, tier: .pro))
    }

    func testFreeAllowsTheFifthMeetingAndBlocksTheSixth() {
        // Four already started: this would be the fifth.
        XCTAssertTrue(FeatureGate.allows(.meetingRecording, tier: .free, usage: Usage(meetingsThisMonth: 4)))
        // Five already started: this would be the sixth.
        let five = Usage(meetingsThisMonth: 5)
        XCTAssertFalse(FeatureGate.allows(.meetingRecording, tier: .free, usage: five))
        XCTAssertTrue(FeatureGate.allows(.meetingRecording, tier: .free))
    }

    func testProMeetingsAreUnlimited() {
        XCTAssertTrue(FeatureGate.allows(.meetingRecording, tier: .pro, usage: Usage(meetingsThisMonth: 500)))
    }

    func testLocalNotesAreOnBothTiers() {
        XCTAssertTrue(FeatureGate.allows(.localNotes, tier: .free))
        XCTAssertTrue(FeatureGate.allows(.localNotes, tier: .pro))
    }

    func testCloudAIIsProOnly() {
        XCTAssertFalse(FeatureGate.allows(.cloudAI, tier: .free))
        XCTAssertTrue(FeatureGate.allows(.cloudAI, tier: .pro))
    }

    func testFreeVocabularyStopsAtTenTerms() {
        XCTAssertTrue(FeatureGate.allows(.customVocabulary, tier: .free, usage: Usage(vocabularyTerms: 9)))
        XCTAssertFalse(FeatureGate.allows(.customVocabulary, tier: .free, usage: Usage(vocabularyTerms: 10)))
        XCTAssertTrue(FeatureGate.allows(.customVocabulary, tier: .pro, usage: Usage(vocabularyTerms: 900)))
    }

    func testUsableVocabularyKeepsTheFirstTenOnFree() {
        let terms = (1...15).map { "term\($0)" }
        XCTAssertEqual(FeatureGate.usableVocabulary(terms, tier: .free), Array(terms.prefix(10)))
        XCTAssertEqual(FeatureGate.usableVocabulary(terms, tier: .pro), terms)
    }

    func testExportAndSearchAreOnBothTiers() {
        XCTAssertTrue(FeatureGate.allows(.exportAndSearch, tier: .free))
        XCTAssertTrue(FeatureGate.allows(.exportAndSearch, tier: .pro))
    }

    func testProAllowsEverything() {
        let heavy = Usage(meetingsThisMonth: 1000, vocabularyTerms: 1000)
        for feature in GatedFeature.allCases {
            XCTAssertTrue(FeatureGate.allows(feature, tier: .pro, usage: heavy), "\(feature)")
        }
    }
}
