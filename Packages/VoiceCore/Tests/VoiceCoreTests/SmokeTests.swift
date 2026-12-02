import XCTest
@testable import VoiceCore

final class SmokeTests: XCTestCase {
    func testVersionIsSemver() {
        let parts = VoiceCore.version.split(separator: ".")
        XCTAssertEqual(parts.count, 3)
        XCTAssertTrue(parts.allSatisfy { Int($0) != nil })
    }
}
