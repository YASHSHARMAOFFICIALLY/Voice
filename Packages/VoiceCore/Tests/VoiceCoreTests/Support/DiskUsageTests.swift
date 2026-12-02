import XCTest
@testable import VoiceCore

final class DiskUsageTests: XCTestCase {
    func testBytesAndFileCountOfANestedFolder() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let nested = root.appendingPathComponent("a/b")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data(count: 1000).write(to: root.appendingPathComponent("one.bin"))
        try Data(count: 234).write(to: nested.appendingPathComponent("two.bin"))

        XCTAssertEqual(DiskUsage.bytes(at: root), 1234)
        XCTAssertEqual(DiskUsage.fileCount(at: root), 2)
    }

    func testAMissingFolderIsEmpty() {
        let missing = URL(fileURLWithPath: "/nonexistent-\(UUID().uuidString)")
        XCTAssertEqual(DiskUsage.bytes(at: missing), 0)
        XCTAssertEqual(DiskUsage.fileCount(at: missing), 0)
    }
}
