import XCTest
@testable import VoiceCore

final class AppPathsTests: XCTestCase {
    private var root = URL(fileURLWithPath: "/tmp")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
    }

    func testRelativeAndAbsoluteRoundTrip() throws {
        let paths = AppPaths(root: root)
        let file = paths.recordingsDir("abc").appendingPathComponent("mic.caf")
        let relative = try XCTUnwrap(paths.relative(file))
        XCTAssertEqual(relative, "Recordings/abc/mic.caf")
        XCTAssertEqual(paths.absolute(relative), file.standardizedFileURL)
    }

    func testRelativePathSurvivesMovingTheRoot() throws {
        let old = AppPaths(root: root)
        let file = old.recordingsDir("m1").appendingPathComponent("system.caf")
        let relative = try XCTUnwrap(old.relative(file))
        let moved = AppPaths(root: root.appendingPathComponent("elsewhere"))
        XCTAssertEqual(
            moved.absolute(relative).path,
            root.appendingPathComponent("elsewhere/Recordings/m1/system.caf").path
        )
    }

    func testRelativeIsNilOutsideRoot() {
        let paths = AppPaths(root: root)
        XCTAssertNil(paths.relative(URL(fileURLWithPath: "/etc/hosts")))
        XCTAssertNil(paths.relative(root))
    }

    func testLayout() {
        let paths = AppPaths(root: root)
        XCTAssertEqual(paths.relative(paths.databaseURL), "voice.sqlite")
        XCTAssertEqual(paths.relative(paths.whisperModelsDir), "Models/whisper")
        XCTAssertEqual(paths.relative(paths.llmModelsDir), "Models/llm")
    }

    func testDirectoriesAreCreatedLazily() throws {
        let paths = AppPaths(root: root)
        let dir = paths.recordingsDir("lazy")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        try paths.ensure(dir)
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDirectory))
        XCTAssertTrue(isDirectory.boolValue)
    }

    func testCurrentUsesCustomRootFromDefaults() throws {
        let suite = "voice.tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(AppPaths.current(defaults: defaults).root, AppPaths.defaultRoot.standardizedFileURL)
        defaults.set(root.path, forKey: AppPaths.rootDefaultsKey)
        XCTAssertEqual(AppPaths.current(defaults: defaults).root.path, root.standardizedFileURL.path)
    }
}
