import XCTest
@testable import VoiceCore

final class MeetingFormatTests: XCTestCase {
    func testDefaultTitleContainsDateAndTime() throws {
        let date = Date(timeIntervalSince1970: 1_796_223_840) // 2026-12-02 15:04 UTC
        let title = MeetingFormat.defaultTitle(
            for: date,
            locale: Locale(identifier: "en_US_POSIX"),
            timeZone: try XCTUnwrap(TimeZone(identifier: "UTC"))
        )
        XCTAssertTrue(title.hasPrefix("Meeting "), title)
        XCTAssertTrue(title.contains("2026"), title)
        XCTAssertTrue(title.contains("3:04"), title)
    }

    func testElapsed() {
        XCTAssertEqual(MeetingFormat.elapsed(0), "0:00")
        XCTAssertEqual(MeetingFormat.elapsed(59.9), "0:59")
        XCTAssertEqual(MeetingFormat.elapsed(605), "10:05")
        XCTAssertEqual(MeetingFormat.elapsed(3725), "1:02:05")
        XCTAssertEqual(MeetingFormat.elapsed(-3), "0:00")
    }
}
