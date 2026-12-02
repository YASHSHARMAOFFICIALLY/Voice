import AVFoundation
import XCTest

/// Test audio written by `scripts/make-fixtures.sh`.
enum Fixture: String, CaseIterable {
    case hello
    case meetingA = "meeting_a"
    case meetingB = "meeting_b"
    case indianEnglish = "indian_english"
    case silence10s = "silence_10s"

    var url: URL {
        guard let url = Bundle.module.url(
            forResource: rawValue,
            withExtension: "wav",
            subdirectory: "Fixtures"
        ) else {
            fatalError("Missing fixture \(rawValue).wav; run scripts/make-fixtures.sh")
        }
        return url
    }
}

final class FixtureTests: XCTestCase {
    func testEveryFixtureLoadsAs16kMono() throws {
        for fixture in Fixture.allCases {
            let file = try AVAudioFile(forReading: fixture.url)
            XCTAssertEqual(file.fileFormat.sampleRate, 16000, fixture.rawValue)
            XCTAssertEqual(file.fileFormat.channelCount, 1, fixture.rawValue)
            XCTAssertGreaterThan(file.length, 16000, fixture.rawValue)
        }
    }

    func testSilenceFixtureIsTenSeconds() throws {
        let file = try AVAudioFile(forReading: Fixture.silence10s.url)
        XCTAssertEqual(file.length, 160_000)
    }
}
