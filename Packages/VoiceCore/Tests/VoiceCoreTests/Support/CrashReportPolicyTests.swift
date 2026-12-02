import XCTest
@testable import VoiceCore

final class CrashReportPolicyTests: XCTestCase {
    func testShortTextIsKept() {
        XCTAssertEqual(CrashReportPolicy.keep("index out of range"), "index out of range")
        let atLimit = String(repeating: "a", count: 200)
        XCTAssertEqual(CrashReportPolicy.keep(atLimit), atLimit)
    }

    func testLongTextIsDroppedNotShortened() {
        XCTAssertNil(CrashReportPolicy.keep(String(repeating: "a", count: 201)))
    }

    func testNilStaysNil() {
        XCTAssertNil(CrashReportPolicy.keep(nil))
    }
}
